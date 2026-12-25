#!/usr/bin/env bash
# No hand signals by name or pattern.
#
# A warden ran `pkill -HUP -f 'zsh -i' -U $(id -u) -n`. macOS pkill stops
# reading options at the first operand, so -U, 501 and -n became three more
# patterns, and SIGHUP reached the liege's terminal windows, other hands,
# browsers and games. Two guards now ride in every office's settings, copied
# into each errand: a deny on `Bash(pkill:*)` and `Bash(killall:*)`, and an
# inline PreToolUse hook, because the deny is measured to miss `bash -c '...'`.
#
# Nothing here sends a signal. The commands below are only ever strings handed
# to the hook on stdin, never run.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "did not mention [$3] in: $2"; fi; }

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
[ -n "$real_home" ] || { printf 'FAIL  refusing to run: the real home could not be resolved\n'; exit 1; }
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'rm -rf "$SCRATCH"' EXIT
export REEVE_HOME="$SCRATCH/home"
export REEVE_NO_CARETAKER=1
export CLAUDE_CONFIG="$SCRATCH/claude.json"

OFFICES="mason scout warden scribe steward"

# guards <settings.json>: one line per guard the file carries, so a missing one
# shows by name.
guards() {
  python3 -c '
import json, sys
cfg = json.load(open(sys.argv[1]))
deny = cfg.get("permissions", {}).get("deny", [])
for r in ("Bash(pkill:*)", "Bash(killall:*)"):
    if r in deny: print("deny " + r)
for m in cfg.get("hooks", {}).get("PreToolUse", []):
    if m.get("matcher") == "Bash":
        for h in m.get("hooks", []):
            if h.get("type") == "command" and "kill guard" in h.get("command", ""):
                print("hook")' "$1" 2>/dev/null
}
want_guards='deny Bash(pkill:*)
deny Bash(killall:*)
hook'
# hook_cmd <settings.json>: the guard's command, as the harness would run it.
hook_cmd() {
  python3 -c '
import json, sys
for m in json.load(open(sys.argv[1]))["hooks"]["PreToolUse"]:
    for h in m["hooks"]:
        if "kill guard" in h["command"]: print(h["command"])' "$1"
}

echo "--- 1. every office declares both guards ---"
first=''
for o in $OFFICES; do
  f="$ROOT/offices/$o.settings.json"
  eq "1 $o carries the deny and the hook" "$(guards "$f")" "$want_guards"
  c=$(hook_cmd "$f" 2>/dev/null)
  if [ -z "$first" ]; then first=$c
  else eq "1 $o's hook is the same hook as mason's" "$c" "$first"; fi
done

echo "--- 2. a rendered hand's settings still carry them ---"
mkrepo() {
  mkdir -p "$SCRATCH/$1"
  ( cd "$SCRATCH/$1" && git init -q . \
    && git -c user.email=r@invalid -c user.name=r -c commit.gpgsign=false commit -q --allow-empty -m init )
}
mkrepo web; mkrepo api; mkrepo solo
python3 - "$CLAUDE_CONFIG" "$SCRATCH" <<'PY'
import json,sys,os
cfg,root=sys.argv[1],sys.argv[2]
p={os.path.realpath(os.path.join(root,n)):{"hasTrustDialogAccepted":True} for n in ("web","api","solo")}
json.dump({"projects":p},open(cfg,"w"))
PY
STUB="$SCRATCH/root"
mkdir -p "$STUB/backends" "$STUB/harnesses"
cp -R "$ROOT/offices" "$STUB/offices"
cat > "$STUB/backends/stub.sh" <<'ADAPTER'
reeve_backend_stub_available()       { return 0; }
reeve_backend_stub_describe()        { printf 'stub backend\n'; }
reeve_backend_stub_create_endpoint() { printf 'stub:1\n'; }
reeve_backend_stub_launch()          { return 0; }
ADAPTER
cat > "$STUB/harnesses/stub.toml" <<'HARNESS'
bin = "true"
verified = true
launch = "{bin} {dirs} {settings} {prompt}"
settings_flag = "--settings {settings}"
dirs_flag = "--add-dir {dir}"
prompt_mode = "argv"
HARNESS
reg() { "$ROOT/bin/reeve-survey" --register "$1" --manor "$2" --path "$SCRATCH/$3" >/dev/null; }
reg web product web
reg api product api
reg solo alone solo
go() { # go <id> <holding> <office>
  "$ROOT/bin/reeve-brief" "$1" "$2" --office "$3" >/dev/null 2>&1 || return 1
  local b="$REEVE_HOME/errands/$1/brief.md"
  sed -e 's/{INTENT}/x/' -e 's/{SPEC}/y/' "$b" > "$b.f" && mv "$b.f" "$b"
  REEVE_ROOT="$STUB" "$ROOT/bin/reeve-dispatch" "$1" --backend stub --harness stub >/dev/null 2>&1
}
# A manor of one is a plain copy; a manor of two is rewritten to add the
# sibling deny, and that rewrite must keep both guards.
go plain solo mason
S="$REEVE_HOME/errands/plain/settings.json"
eq "2 a copied settings file keeps both guards" "$(guards "$S")" "$want_guards"
go sibling web scout
S="$REEVE_HOME/errands/sibling/settings.json"
has "2 the sibling rewrite happened"             "$(cat "$S" 2>/dev/null)" "Edit(//"
eq "2 and the rewritten file keeps both guards"  "$(guards "$S")" "$want_guards"
HOOK=$(hook_cmd "$S" 2>/dev/null)
eq "2 the rendered hook is the office's hook"    "$HOOK" "$first"

echo "--- 3. the hook refuses signalling by name or pattern ---"
# judge <command>: the hook's exit status for a Bash call of <command>, its
# stderr in ERR. The input has the shape claude sends, with a cwd and a
# description that mention pkill, so only the command itself may count.
judge() {
  local input
  input=$(python3 -c 'import json,sys; print(json.dumps({"hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"/w/mason-fix-pkill","tool_input":{"command":sys.argv[1],"description":"stop it without pkill"}}))' "$1")
  ERR=$(printf '%s' "$input" | ${2:-} /bin/sh -c "$HOOK" 2>&1 >/dev/null)
}
for c in 'x; pkill -f y' \
         "sleep 2; pkill -HUP -f 'zsh -i' -U \$(id -u) -n 2>/dev/null" \
         'a && pkill x' '(true; pkill x)' 'bash -c "pkill x"' 'sh -c '"'"'killall zsh'"'"'' \
         '/usr/bin/pkill x' 'killall Ghostty' 'kill -9 -1' 'kill -- -1' 'kill -s HUP -1' \
         'kill -1' 'pgrep -f zsh | xargs kill' 'kill $(pgrep zsh)' \
         "kill '-1'" 'kill -1 -1' 'kill -HUP -1' 'kill	-9	-1' "perl -e 'kill HUP => -1'" \
         'x=1; kill -1 && echo' 'kill -1 >/dev/null 2>&1' \
         "ps aux | grep zsh | awk '{print \$2}' | xargs kill" \
         "ps -ax | grep zsh | awk '{print \$2}' | xargs kill -HUP" \
         'lsof -ti :3000 | xargs kill -9' 'kill $(lsof -t -i:3000)' 'kill -9 "$(lsof -ti:3000)"' \
         'kill `lsof -t -i:3000`' 'kill $(ps -o pid= -p 1)' 'kill $(pidof zsh)' 'pidof zsh | xargs kill' \
         'kill $(fuser 3000/tcp)' 'fuser -k 3000/tcp' 'fuser -km /mnt' 'xargs -n1 kill < pids' \
         'pgrep zsh 2>&1 | xargs kill' 'pgrep zsh |& xargs kill' \
         'pgrep -f zsh | while read p; do kill -HUP "$p"; done' \
         'pgrep -f x | while read p; do kill $p; done' \
         'for p in $(pgrep zsh); do kill $p; done' 'for p in `pgrep zsh`; do kill $p; done' \
         $'pgrep -f zsh | while read p\ndo\n  kill -HUP "$p"\ndone' \
         "ps aux | grep zsh | awk '{print \$2}' | while read p; do kill \"\$p\"; done" \
         'lsof -ti:3000 | while read p; do kill -9 "$p"; done' \
         'for p in $(lsof -t -i:3000); do kill $p; done' \
         'while read p; do kill $p; done < <(pgrep zsh)' \
         'while read p; do kill "$p"; done <<< "$(pgrep -f zsh)"' \
         'pgrep zsh | { while read p; do kill $p; done; }' \
         'pgrep zsh | (while read p; do kill $p; done)' \
         'pgrep zsh |& while read p; do kill $p; done' \
         'for p in $(/usr/bin/pgrep zsh); do kill $p; done' \
         'for p in $(command pgrep zsh); do kill $p; done' \
         'pgrep zsh | until ! read p; do kill $p; done' \
         'pids=$(pgrep -f zsh); kill $pids' 'pids=$(lsof -ti:3000); kill $pids' \
         'select p in $(pgrep zsh); do kill $p; break; done' \
         'pids=`pgrep -f zsh`; kill $pids' 'pids=`lsof -ti:3000`; kill -9 $pids' \
         'pids="$( pgrep -f zsh )"; kill "$pids"' 'pids=$(ps -axo pid,comm | awk "/zsh/{print \$1}"); kill $pids' \
         'p=$(pidof zsh) && kill -HUP $p' 'p=$(fuser 3000/tcp 2>/dev/null); kill $p' \
         'p=$(/usr/bin/pgrep zsh); kill $p' 'p=$(command pgrep zsh); kill $p' \
         $'pids=$(pgrep -f zsh)\nkill $pids' \
         'kill $(cd "$(git rev-parse --show-toplevel)" && pgrep -f server)' \
         'pids=$(echo "$(date)"; pgrep -f zsh); kill $pids' 'pids=$( (true); pgrep -f zsh ); kill $pids' \
         'mapfile -t pids < <(pgrep -f zsh); kill "${pids[@]}"' 'read p < <(pgrep zsh); kill $p'; do
  judge "$c"; rc=$?
  eq "3 refuses: $c" "$rc" 2
done
judge 'x; pkill -f y'
has "3 the refusal says why"                    "$ERR" "by name or pattern"
has "3 and points at the safe form"             "$ERR" 'kill "$p"'
has "3 and at a file for text that names them"  "$ERR" "git commit -F"
eq  "3 in one line"                             "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1

echo "--- 4. the hook allows signalling what you started ---"
for c in 'kill "$p"' 'p=$!; kill -HUP "$p"' 'kill -15 "$p"' 'kill -- -"$pgid"' \
         'kill -HUP -- -"$pgid"' 'git log -1' 'pgrep -f zsh' 'ls; kill "$p"; head -1 f' 'echo ok' \
         'kill $(cat "$pidfile")' 'kill -1 "$p"' "kill '-1' \"\$p\"" 'kill -1 -- -"$pgid"' \
         'kill "$p"; sleep 1; pgrep -P $$' 'pgrep -f myserver && kill "$p"' 'pgrep -f x || kill "$p"' \
         'echo xargs; kill "$p"' 'lsof -ti :3000' 'fuser -v 3000/tcp' 'ps aux | grep zsh' \
         'git diff main...fix/x' 'pgrep x; kill "$p"' 'ps aux | grep zsh; kill "$p"' \
         'lsof -i :4321 | grep LISTEN; kill "$p"' \
         'for p in $(pgrep -P $$); do echo $p; done' 'pids=$(pgrep -f zsh); echo $pids' \
         'n=$(ps aux | wc -l); echo "$n"' 'echo `lsof -ti :3000`' 'p=$(cat "$pidfile"); kill "$p"' \
         'kill "$p"; echo $(date)' \
         'x=`date`; ps aux | grep node; kill "$p"' \
         'cd `git rev-parse --show-toplevel`; lsof -i :3000; kill "$p"' \
         'tmux kill-session -t x; echo $(ps -o comm= -p $$)' 'grep -n kill $(ls *.ps)'; do
  judge "$c"; rc=$?
  eq "4 allows: $c" "$rc" 0
done

echo "--- 5. a hook that cannot check refuses ---"
judge 'echo ok' 'env PATH=/nonexistent'; rc=$?
eq  "5 no python3 means refused, not waved through" "$rc" 2
has "5 and it says why"                          "$ERR" "could not check this command"
ERR=$(printf 'not json' | sh -c "$HOOK" 2>&1 >/dev/null); rc=$?
eq  "5 unreadable input is refused too"          "$rc" 2

echo "--- 6. the office text says it ---"
rule='Signal only PIDs you started (`$!`, a pid file you wrote) or a process group you created. Never pkill, killall or kill -1; never by name or pattern.'
for o in $OFFICES; do
  text=$(tr '\n' ' ' < "$ROOT/offices/$o.md" | tr -s ' ')
  has "6 $o states the rule" "$text" "$rule"
done

printf '\npassed=%s failed=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
