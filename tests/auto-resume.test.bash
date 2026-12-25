#!/usr/bin/env bash
# Auto-resume: the liege's first message in the pane a reeve just left, inside
# config/auto-resume-window (default 900s, 0 off) of its end, resumes it, and
# is then answered; `fresh` turns it down; past the window the say-resume offer
# stands. bin/reeve-session-start records the offer, bin/reeve-resume-route
# routes the first prompt. Fixture hook inputs, no Claude Code, no backend:
#   1. a pane's trail inside the window: offered as auto, "hi" routed to
#      --resume with the message kept, once; a later "hi" never, a later
#      "resume" by the phrase as before; end to end, --resume takes it; a
#      phrase and a word that is no reeve's name ("resume please") routed
#   2. `fresh`, any case, trailing . or !: declined, the offer withdrawn, a
#      later "resume" not routed either; "fresh start" is not fresh
#   3. past the window, window 0, a directory trail, the directory fallback
#      inside a pane: the say-resume offer only, "hi" not routed, "resume" is
#   4. a pane's last reeve with no trail: auto; still alive by its heartbeat,
#      routed with the caveat and --resume refuses, unchanged
#   5. never auto: a hand, a session already holding a name, a phrase naming
#      another reeve (a name a record carries or carried); the window measured
#      at the start, not the prompt; two copies of the route on one prompt say
#      it once, the second slow included; a session with no offer writes
#      nothing
#   6. the second review: the second copy never moves the offer (the opposite
#      race); the names read once, not per record; the start context says to
#      act only on the note; the offered reeve's former name is its own; the
#      say-resume offer keeps its own rule: the bare phrase or the offered
#      reeve's name, never "resume please" or "resume later"; a former name
#      another reeve holds now is that reeve's, not the offered one's
#   7. the third review: a pool name is a name, auto or not, with no record of
#      it ("continue Odo"); a token a killed copy left is reclaimed once older
#      than a minute, by one copy only, a fresh one never
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
END="$ROOT/bin/reeve-session-end"
START="$ROOT/bin/reeve-session-start"
ROUTE="$ROOT/bin/reeve-resume-route"

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() {
  FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'
}
ck_eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got [$2] want [$3]"; fi; }
ck_has() { case $2 in *"$3"*) ok "$1" ;; *) bad "$1" "output did not mention [$3]: $(printf '%s' "$2" | head -c 600)" ;; esac; }
ck_not() { case $2 in *"$3"*) bad "$1" "output mentioned [$3]" ;; *) ok "$1" ;; esac; }

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/reeve-auto-resume-test.XXXXXX") || exit 1
SCRATCH=$(cd -P "$SCRATCH" && pwd)
SOCKD="$SCRATCH/sock"; mkdir -p "$SOCKD"; : > "$SOCKD/herdr.sock"
trap 'rm -rf "$SCRATCH"' EXIT

unset CLAUDE_CODE_SESSION_ID REEVE_HAND REEVE_SESSION REEVE_NAME \
  HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID \
  REEVE_BACKEND HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
  HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION

# A stubbed code root, so no backend is ever asked anything real.
STUB="$SCRATCH/root"
mkdir -p "$STUB/backends" "$STUB/harnesses"
cp -R "$ROOT/offices" "$STUB/offices"
cat > "$STUB/backends/stub.sh" <<'ADAPTER'
reeve_backend_stub_available()       { return 0; }
reeve_backend_stub_describe()        { printf 'stub backend\n'; }
reeve_backend_stub_create_endpoint() { printf 'stub:1\n'; }
reeve_backend_stub_launch()          { return 0; }
reeve_backend_stub_agent_state()     { printf 'alive\n'; }
reeve_backend_stub_attention_state() { printf 'settled\n'; }
reeve_backend_stub_wait_change()     { return 2; }
reeve_backend_stub_kill()            { return 0; }
ADAPTER
export REEVE_ROOT="$STUB"

fresh_home() {
  export REEVE_HOME="$SCRATCH/$1"
  mkdir -p "$REEVE_HOME/state/sessions" "$REEVE_HOME/config"
  printf 'stub\n' > "$REEVE_HOME/config/backend"
}
# reeve <sid> <name> <seen epoch> [<pane>]: a reeve's session record
reeve() {
  local d="$REEVE_HOME/state/sessions/$1"
  mkdir -p "$d"
  printf '%s\n' "$2" > "$d/name"
  printf '%s\n' "$3" > "$d/seen"
  [ -n "${4:-}" ] && printf '%s\n' "$4" > "$d/pane"
  return 0
}
# hook <event> <sid> <transcript> [<source or reason>] [<cwd>]
hook() {
  python3 -c '
import json, sys
ev, sid, tp, extra, cwd = sys.argv[1:6]
h = {"session_id": sid, "transcript_path": tp, "cwd": cwd, "hook_event_name": ev}
h["reason" if ev == "SessionEnd" else "source"] = extra
print(json.dumps(h))' "$1" "$2" "$3" "${4:-clear}" "${5:-$SCRATCH/work}" 2>/dev/null
}
# prompt <sid> <text> [<cwd>]: a UserPromptSubmit hook input
prompt() {
  python3 -c '
import json, sys
print(json.dumps({"session_id": sys.argv[1], "prompt": sys.argv[2], "cwd": sys.argv[3],
                  "hook_event_name": "UserPromptSubmit", "transcript_path": "/x.jsonl"}))' \
    "$1" "$2" "${3:-$SCRATCH/work}" 2>/dev/null
}
mkdir -p "$SCRATCH/work"
printf '%s\n' '{"type":"user","timestamp":"2026-12-25T10:00:00Z","message":{"role":"user","content":"hello reeve"}}' > "$SCRATCH/t.jsonl"
sys_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null; }
ctx_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null; }
offer_of() { cat "$REEVE_HOME/state/sessions/$1/offer" 2>/dev/null; }
NOW=$(date +%s)
P="wA:p1@$SOCKD/herdr.sock"
H="HERDR_PANE_ID=wA:p1 HERDR_SOCKET_PATH=$SOCKD/herdr.sock"
AUTO_LINE='Aldric was here: your first message resumes it. Say fresh to start plain.'
SAY_LINE='Aldric was here, say resume to pick up.'
# ended <seconds ago>: backdate the trail's end, and the old session's last
# heartbeat with it, or it reads as seen after it ended
ended() {
  local t; t=$(ls "$REEVE_HOME/state/trails/"* | head -n 1)
  sed "s/^ended=.*/ended=$((NOW - $1))/" "$t" > "$t.new" && mv "$t.new" "$t"
  printf '%s\n' "$((NOW - $1))" > "$REEVE_HOME/state/sessions/old/seen"
}
# pane_trail <home>: reeve Aldric ends in pane wA:p1, leaving its trail there
pane_trail() {
  fresh_home "$1"
  reeve old Aldric "$NOW" "$P"
  printf 'office=scout\nbackend=stub\ndispatched=2026-12-25T10:00:00\nsession=old\nreeve=Aldric\n' > "$REEVE_HOME/state/e1.meta"
  mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
  hook SessionEnd old "$SCRATCH/t.jsonl" prompt_input_exit | env $H "$END"
}

echo '--- 1. a pane trail inside the window ---'
pane_trail home1
ck_has '1 the trail is keyed by pane' "$(cat "$REEVE_HOME/state/trails/"*)" "key=pane $P"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '1 offered as auto' "$(sys_of "$OUT")" "$AUTO_LINE"
C=$(ctx_of "$OUT")
ck_has '1 ... the context says the first message resumes it' "$C" "the liege's first message here resumes it, whatever it says, unless it is fresh"
ck_has '1 ... and to answer the message itself' "$C" 'answer the message itself as the reeve'
ck_eq '1 ... recorded auto' "$(offer_of new)" 'old offered
auto'
ck_eq '1 ... nothing taken' "$(cat "$REEVE_HOME/state/sessions/new/name" 2>/dev/null)" ''
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_has '1 first prompt "hi": routed' "$OUT" 'Reeve auto-resume: this is the liege'"'"'s first message in this session'
ck_has '1 ... to --resume here' "$OUT" "$ROOT/bin/reeve-session-start --resume $SCRATCH/work"
ck_has '1 ... naming the reeve' "$OUT" 'reeve Aldric (session old), the last session to end in this place'
ck_has '1 ... then answer the message, never drop it' "$OUT" "Then answer the liege's message itself, as reeve Aldric"
ck_not '1 ... no alive caveat' "$OUT" 'still reads alive'
ck_eq '1 ... the auto line taken, the offer kept' "$(offer_of new)" 'old offered'
ck_eq '1 ... nothing taken yet' "$(ls "$REEVE_HOME/state/sessions/old/successor" 2>/dev/null)" ''
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '1 second prompt "hi": not routed' "$OUT" ''
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_has '1 second prompt "resume": routed by the phrase, as before' "$OUT" 'Reeve resume: the liege'"'"'s "resume" here means reeve Aldric'
OUT=$(REEVE_SESSION=new env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '1 --resume: taken' "$RC" 0
ck_has '1 ... as Aldric' "$OUT" 'Name: Aldric, claimed'
ck_eq '1 ... its errand adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" new

# Any first message, whatever it holds, a resume phrase among them.
i=0
for p in 'what is open?' 'resume' 'please look at "the build"' 'carry on'; do
  i=$((i + 1)); pane_trail "home1b$i"
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  OUT=$(prompt new "$p" | env $H "$ROUTE" 2>&1)
  ck_has "1 first prompt [$p]: routed" "$OUT" 'Reeve auto-resume:'
done
# A resume phrase and one word that is no reeve's name names nobody: routed,
# never read as asking for another reeve.
i=0
for p in 'resume please' 'continue now' 'continue, thanks!' 'pick up quickly'; do
  i=$((i + 1)); pane_trail "home1c$i"
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  OUT=$(prompt new "$p" | env $H "$ROUTE" 2>&1)
  ck_has "1 first prompt [$p]: routed" "$OUT" 'reeve Aldric (session old)'
  ck_has "1 [$p]: ... answered, not dropped" "$OUT" "Then answer the liege's message itself, as reeve Aldric"
done

echo '--- 2. fresh ---'
i=0
for p in fresh Fresh 'FRESH!' ' fresh. '; do
  i=$((i + 1)); pane_trail "home2$i"
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  OUT=$(prompt new "$p" | env $H "$ROUTE" 2>&1)
  ck_has "2 [$p]: declined" "$OUT" 'Reeve auto-resume declined'
  ck_has "2 [$p]: ... this session is not the reeve" "$OUT" 'this session is not the reeve and reeve Aldric is not resumed in it'
  ck_eq "2 [$p]: ... the offer withdrawn" "$(offer_of new)" 'old declined'
done
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_eq '2 a later "resume": not routed' "$OUT" ''
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '2 a later "hi": not routed' "$OUT" ''
OUT=$(REEVE_SESSION=new env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '2 --check: not routable' "$OUT|$RC" '|1'
ck_eq '2 nothing taken' "$(cat "$REEVE_HOME/state/sessions/new/name" 2>/dev/null)" ''
OUT=$(hook SessionStart next "$SCRATCH/n.jsonl" startup | env $H "$START" 2>&1)
ck_eq '2 the next session in the pane: not offered (one came between)' "$OUT" ''
pane_trail home2b
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'fresh start please' | env $H "$ROUTE" 2>&1)
ck_has '2 "fresh start please" is not fresh: routed' "$OUT" 'Reeve auto-resume:'

echo '--- 3. the say-resume offer only ---'
pane_trail home3a
ended 901
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 past the window: the say-resume offer' "$(sys_of "$OUT")" "$SAY_LINE"
ck_eq '3 ... recorded, no auto' "$(offer_of new)" 'old offered'
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '3 ... "hi": not routed' "$OUT" ''
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_has '3 ... "resume": routed' "$OUT" 'Reeve resume: the liege'"'"'s "resume" here means reeve Aldric'
pane_trail home3b
ended 100
printf '60\n' > "$REEVE_HOME/config/auto-resume-window"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 a configured window, past it: say-resume' "$(sys_of "$OUT")" "$SAY_LINE"
pane_trail home3c
printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 window 0: off' "$(sys_of "$OUT")" "$SAY_LINE"
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '3 ... "hi": not routed' "$OUT" ''
# A trail by directory, outside herdr.
fresh_home home3d
reeve old Aldric "$NOW"
hook SessionEnd old "$SCRATCH/t.jsonl" prompt_input_exit | "$END"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | "$START" 2>&1)
ck_eq '3 a directory trail: say-resume' "$(sys_of "$OUT")" "$SAY_LINE"
ck_eq '3 ... no auto' "$(offer_of new)" 'old offered'
OUT=$(prompt new hi | "$ROUTE" 2>&1)
ck_eq '3 ... "hi": not routed' "$OUT" ''
OUT=$(prompt new resume | "$ROUTE" 2>&1)
ck_has '3 ... "resume": routed' "$OUT" 'Reeve resume:'
# The same directory trail found from inside a pane: the directory fallback.
fresh_home home3e
reeve old Aldric "$NOW"
hook SessionEnd old "$SCRATCH/t.jsonl" prompt_input_exit | "$END"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 the directory fallback inside a pane: say-resume' "$(sys_of "$OUT")" "$SAY_LINE"
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '3 ... "hi": not routed' "$OUT" ''

echo '--- 4. a pane last reeve with no trail ---'
fresh_home home4a
printf '30\n' > "$REEVE_HOME/config/session-stale"
reeve crashed Aldric $((NOW - 120)) "$P"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '4 gone quiet 120s ago: offered as auto' "$(sys_of "$OUT")" "$AUTO_LINE"
OUT=$(prompt new 'morning' | env $H "$ROUTE" 2>&1)
ck_has '4 ... "morning": routed' "$OUT" 'reeve Aldric (session crashed), the last reeve in this pane, and it left no trail'
OUT=$(REEVE_SESSION=new env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '4 ... --resume: taken' "$RC" 0
# Still alive by its heartbeat: routed, and --resume refuses, unchanged.
fresh_home home4b
reeve crashed Aldric $((NOW - 60)) "$P"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '4 alive: offered as auto, saying so' "$(sys_of "$OUT")" 'Aldric was here: your first message resumes it, once its old session is gone (it still reads alive). Say fresh to start plain.'
ck_eq '4 ... recorded' "$(offer_of new)" 'crashed alive-offered
auto'
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_has '4 ... "hi": routed' "$OUT" 'Reeve auto-resume:'
ck_has '4 ... with the caveat' "$OUT" 'Its old session still reads alive: --resume refuses until it is gone'
ck_has '4 ... and to answer meanwhile' "$OUT" "Answer the liege's message as this plain session meanwhile"
OUT=$(REEVE_SESSION=new env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '4 ... --resume refused' "$RC" 1
ck_has '4 ... said' "$OUT" 'is still alive by its heartbeat'
ck_eq '4 ... no name claimed' "$(cat "$REEVE_HOME/state/sessions/new/name" 2>/dev/null)" ''
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '4 ... a second "hi": not routed' "$OUT" ''
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_has '4 ... a later "resume": routed by the phrase' "$OUT" 'Reeve resume:'

echo '--- 5. never auto ---'
pane_trail home5a
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | REEVE_HAND=1 env $H "$START" 2>&1)
ck_eq '5 a hand: no offer' "$OUT|$(offer_of new)" '|'
mkdir -p "$REEVE_HOME/state/sessions/new"
printf 'old offered\nauto\n' > "$REEVE_HOME/state/sessions/new/offer"
OUT=$(prompt new hi | REEVE_HAND=1 env $H "$ROUTE" 2>&1)
ck_eq '5 a hand: never routed' "$OUT" ''
ck_eq '5 ... the auto line left alone' "$(offer_of new)" 'old offered
auto'
# A session already holding a name.
pane_trail home5b
reeve new Bran "$NOW"
OUT=$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '5 a session already holding a name: no auto' "$(offer_of new)" 'old offered'
printf 'old offered\nauto\n' > "$REEVE_HOME/state/sessions/new/offer"
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '5 ... already the reeve at its first prompt: not routed' "$OUT" ''
ck_eq '5 ... the auto line taken' "$(offer_of new)" 'old offered'
# A phrase naming another reeve: a name some session record carries.
pane_trail home5c
reeve bran Bran "$NOW"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Bran' | env $H "$ROUTE" 2>&1)
ck_eq '5 "continue Bran" in Aldric'"'"'s pane: not routed' "$OUT" ''
ck_eq '5 ... the auto line taken' "$(offer_of new)" 'old offered'
# A name a record once held, before a rename, is still that reeve's.
pane_trail home5c1
reeve hugh Hugh "$NOW"; printf 'Odo\nHugh\n' > "$REEVE_HOME/state/sessions/hugh/names"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'resume odo' | env $H "$ROUTE" 2>&1)
ck_eq '5 "resume odo", a name a record held: not routed' "$OUT" ''
pane_trail home5c2
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new "let's continue Aldric" | env $H "$ROUTE" 2>&1)
ck_has "5 \"let's continue Aldric\": routed" "$OUT" 'Reeve auto-resume:'
# The window is measured at the start: a slow first message still resumes.
pane_trail home5d
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
printf '1\n' > "$REEVE_HOME/config/auto-resume-window"
ended 600
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_has '5 measured at the start, not the prompt: routed' "$OUT" 'Reeve auto-resume:'
# Two copies of the route on one prompt (the plugin's and the clone's), the
# second held at its first sed, after it read the auto line, until the first
# has finished and put the offer back: it must not take that offer again.
REAL_SED=$(command -v sed)
mkdir -p "$SCRATCH/gate"
cat > "$SCRATCH/gate/sed" <<GATE
#!/usr/bin/env bash
if [ ! -e "$SCRATCH/gate.open" ]; then
  : > "$SCRATCH/gate.reached"
  n=0; while [ ! -e "$SCRATCH/gate.open" ] && [ \$n -lt 200 ]; do sleep 0.05; n=\$((n + 1)); done
fi
exec "$REAL_SED" "\$@"
GATE
chmod +x "$SCRATCH/gate/sed"
two_copies() { # two_copies <home> <prompt>
  pane_trail "$1"
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  rm -f "$SCRATCH/gate.open" "$SCRATCH/gate.reached"
  local in n=0; in=$(prompt new "$2")
  printf '%s' "$in" | env PATH="$SCRATCH/gate:$PATH" $H "$ROUTE" > "$SCRATCH/r2" 2>&1 & local slow=$!
  while [ ! -e "$SCRATCH/gate.reached" ] && [ $n -lt 200 ]; do sleep 0.05; n=$((n + 1)); done
  printf '%s' "$in" | env $H "$ROUTE" > "$SCRATCH/r1" 2>&1
  : > "$SCRATCH/gate.open"
  wait "$slow"
}
two_copies home5e hi
ck_eq '5 two copies: the second held after reading auto' "$(ls "$SCRATCH/gate.reached" 2>/dev/null | wc -l | tr -d ' ')" 1
ck_eq '5 two copies, the second slow: one note' "$(cat "$SCRATCH/r1" "$SCRATCH/r2" | grep -c 'Reeve auto-resume:')" 1
ck_eq '5 ... the first said it' "$(grep -c 'Reeve auto-resume:' "$SCRATCH/r1")" 1
ck_eq '5 ... the offer kept, the auto line gone' "$(offer_of new)" 'old offered'
ck_eq '5 ... no leftovers' "$(ls "$REEVE_HOME/state/sessions/new" | grep -c 'offer\.')" 0
two_copies home5e2 fresh
ck_eq '5 two copies on fresh, the second slow: one decline' "$(cat "$SCRATCH/r1" "$SCRATCH/r2" | grep -c 'Reeve auto-resume declined')" 1
ck_eq '5 ... declined' "$(offer_of new)" 'old declined'
ck_eq '5 ... no leftovers' "$(ls "$REEVE_HOME/state/sessions/new" | grep -c 'offer\.')" 0
# And both at once, as they really start.
pane_trail home5e3
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
in=$(prompt new hi)
( printf '%s' "$in" | env $H "$ROUTE" > "$SCRATCH/r1" 2>&1 ) & ( printf '%s' "$in" | env $H "$ROUTE" > "$SCRATCH/r2" 2>&1 ) & wait
ck_eq '5 two copies at once: one note' "$(cat "$SCRATCH/r1" "$SCRATCH/r2" | grep -c 'Reeve auto-resume:')" 1
ck_eq '5 ... the offer kept, the auto line gone' "$(offer_of new)" 'old offered'
# A session with no offer, a prompt that is no phrase: nothing written.
pane_trail home5f
before=$(find "$REEVE_HOME" | sort)
OUT=$(prompt stranger hi | env $H "$ROUTE" 2>&1); RC=$?
ck_eq '5 no offer on record: nothing, exit 0' "$OUT|$RC" '|0'
ck_eq '5 ... nothing written' "$(find "$REEVE_HOME" | sort)" "$before"

echo '--- 6. the second review ---'
# 6a. The opposite race: the second copy must never move the offer. Copy L
# reads the auto line and is held at its first sed (the prompt's field); copy W
# then takes the auto line, puts the offer back, and is held at phrase()'s
# `tr -d`; L is let on to its offer check (`sed -n 2p`) and held there; W is
# let go to its --check, then L. Exactly one note, the offer kept.
mkdir -p "$SCRATCH/g6"
for c in sed tr; do
  real=$(command -v "$c")
  cat > "$SCRATCH/g6/$c" <<GATE
#!/usr/bin/env bash
g=''
case "\${GATE_TAG:-}:$c:\$*" in
  L:sed:*'"prompt"'*) g=L1 ;;
  L:sed:'-n 2p '*)    g=L2 ;;
  W:tr:"-d '.!")      g=W1 ;;
esac
if [ -n "\$g" ] && [ ! -e "$SCRATCH/g6.open.\$g" ]; then
  : > "$SCRATCH/g6.reached.\$g"
  n=0; while [ ! -e "$SCRATCH/g6.open.\$g" ] && [ \$n -lt 200 ]; do sleep 0.05; n=\$((n + 1)); done
fi
exec "$real" "\$@"
GATE
  chmod +x "$SCRATCH/g6/$c"
done
# await <gate> <pid>: until the gate is reached or the copy has exited
await() { local n=0; while [ ! -e "$SCRATCH/g6.reached.$1" ] && kill -0 "$2" 2>/dev/null && [ $n -lt 200 ]; do sleep 0.05; n=$((n + 1)); done; }
pane_trail home6a
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
in=$(prompt new hi)
printf '%s' "$in" | env PATH="$SCRATCH/g6:$PATH" GATE_TAG=L $H "$ROUTE" > "$SCRATCH/rL" 2>&1 & pl=$!
await L1 "$pl"
printf '%s' "$in" | env PATH="$SCRATCH/g6:$PATH" GATE_TAG=W $H "$ROUTE" > "$SCRATCH/rW" 2>&1 & pw=$!
await W1 "$pw"
: > "$SCRATCH/g6.open.L1"; await L2 "$pl"
: > "$SCRATCH/g6.open.W1"; wait "$pw"
: > "$SCRATCH/g6.open.L2"; wait "$pl"
ck_eq '6a L held after reading auto, W held after taking it' "$(ls "$SCRATCH"/g6.reached.L1 "$SCRATCH"/g6.reached.W1 2>/dev/null | wc -l | tr -d ' ')" 2
ck_eq '6a the opposite race: one note' "$(cat "$SCRATCH/rL" "$SCRATCH/rW" | grep -c 'Reeve auto-resume:')" 1
ck_eq '6a ... the offer kept, the auto line gone' "$(offer_of new)" 'old offered'
ck_eq '6a ... no leftovers' "$(ls "$REEVE_HOME/state/sessions/new" | grep -c 'offer\.')" 0
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '6a ... a second "hi": not routed' "$OUT" ''

# 6b. The names of every record are read once, never per record: the names
# lowered for "resume please" take as many processes for 300 records as for 2.
mkdir -p "$SCRATCH/count"
real_tr=$(command -v tr)
cat > "$SCRATCH/count/tr" <<CT
#!/usr/bin/env bash
[ "\$*" = '[:upper:] [:lower:]' ] && printf 'x\n' >> "\$TR_LOG"
exec "$real_tr" "\$@"
CT
chmod +x "$SCRATCH/count/tr"
trs() { # trs <home> <records>: TRS, the lowering trs of one auto "resume please",
  # SECS its seconds, OUT what it printed
  pane_trail "$1"
  local i=0 s0; while [ $i -lt "$2" ]; do
    mkdir "$REEVE_HOME/state/sessions/r$i"; printf 'Name%s\n' "$i" > "$REEVE_HOME/state/sessions/r$i/name"; i=$((i + 1))
  done
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  : > "$SCRATCH/tr.$1"
  s0=$(date +%s)
  OUT=$(prompt new 'resume please' | env PATH="$SCRATCH/count:$PATH" TR_LOG="$SCRATCH/tr.$1" $H "$ROUTE" 2>&1)
  SECS=$(( $(date +%s) - s0 ))
  TRS=$(wc -l < "$SCRATCH/tr.$1" | tr -d ' ')
}
trs home6b1 2; few=$TRS
trs home6b2 300
ck_has '6b 300 records, "resume please": routed' "$OUT" 'reeve Aldric (session old)'
ck_eq '6b ... no process per record' "$TRS" "$few"
# Measured, not asserted (a loaded machine is no failure): 3 to 5s here with
# this, most of it --check, against 13s before, inside the 10s hook timeout.
printf 'info  6b: the route took %ss over 300 records\n' "$SECS"

# 6c. The start context: a first message naming another reeve is no resume,
# and without the route's note this session is not the reeve.
pane_trail home6c
C=$(ctx_of "$(hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)")
ck_has '6c the context: or one naming another reeve' "$C" 'whatever it says, unless it is fresh or one naming another reeve.'
ck_has '6c ... act only on the note' "$C" 'Act only on that note: with no note, this session is not the reeve.'

# 6d. A name the offered reeve itself once held is that reeve's, auto or not.
pane_trail home6d
printf 'Edwin\nAldric\n' > "$REEVE_HOME/state/sessions/old/names"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Edwin' | env $H "$ROUTE" 2>&1)
ck_has '6d "continue Edwin", Aldric once Edwin, auto: routed' "$OUT" 'Reeve auto-resume:'
ck_has '6d ... to Aldric' "$OUT" 'reeve Aldric (session old)'
pane_trail home6d2
printf 'Edwin\nAldric\n' > "$REEVE_HOME/state/sessions/old/names"
printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Edwin' | env $H "$ROUTE" 2>&1)
ck_has '6d "continue Edwin", say-resume: routed' "$OUT" 'Reeve resume: the liege'"'"'s "resume" here means reeve Aldric'
# 6f. A current name outranks a former one: Edwin, Aldric's former name, now
# held by another reeve, asks for that one. Not routed, auto or not.
pane_trail home6f
printf 'Edwin\nAldric\n' > "$REEVE_HOME/state/sessions/old/names"
reeve edwin Edwin "$NOW" wB:p9
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Edwin' | env $H "$ROUTE" 2>&1)
ck_eq '6f "continue Edwin", Edwin now another reeve'"'"'s, auto: not routed' "$OUT" ''
ck_eq '6f ... the auto line taken' "$(offer_of new)" 'old offered'
OUT=$(prompt new 'continue Edwin' | env $H "$ROUTE" 2>&1)
ck_eq '6f ... a later "continue Edwin", say-resume: not routed' "$OUT" ''
OUT=$(prompt new 'continue Aldric' | env $H "$ROUTE" 2>&1)
ck_has '6f ... "continue Aldric" still routed' "$OUT" 'reeve Aldric (session old)'
pane_trail home6f2
printf 'Edwin\nAldric\n' > "$REEVE_HOME/state/sessions/old/names"
reeve edwin Edwin "$NOW" wB:p9
printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Edwin' | env $H "$ROUTE" 2>&1)
ck_eq '6f "continue Edwin", Edwin now another reeve'"'"'s, say-resume: not routed' "$OUT" ''
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_has '6f ... a bare "resume" still routed' "$OUT" 'Reeve resume: the liege'"'"'s "resume" here means reeve Aldric'

# 6e. The say-resume offer, past the window, keeps its own rule: the bare
# phrase, or the offered reeve's own name. A word after it that is not that
# name is not routed, whether or not it names anyone: "resume later" is no
# resume now.
pane_trail home6e
reeve bran Bran "$NOW"
printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
for p in 'resume please' 'continue now' 'Continue, thanks!' 'resume later' 'continue tomorrow' \
    'pick up milk' 'carry on regardless' 'resume x1' 'continue Bran' 'continue Odo' 'hi'; do
  OUT=$(prompt new "$p" | env $H "$ROUTE" 2>&1)
  ck_eq "6e say-resume [$p]: not routed" "$OUT" ''
done
for p in resume 'continue Aldric' "Let's continue, aldric!"; do
  OUT=$(prompt new "$p" | env $H "$ROUTE" 2>&1)
  ck_has "6e say-resume [$p]: routed" "$OUT" 'Reeve resume: the liege'"'"'s "resume" here means reeve Aldric'
done

echo '--- 7. the third review ---'
# 7a. A pool name is a name, with no record of it: "continue Odo" asks for
# Odo, never the offered reeve. The auto line is still taken.
for w in Odo Bran; do
  pane_trail "home7a$w"
  hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
  OUT=$(prompt new "continue $w" | env $H "$ROUTE" 2>&1)
  ck_eq "7a auto [continue $w], a pool name with no record: not routed" "$OUT" ''
  ck_eq '7a ... the auto line taken' "$(offer_of new)" 'old offered'
done
# The pool is config/reeve-names when the liege set one.
pane_trail home7a2
printf 'Aldric\nZed\n' > "$REEVE_HOME/config/reeve-names"
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'continue Zed' | env $H "$ROUTE" 2>&1)
ck_eq '7a auto [continue Zed], in config/reeve-names: not routed' "$OUT" ''
# A word in no pool and no record still names nobody.
pane_trail home7a3
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
OUT=$(prompt new 'resume please' | env $H "$ROUTE" 2>&1)
ck_has '7a auto [resume please]: routed' "$OUT" 'Reeve auto-resume:'

# 7b. A copy killed between taking the token and putting the offer back
# leaves the token, the offer still auto. Once the token is older than a
# minute, the next prompt reclaims it; a fresh one is a live copy's.
backdate() { python3 -c 'import os, sys, time; t = time.time() - 300; os.utime(sys.argv[1], (t, t))' "$1"; }
pane_trail home7b
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
mkdir "$REEVE_HOME/state/sessions/new/offer.auto-taken"
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_eq '7b a fresh token: a live copy holds it, not routed' "$OUT" ''
ck_eq '7b ... the offer left auto' "$(offer_of new)" "$(printf 'old offered\nauto')"
backdate "$REEVE_HOME/state/sessions/new/offer.auto-taken"
OUT=$(prompt new hi | env $H "$ROUTE" 2>&1)
ck_has '7b a stale token: reclaimed, "hi" routed' "$OUT" 'Reeve auto-resume:'
ck_eq '7b ... the auto line gone' "$(offer_of new)" 'old offered'
ck_eq '7b ... no leftovers' "$(ls "$REEVE_HOME/state/sessions/new" | grep -c 'offer\.')" 0
OUT=$(prompt new resume | env $H "$ROUTE" 2>&1)
ck_has '7b ... a later "resume": routed by the phrase' "$OUT" 'Reeve resume: the liege'
# Both copies find the stale token. B is held before its rename; A reclaims
# it, makes a fresh token and is held at its offer check; B's rename then
# takes A's fresh token: B must put it back and leave. One note.
mkdir -p "$SCRATCH/g7"
for c in sed mv; do
  real=$(command -v "$c")
  cat > "$SCRATCH/g7/$c" <<GATE
#!/usr/bin/env bash
g=''
case "\${GATE_TAG:-}:$c:\$*" in
  B:mv:*offer.auto-taken*) g=B1 ;;
  A:sed:'-n 2p '*)         g=A1 ;;
esac
if [ -n "\$g" ] && [ ! -e "$SCRATCH/g7.open.\$g" ]; then
  : > "$SCRATCH/g7.reached.\$g"
  n=0; while [ ! -e "$SCRATCH/g7.open.\$g" ] && [ \$n -lt 200 ]; do sleep 0.05; n=\$((n + 1)); done
fi
exec "$real" "\$@"
GATE
  chmod +x "$SCRATCH/g7/$c"
done
await7() { local n=0; while [ ! -e "$SCRATCH/g7.reached.$1" ] && kill -0 "$2" 2>/dev/null && [ $n -lt 200 ]; do sleep 0.05; n=$((n + 1)); done; }
pane_trail home7b2
hook SessionStart new "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
mkdir "$REEVE_HOME/state/sessions/new/offer.auto-taken"
backdate "$REEVE_HOME/state/sessions/new/offer.auto-taken"
in=$(prompt new hi)
printf '%s' "$in" | env PATH="$SCRATCH/g7:$PATH" GATE_TAG=B $H "$ROUTE" > "$SCRATCH/rB" 2>&1 & pb=$!
await7 B1 "$pb"
printf '%s' "$in" | env PATH="$SCRATCH/g7:$PATH" GATE_TAG=A $H "$ROUTE" > "$SCRATCH/rA" 2>&1 & pa=$!
await7 A1 "$pa"
: > "$SCRATCH/g7.open.B1"; wait "$pb"
: > "$SCRATCH/g7.open.A1"; wait "$pa"
ck_eq '7b two copies, both find it stale: B and A held' "$(ls "$SCRATCH"/g7.reached.B1 "$SCRATCH"/g7.reached.A1 2>/dev/null | wc -l | tr -d ' ')" 2
ck_eq '7b ... one note' "$(cat "$SCRATCH/rA" "$SCRATCH/rB" | grep -c 'Reeve auto-resume:')" 1
ck_eq '7b ... A said it' "$(grep -c 'Reeve auto-resume:' "$SCRATCH/rA")" 1
ck_eq '7b ... the auto line gone' "$(offer_of new)" 'old offered'
ck_eq '7b ... no leftovers' "$(ls "$REEVE_HOME/state/sessions/new" | grep -c 'offer\.')" 0

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
