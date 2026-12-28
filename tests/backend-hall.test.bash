#!/usr/bin/env bash
# The hall backend: a copy of the herdr one that speaks only to hall.
#
# What is pinned here is the part that differs from herdr.sh, and why it is
# safe. hall is reached by socket, never by --session, so a session name can
# never carry a call to another server. herdr is never run and HERDR_* is never
# read: a trap herdr sits first on PATH and records any call, and every HERDR_*
# variable is set to a bogus value that must not show up anywhere. Then the
# herdr backend's own guarantees, re-run against hall: a reeve's group, a hand
# as a tab, kill never closing the workspace, label_own touching only its own
# tab, relabel by id. Every pane a hand gets is marked --no-agent-resume, so a
# hall restart drops it and the watch reads the hand stale.
#
# hall is a stub named by REEVE_HALL_BIN that records its argv and the server
# variables it was run with, so nothing here touches a real server. Scratch
# homes only.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "did not mention [$3] in: $2"; fi; }
nas() { if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1" "should not have mentioned [$3]"; else ok "$1"; fi; }

command -v jq >/dev/null 2>&1 || { echo "skip: jq not on PATH, which the hall backend needs"; echo "passed=0 failed=0"; exit 0; }

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'rm -rf "$SCRATCH"' EXIT
export REEVE_HOME="$SCRATCH/home"
export REEVE_NO_CARETAKER=1
export CLAUDE_CONFIG="$SCRATCH/claude.json"
mkdir -p "$REEVE_HOME/state" "$REEVE_HOME/config"
unset CLAUDE_CODE_SESSION_ID REEVE_SESSION REEVE_NAME REEVE_HAND REEVE_BACKEND REEVE_ROOT \
      HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
      HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION \
      REEVE_HERDR_SESSION
# Bogus herdr values, all of them: none may reach a hall call or a decision.
export HERDR_ENV=1 HERDR_PANE_ID=hp:BOGUS HERDR_SOCKET_PATH=/bogus/herdr.sock HERDR_TAB_ID=ht:BOGUS \
       HERDR_WORKSPACE_ID=hwBOGUS HERDR_BIN_PATH="$SCRATCH/fakebin/herdr" HERDR_SESSION=bogus

# --- stubs -----------------------------------------------------------------
FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
LOG="$SCRATCH/argv"; export STUB_LOG="$LOG"
TRAP="$SCRATCH/herdr-called"; export TRAP
cat > "$FAKE/herdr" <<'HERDR'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TRAP"
exit 1
HERDR
chmod +x "$FAKE/herdr"
# hall: each call logs `<argv> |sock=<HALL_SOCKET_PATH>|ses=<HALL_SESSION>|cli=<...>`.
# Only the server on $STUB_SOCK answers; any other socket is refused the way a
# socket nothing listens on is. Its sessions: `other`, then the default one,
# named $STUB_SES, on $STUB_SOCK. STUB_WS, STUB_PANES, STUB_TABS, STUB_FG and
# STUB_LABEL as in tests/backend-nest.test.bash; STUB_CWD the cwd every pane
# reads back, none when unset. STUB_OLD a hall from before --no-agent-resume,
# whose usage lacks it and which refuses it. STUB_UNMARKED a server that takes
# the flag and ignores it. STUB_OPEN a checkout hall already shows open, in
# workspace wLIEGE, which worktree list reports and worktree open returns as
# already_open. STUB_REFUSE the create calls refused with a reason.
# STUB_SLOW_HELP a usage written in several writes with pauses between, as
# hall's own is, so a reader that quits at the match breaks the next write.
# STUB_EXPLAIN the `agent explain` document, which is refused when unset.
# STUB_TABS_FILE a file holding one workspace's tab ids in order, on one line:
# tab list reads it, tab create appends to it, tab move <tab> 0 puts that tab
# first; tab list is refused when unset. STUB_MOVE_FAIL refuses every move.
# STUB_PANE_TABS_FILE a file of `<pane> <tab>` lines, the tab each pane sits in
# now: pane get answers for a pane named there with that tab_id, so a test
# moves a pane to another tab, as `hall pane move` does, by rewriting its line.
# A third field, `<pane> <tab> <workspace>`, is the workspace_id it reports too,
# as hall does; a line without one is a hall that does not say.
cat > "$FAKE/hall" <<'HALL'
#!/usr/bin/env bash
printf '%s |sock=%s|ses=%s|cli=%s\n' "$*" "${HALL_SOCKET_PATH-}" "${HALL_SESSION-}" "${HALL_CLIENT_SOCKET_PATH-}" >> "$STUB_LOG"
case $1 in --version) echo "hall 0.1.0"; exit 0 ;; esac
if [ "$1 ${2:-}" = 'tab help' ]; then
  echo "hall tab commands:" >&2
  if [ -n "${STUB_OLD:-}" ]; then echo "  hall tab create [--workspace <workspace_id>] [--cwd PATH] [--label TEXT] [--no-focus]" >&2
  else echo "  hall tab create [--workspace <workspace_id>] [--cwd PATH] [--label TEXT] [--no-focus] [--no-agent-resume]" >&2; fi
  if [ -n "${STUB_SLOW_HELP:-}" ]; then
    sleep 0.5; echo "  hall tab get <tab_id>" >&2; sleep 0.2; echo "  hall tab close <tab_id>" >&2
  fi
  exit 0
fi
case " $* " in *' --no-agent-resume '*)
  [ -n "${STUB_OLD:-}" ] && { echo "unknown option: --no-agent-resume" >&2; exit 2; } ;;
esac
mark=',"agent_resume":false'; [ -n "${STUB_UNMARKED:-}" ] && mark=''
case "$1 $2" in
  'session list')
    printf '{"sessions":[{"name":"other","default":false,"running":true,"socket_path":"/other.sock","session_dir":"/d"},{"name":"%s","default":true,"running":true,"socket_path":"%s","session_dir":"/d"}]}\n' \
      "${STUB_SES:-main}" "$STUB_SOCK"; exit 0 ;;
esac
[ "${HALL_SOCKET_PATH-}" = "$STUB_SOCK" ] || { printf '{"error":{"code":"connect_failed"}}\n' >&2; exit 1; }
case "$1 $2" in
  'status server') [ -n "${STUB_DOWN:-}" ] && exit 1; printf '{"result":{}}\n' ;;
  'workspace get')
    for w in ${STUB_WS:-}; do
      [ "$w" = "$3" ] || continue
      printf '{"result":{"workspace":{"workspace_id":"%s","label":"%s"}}}\n' "$3" "${STUB_LABEL:-}"; exit 0
    done
    printf '{"error":{"code":"workspace_not_found"}}\n' >&2; exit 1 ;;
  'workspace create')
    [ -n "${STUB_REFUSE:-}" ] && { printf '{"error":{"code":"workspace_create_failed","message":"no room at the inn"}}\n' >&2; exit 1; }
    case " $* " in *' --no-agent-resume '*) m=$mark ;; *) m='' ;; esac
    printf '{"result":{"workspace":{"workspace_id":"wNEW"},"tab":{"tab_id":"wNEW:t1"},"root_pane":{"pane_id":"wNEW:p1"%s}}}\n' "$m" ;;
  'worktree list')
    printf '{"result":{"worktrees":[{"path":"%s","open_workspace_id":"wLIEGE"}]}}\n' "${STUB_OPEN:-/nowhere}" ;;
  'worktree open')
    [ -n "${STUB_REFUSE:-}" ] && { printf '{"error":{"code":"worktree_open_failed","message":"no room"}}\n' >&2; exit 1; }
    if [ -n "${STUB_ALREADY:-}" ]; then
      printf '{"result":{"workspace":{"workspace_id":"wLIEGE"},"root_pane":{"pane_id":"wLIEGE:p1"},"already_open":true}}\n'
    else
      printf '{"result":{"workspace":{"workspace_id":"wWT"},"root_pane":{"pane_id":"wWT:p1"%s},"already_open":false}}\n' "$mark"
    fi ;;
  'tab create')
    [ -n "${STUB_REFUSE:-}" ] && { printf '{"error":{"code":"tab_create_failed","message":"no room"}}\n' >&2; exit 1; }
    ws=''; prev=''
    for a in "$@"; do [ "$prev" = --workspace ] && ws=$a; prev=$a; done
    [ -n "${STUB_TABS_FILE:-}" ] && printf '%s %s:t9' "$(cat "$STUB_TABS_FILE")" "$ws" > "$STUB_TABS_FILE"
    printf '{"result":{"tab":{"tab_id":"%s:t9"},"root_pane":{"pane_id":"%s:p9","tab_id":"%s:t9"%s}}}\n' "$ws" "$ws" "$ws" "$mark" ;;
  'tab list')
    [ -n "${STUB_TABS_FILE:-}" ] || exit 1
    printf '{"result":{"tabs":[%s],"type":"tab_list"}}\n' \
      "$(for t in $(cat "$STUB_TABS_FILE"); do printf '{"tab_id":"%s"},' "$t"; done | sed 's/,$//')" ;;
  'tab move')
    [ -n "${STUB_MOVE_FAIL:-}" ] && { printf '{"error":{"code":"tab_move_failed","message":"no"}}\n' >&2; exit 1; }
    [ "$4" = 0 ] || exit 2
    printf '%s' "$3 $(for t in $(cat "$STUB_TABS_FILE"); do [ "$t" = "$3" ] || printf '%s ' "$t"; done | sed 's/ $//')" > "$STUB_TABS_FILE"
    printf '{"result":{"type":"tab_list"}}\n' ;;
  'tab get')
    for t in ${STUB_TABS:-}; do [ "$t" = "$3" ] && { printf '{"result":{"tab":{"tab_id":"%s"}}}\n' "$3"; exit 0; }; done
    printf '{"error":{"code":"tab_not_found"}}\n' >&2; exit 1 ;;
  'pane get')
    if [ -n "${STUB_PANE_TABS_FILE:-}" ] && [ -f "$STUB_PANE_TABS_FILE" ]; then
      t=$(awk -v p="$3" '$1 == p { print $2; exit }' "$STUB_PANE_TABS_FILE")
      w=$(awk -v p="$3" '$1 == p { print $3; exit }' "$STUB_PANE_TABS_FILE")
      [ -n "$w" ] && w=$(printf ',"workspace_id":"%s"' "$w")
      [ -n "$t" ] && { printf '{"result":{"pane":{"pane_id":"%s","tab_id":"%s"%s,"cwd":"%s"}}}\n' "$3" "$t" "$w" "${STUB_CWD:-}"; exit 0; }
    fi
    for p in ${STUB_PANES:-}; do [ "$p" = "$3" ] && { printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s"}}}\n' "$3" "${STUB_CWD:-}"; exit 0; }; done
    [ -n "${STUB_PANE_ERR:-}" ] && { printf '{"error":{"code":"server_error"}}\n' >&2; exit 1; }
    printf '{"error":{"code":"pane_not_found"}}\n' >&2; exit 1 ;;
  'pane process-info')
    printf '{"result":{"process_info":{"foreground_processes":[{"name":"%s"}]}}}\n' "${STUB_FG:-zsh}" ;;
  'agent explain')
    [ -n "${STUB_EXPLAIN:-}" ] || exit 1
    printf '%s\n' "$STUB_EXPLAIN" ;;
  'workspace rename'|'workspace close'|'tab rename'|'tab close'|'pane close'|'pane run'|'pane send-keys')
    printf '{"result":{"type":"ok"}}\n' ;;
  *) exit 1 ;;
esac
HALL
chmod +x "$FAKE/hall"
export PATH="$FAKE:$PATH"
export REEVE_HALL_BIN="$FAKE/hall"
export STUB_SOCK="$SCRATCH/hall.sock"
S="@$STUB_SOCK"

# h <fn> <args...>   one hall backend function, in a subshell, its argv log fresh
h() { : > "$LOG"; ( . "$ROOT/bin/reeve-lib.sh"; . "$ROOT/backends/hall.sh"; "reeve_backend_hall_$@" ); }
hp() { ( . "$ROOT/bin/reeve-lib.sh"; . "$ROOT/backends/hall.sh"; "$@" ); }   # a private helper
calls() { cat "$LOG"; }

echo "--- 1. the server is found by socket, never by --session ---"
eq  "1 with nothing set, the default session hall lists"   "$(hp _h_sock)" "$STUB_SOCK"
eq  "1 HALL_SOCKET_PATH, as hall sets it in its panes"      "$(HALL_SOCKET_PATH=/pane.sock hp _h_sock)" /pane.sock
eq  "1 REEVE_HALL_SOCKET over both"                         "$(REEVE_HALL_SOCKET=/over.sock HALL_SOCKET_PATH=/pane.sock hp _h_sock)" /over.sock
: > "$LOG"; HALL_SESSION=x HALL_CLIENT_SOCKET_PATH=/c.sock hp _h pane get w1:p1 >/dev/null
has "1 a call names the server by its socket"               "$(calls)" "pane get w1:p1 |sock=$STUB_SOCK|"
nas "1 never with --session"                                "$(calls)" "--session"
has "1 with hall's own session variables taken away"        "$(calls)" "|ses=|cli="
eq  "1 the session name, outside hall: the default listed"  "$(STUB_SES=dev hp _h_place)" dev
eq  "1 inside a hall pane, its own session"                 "$(HALL_SOCKET_PATH=/p.sock HALL_SESSION=dev hp _h_place)" dev
eq  "1 which hall leaves unset for its default one"         "$(HALL_SOCKET_PATH=/p.sock hp _h_place)" default
eq  "1 REEVE_HALL_SESSION over everything"                  "$(REEVE_HALL_SESSION=x HALL_SESSION=dev hp _h_place)" x
eq  "1 place prints it, for the record and the listing"     "$(STUB_SES=dev h place)" dev
: > "$LOG"; out=$(REEVE_HALL_BIN="$SCRATCH/none" hp _h_sock); rc=$?
eq  "1 no binary: no socket, and nothing run"               "$out:$(calls)" ":"

echo "--- 2. the binary is hall's own, never herdr's ---"
eq  "2 REEVE_HALL_BIN"                                      "$(hp _hb)" "$FAKE/hall"
eq  "2 HALL_BIN_PATH, which hall sets in its panes, first"  "$(HALL_BIN_PATH=/x/hall hp _hb)" /x/hall
printf '/cfg/hall\n' > "$REEVE_HOME/config/hall-bin"
eq  "2 then config/hall-bin"                                "$(REEVE_HALL_BIN='' hp _hb)" /cfg/hall
rm -f "$REEVE_HOME/config/hall-bin"
eq  "2 then hall on PATH"                                   "$(REEVE_HALL_BIN='' hp _hb)" "$FAKE/hall"
eq  "2 and never HERDR_BIN_PATH, even with no hall at all"  "$(REEVE_HALL_BIN='' PATH=/usr/bin:/bin hp _hb; echo "rc=$?")" "rc=1"

echo "--- 3. available and describe ---"
h available; rc=$?
eq  "3 a server answering on the socket is available"       "$rc" 0
has "3 asked on that socket"                                "$(calls)" "status server --json |sock=$STUB_SOCK|"
out=$(STUB_DOWN=1 h available 2>&1); rc=$?
eq  "3 one that does not answer is not"                     "$rc" 1
has "3 saying where it looked"                              "$out" "hall server not running at $STUB_SOCK"
out=$(REEVE_HALL_BIN='' PATH=/usr/bin:/bin h available 2>&1); rc=$?
eq  "3 no binary is not available"                          "$rc" 1
has "3 saying how to name one"                              "$out" "set REEVE_HALL_BIN or config/hall-bin"
has "3 describe names hall, its version and its session"    "$(STUB_SES=dev h describe)" "hall 0.1.0 (session dev)"
out=$(STUB_OLD=1 h available 2>&1); rc=$?
eq  "3 a hall from before --no-agent-resume is not available" "$rc" 1
has "3 saying which binary, and what to do"                 "$out" "hall at $FAKE/hall predates --no-agent-resume; update hall"
has "3 so reeve-backend list says it is not usable"         "$(STUB_OLD=1 "$ROOT/bin/reeve-backend" list 2>&1 | grep '^hall')" "predates --no-agent-resume"
out=$(STUB_SLOW_HELP=1 h available 2>&1); rc=$?
eq  "3 a usage written slowly, the flag before the end, is read whole" "$rc" 0
eq  "3 and nothing is said against it"                      "$out" ''
out=$(STUB_SLOW_HELP=1 STUB_OLD=1 h available 2>&1); rc=$?
eq  "3 a slow usage without the flag still refuses"         "$rc" 1
: > "$TRAP"

echo "--- 4. ensure_group, as herdr.sh's ---"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61 w7' h ensure_group Aldric "w7$S")
eq  "4 the reeve's own workspace is preferred to a known one" "$out" "w61$S"
has "4 and renamed to the reeve's name"                     "$(calls)" "workspace rename w61 Aldric |sock=$STUB_SOCK"
nas "4 never HERDR_WORKSPACE_ID's"                          "$(calls)" "hwBOGUS"
out=$(STUB_LABEL=Aldric STUB_WS='w7' h ensure_group Aldric "w7$S")
eq  "4 outside hall, a known group still there is reused"   "$out" "w7$S"
nas "4 without creating another"                            "$(calls)" "workspace create"
out=$(REEVE_HALL_SOCKET=$STUB_SOCK STUB_WS='w7' h ensure_group Aldric "w7@/elsewhere.sock")
eq  "4 a known id from another server is not reused"        "$out" "wNEW$S"
out=$(REEVE_HAND=fix HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61' h ensure_group Bran)
eq  "4 a hand never takes the workspace it sits in"         "$out" "wNEW$S"
out=$(STUB_LABEL=Bran HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61 w7' h ensure_group Bran "w7$S" "w61$S" 2>"$SCRATCH/err")
eq  "4 an own workspace another reeve holds is passed over" "$out" "w7$S"
has "4 which it says"                                       "$(cat "$SCRATCH/err")" "hall: workspace w61 belongs to another live reeve"
out=$(STUB_LABEL=Aldric HALL_SOCKET_PATH=/elsewhere.sock REEVE_HALL_SOCKET=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61 w7' h ensure_group Aldric "w7$S")
eq  "4 an own workspace on another server is not this one"  "$out" "w7$S"
nas "4 and the same-numbered one here is not renamed"       "$(calls)" "workspace rename"

echo "--- 5. create_endpoint, kill, relabel ---"
# Each of these changes the server, so it needs one named (section 13): as
# from a reeve outside hall that set REEVE_HALL_SOCKET.
export REEVE_HALL_SOCKET=$STUB_SOCK
PLAIN="$SCRATCH/plain"; mkdir -p "$PLAIN"
out=$(h create_endpoint "$PLAIN" "Scout of Aldric" "w7$S")
eq  "5 with a group, a three field target"                  "${out%%#*}" "w7|w7:p9|w7:t9"
has "5 carrying its identity"                               "$out" "w7|w7:p9|w7:t9#c"
has "5 opened as a tab in that workspace"                   "$(calls)" "tab create --workspace w7 --cwd $PLAIN --label Scout of Aldric --no-focus"
has "5 marked so a hall restart drops it, never resumes it" "$(calls)" "tab create --workspace w7 --cwd $PLAIN --label Scout of Aldric --no-focus --no-agent-resume"
out=$(h create_endpoint "$PLAIN" "scout: x")
eq  "5 without a group, a workspace of its own"             "${out%%#*}" "wNEW|wNEW:p1"
has "5 marked the same way"                                 "$(calls)" "workspace create --cwd $PLAIN --label scout: x --no-focus --no-agent-resume"
REPO="$SCRATCH/repo"; git init -q "$REPO"
out=$(h create_endpoint "$REPO" "scout: x")
eq  "5 a git copy without a group, hall's worktree open"   "${out%%#*}" "wWT|wWT:p1"
has "5 marked the same way"                                 "$(calls)" "worktree open --path $REPO --label scout: x --no-focus --no-agent-resume"
# A server that takes the flag and does not mark the pane is a refusal, and
# what it made is closed: never a hand that would resume bare after a restart.
out=$(STUB_UNMARKED=1 h create_endpoint "$PLAIN" "Scout of Aldric" "w7$S" 2>&1); rc=$?
eq  "5 an unmarked tab is refused"                          "$rc" 1
has "5 saying the pane was not marked"                      "$out" "did not mark w7:p9 --no-agent-resume"
has "5 and its tab is closed"                               "$(calls)" "tab close w7:t9"
nas "5 never its reeve's workspace"                         "$(calls)" "workspace close"
out=$(STUB_UNMARKED=1 h create_endpoint "$REPO" "scout: x" 2>&1); rc=$?
eq  "5 an unmarked worktree open is refused"                "$rc" 1
has "5 and the workspace it made is closed"                 "$(calls)" "workspace close wWT"
out=$(STUB_UNMARKED=1 h create_endpoint "$PLAIN" "scout: x" 2>&1); rc=$?
eq  "5 an unmarked workspace is refused"                    "$rc" 1
has "5 and closed"                                          "$(calls)" "workspace close wNEW"
out=$(STUB_REFUSE=1 h create_endpoint "$PLAIN" "scout: x" 2>&1); rc=$?
eq  "5 a workspace create hall refuses fails"               "$rc" 1
has "5 echoing hall's own reason"                           "$out" "hall: workspace create refused: workspace_create_failed: no room at the inn"
out=$(STUB_REFUSE=1 h create_endpoint "$PLAIN" "scout: x" "w7$S" 2>&1)
has "5 a refused tab says why too"                          "$out" "hall: tab create refused: tab_create_failed: no room"
# A checkout hall already shows open is someone else's workspace: worktree open
# would hand back its root pane and rename it, so it is never asked.
out=$(STUB_OPEN=$REPO h create_endpoint "$REPO" "scout: x")
eq  "5 a checkout already open gets a workspace of its own" "${out%%#*}" "wNEW|wNEW:p1"
has "5 found by worktree list"                              "$(calls)" "worktree list --cwd $REPO"
nas "5 worktree open never runs on it"                      "$(calls)" "worktree open"
nas "5 nor is its workspace renamed"                        "$(calls)" "workspace rename"
out=$(STUB_ALREADY=1 h create_endpoint "$REPO" "scout: x" 2>"$SCRATCH/err")
eq  "5 already_open in the answer is discarded too"         "${out%%#*}" "wNEW|wNEW:p1"
nas "5 its workspace never closed"                          "$(calls)" "workspace close"
has "5 saying it was left alone"                            "$(cat "$SCRATCH/err")" "already open in workspace wLIEGE, which is left alone"
h ensure_group Aldric >/dev/null
has "5 the reeve's own group workspace is not marked"       "$(calls)" "workspace create --cwd $HOME --label Aldric --no-focus |"
h kill 'w7|w7:p9|w7:t9'
has "5 kill closes a nested hand's tab"                     "$(calls)" "tab close w7:t9"
nas "5 and never its reeve's workspace"                     "$(calls)" "workspace close"
h kill 'w5|w5:p1'
has "5 a two field target closes its own workspace"         "$(calls)" "workspace close w5"
h relabel 'w7|w7:p9|w7:t9' "Scout of Percy"
has "5 relabel renames the tab by id"                       "$(calls)" "tab rename w7:t9 Scout of Percy"
nas "5 never the workspace"                                 "$(calls)" "workspace rename"
STUB_PANES='w7:p9' STUB_FG=claude h launch 'w7|w7:p9|w7:t9' "env -u HERDR_WORKSPACE_ID -u HALL_WORKSPACE_ID REEVE_HAND='x' claude --go"; rc=$?
eq  "5 launch proves the harness behind both unsets"        "$rc" 0
has "5 run in the hand's pane, on the socket"               "$(calls)" "pane run w7:p9  env -u HERDR_WORKSPACE_ID"
# One leading space, so a shell ignoring space-prefixed lines keeps it out of
# the liege's history. The stub logs "$*", so the space shows as a double one.
has "5 typed with one leading space"                        "$(grep '^pane run ' "$LOG")" "pane run w7:p9  env -u"
nas "5 and only one"                                        "$(grep '^pane run ' "$LOG")" "pane run w7:p9   "
# A message to a hand is not a launch: send_text_submit passes the text through
# unprefixed, so exactly one space separates the pane from it in the log.
STUB_PANES='w7:p9' h send_text_submit 'w7|w7:p9|w7:t9' "hello hand"; rc=$?
eq  "5 send_text_submit delivers"                           "$rc" 0
eq  "5 its text goes unprefixed, no leading space"          "$(grep '^pane run ' "$LOG" | cut -d'|' -f1)" "pane run w7:p9 hello hand "
unset REEVE_HALL_SOCKET

echo "--- 6. label_own: its own tab only ---"
# Its own tab is the one its own pane, HALL_PANE_ID, sits in now, read live:
# HALL_TAB_ID is the tab hall spawned the pane in, stale once it is moved.
PT6="$SCRATCH/pane-tabs6"; printf 'w61:p1 w61:t1\n' > "$PT6"; export STUB_PANE_TABS_FILE="$PT6"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 HALL_TAB_ID=w61:t1 h label_own Aldric; rc=$?
eq  "6 its own tab, the one its pane is in"                 "$rc:$(grep '^tab rename' "$LOG" | cut -d'|' -f1)" "0:tab rename w61:t1 Aldric "
has "6 asked of its own pane"                               "$(calls)" "pane get w61:p1 |sock=$STUB_SOCK|"
printf 'w61:p1 w61:t3\n' > "$PT6"   # the pane moved to a tab of its own; t1 still holds the liege's
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 HALL_TAB_ID=w61:t1 h label_own Aldric; rc=$?
eq  "6 moved: the tab it is in now, never the old one"      "$rc:$(grep '^tab rename' "$LOG" | cut -d'|' -f1)" "0:tab rename w61:t3 Aldric "
: > "$PT6"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 HALL_TAB_ID=w61:t1 h label_own Aldric 2>"$SCRATCH/err"; rc=$?
eq  "6 a pane whose tab cannot be read labels nothing"      "$rc:$(grep -c '^tab rename' "$LOG")" "1:0"
has "6 saying so"                                           "$(cat "$SCRATCH/err")" "the tab of pane w61:p1 cannot be read"
printf 'w61:p1 w61:t1\n' > "$PT6"
HALL_SOCKET_PATH=$STUB_SOCK HALL_TAB_ID=w61:t1 h label_own Aldric 2>"$SCRATCH/err"; rc=$?
eq  "6 never HALL_TAB_ID or HERDR_TAB_ID without its pane"  "$rc:$(grep -c '^tab rename' "$LOG"):$(grep -c . "$LOG")" "1:0:0"
has "6 saying it has none of its own"                       "$(cat "$SCRATCH/err")" "no HALL_PANE_ID"
REEVE_HALL_SOCKET=/elsewhere.sock HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 h label_own Aldric 2>/dev/null; rc=$?
eq  "6 never a tab on another server"                       "$rc:$(grep -c '^tab rename' "$LOG")" "1:0"
REEVE_HAND=one HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 h label_own Aldric 2>/dev/null; rc=$?
eq  "6 never from a hand"                                   "$rc:$(grep -c '^tab rename' "$LOG")" "1:0"
unset STUB_PANE_TABS_FILE

echo "--- 7. pane_gone and pane_vacant ask the socket they are given ---"
pg() { h "$@" && echo yes || echo no; }
eq  "7 gone: a pane its server says is not found"           "$(STUB_PANES='' pg pane_gone w1:p1 "$STUB_SOCK")" yes
has "7 asked on that socket directly"                       "$(calls)" "pane get w1:p1 |sock=$STUB_SOCK|"
nas "7 with no session lookup"                              "$(calls)" "session list"
eq  "7 an existing pane is not gone"                        "$(STUB_PANES='w1:p1' pg pane_gone w1:p1 "$STUB_SOCK")" no
eq  "7 a server error proves nothing"                       "$(STUB_PANES='' STUB_PANE_ERR=1 pg pane_gone w1:p1 "$STUB_SOCK")" no
eq  "7 nor a socket nothing answers on"                     "$(STUB_PANES='' pg pane_gone w1:p1 /elsewhere.sock)" no
eq  "7 nor no socket at all"                                "$(STUB_PANES='' pg pane_gone w1:p1 '')" no
eq  "7 vacant: a pane running only a shell"                 "$(STUB_PANES='w1:p1' STUB_FG=zsh pg pane_vacant w1:p1 "$STUB_SOCK")" yes
eq  "7 not vacant: a pane running a harness"                "$(STUB_PANES='w1:p1' STUB_FG=claude pg pane_vacant w1:p1 "$STUB_SOCK")" no

echo "--- 8. through reeve-backend ---"
eq  "8 REEVE_BACKEND=hall resolves hall"                    "$(REEVE_BACKEND=hall "$ROOT/bin/reeve-backend" resolve)" hall
eq  "8 and herdr stays the default"                         "$("$ROOT/bin/reeve-backend" resolve)" herdr
: > "$LOG"
STUB_PANES='w7:p9' "$ROOT/bin/reeve-backend" call target_exists 'w7|w7:p9|w7:t9' --backend hall; rc=$?
eq  "8 a call reaches hall"                                 "$rc" 0
has "8 on its socket"                                       "$(calls)" "pane get w7:p9 |sock=$STUB_SOCK|"
has "8 list shows hall available"                           "$("$ROOT/bin/reeve-backend" list 2>&1)" "hall     available   hall 0.1.0"
# list asks every backend, and herdr's own row runs herdr: the trap's, here.
# That is herdr.sh, not this one, so the trap starts over.
: > "$TRAP"

echo "--- 9. a reeve inside hall: its pane key, its place, its name gate ---"
SESS="$REEVE_HOME/state/sessions"
inhall() { # inhall <sid> <pane> [args...]   reeve-name inside hall
  local sid=$1 pane=$2; shift 2
  : > "$LOG"; printf '%s w61:t2\n' "$pane" > "$SCRATCH/pane-tabs9"
  env HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_PANE_ID="$pane" HALL_TAB_ID=w61:t2 \
    HALL_WORKSPACE_ID=w61 HALL_SESSION=dev REEVE_BACKEND=hall REEVE_SESSION="$sid" \
    STUB_WS=w61 STUB_TABS=w61:t2 STUB_PANE_TABS_FILE="$SCRATCH/pane-tabs9" "$ROOT/bin/reeve-name" "$@" 2>"$SCRATCH/err"
}
out=$(inhall r1 w61:p1)
eq  "9 the pane key is hall's pane on hall's socket"        "$(cat "$SESS/r1/pane")" "w61:p1@$STUB_SOCK"
eq  "9 its place: hall and the session it is in"            "$(cat "$SESS/r1/place")" "hall dev"
has "9 HALL_ENV opens the label gate: its workspace"        "$(calls)" "workspace rename w61 $out |sock=$STUB_SOCK"
has "9 and its own tab"                                     "$(calls)" "tab rename w61:t2 $out |sock=$STUB_SOCK"
eq  "9 its group is kept per backend"                       "$(cat "$SESS/r1/group.hall")" "w61$S"
REEVE_SESSION=r1 HERDR_ENV='' HALL_ENV='' HERDR_PANE_ID=w1:p1 HERDR_SOCKET_PATH=/h.sock \
  bash -c '. "$1/bin/reeve-lib.sh"; pane_store r1' _ "$ROOT"
eq  "9 moved to a herdr pane: the herdr key"                "$(cat "$SESS/r1/pane")" "w1:p1@/h.sock"
eq  "9 and no place, so it reads herdr as before"           "$([ -f "$SESS/r1/place" ] && echo kept || echo gone)" gone
eq  "9 session_backend reads herdr without one"             "$(bash -c '. "$1/bin/reeve-lib.sh"; session_backend r1' _ "$ROOT")" herdr
printf 'hall dev\n' > "$SESS/r1/place"
eq  "9 and hall with one"                                   "$(bash -c '. "$1/bin/reeve-lib.sh"; session_backend r1' _ "$ROOT")" hall
# A place hall could not name, from a pane with no socket set when no default
# session was listed, is asked again on the next heartbeat, not kept for life.
storehall() { # storehall <sid> <pane>   pane_store inside hall, on its socket
  env HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_PANE_ID="$2" HALL_SESSION=dev REEVE_SESSION="$1" \
    bash -c '. "$1/bin/reeve-lib.sh"; pane_store "$2"' _ "$ROOT" "$1"
}
mkdir -p "$SESS/r2"; printf 'w62:p1@%s\n' "$STUB_SOCK" > "$SESS/r2/pane"
printf 'hall \n' > "$SESS/r2/place"
storehall r2 w62:p1
eq  "9 a place with no session name is asked again"         "$(cat "$SESS/r2/place")" "hall dev"
printf 'hall kept\n' > "$SESS/r2/place"
storehall r2 w62:p1
eq  "9 one with a name is kept, the pane unmoved"           "$(cat "$SESS/r2/place")" "hall kept"

echo "--- 10. a dispatch on hall ---"
git init -q "$SCRATCH/web"
git -C "$SCRATCH/web" -c user.email=r@invalid -c user.name=r -c commit.gpgsign=false commit -q --allow-empty -m init
python3 - "$CLAUDE_CONFIG" "$SCRATCH/web" <<'PY'
import json,sys,os
json.dump({"projects":{os.path.realpath(sys.argv[2]):{"hasTrustDialogAccepted":True}}},open(sys.argv[1],"w"))
PY
STUB="$SCRATCH/root"
mkdir -p "$STUB/backends" "$STUB/harnesses"
cp -R "$ROOT/offices" "$STUB/offices"
cp "$ROOT/backends/hall.sh" "$STUB/backends/hall.sh"
cat > "$STUB/harnesses/stub.toml" <<'HARNESS'
bin = "true"
verified = true
launch = "{bin} {prompt}"
prompt_mode = "argv"
HARNESS
"$ROOT/bin/reeve-survey" --register web --manor product --path "$SCRATCH/web" >/dev/null
# The reeve runs in a hall pane, as hall starts one: its own variables and
# REEVE_BACKEND=hall beside the herdr ones it also carries.
lead() { env REEVE_SESSION=lead HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_PANE_ID=w3:p1 \
           HALL_WORKSPACE_ID=w3 REEVE_BACKEND=hall STUB_SES=dev "$@"; }
lead "$ROOT/bin/reeve-name" claim Escanor >/dev/null 2>&1
lead "$ROOT/bin/reeve-brief" one web --office scout >/dev/null 2>&1
f="$REEVE_HOME/errands/one/brief.md"
sed -e 's/{INTENT}/x/' -e 's/{SPEC}/y/' "$f" > "$f.f" && mv "$f.f" "$f"
: > "$LOG"
OUT=$(lead REEVE_ROOT="$STUB" STUB_WS=wNEW STUB_FG=true "$ROOT/bin/reeve-dispatch" one --harness stub 2>&1); RC=$?
eq  "10 a dispatch on hall succeeds"                        "$RC" 0
has "10 dispatch still makes the reeve's group workspace"   "$(calls)" "workspace create --cwd $HOME --label Escanor --no-focus |sock=$STUB_SOCK"
has "10 and says it made it"                                "$OUT" "hall: created workspace wNEW for Escanor on $STUB_SOCK"
M="$REEVE_HOME/state/one.meta"
eq  "10 the record says hall"                               "$(grep '^backend=' "$M")" "backend=hall"
eq  "10 and the session the hand is in"                     "$(grep '^place=' "$M")" "place=default"
has "10 its target is a tab in the reeve's group"           "$(grep '^target=' "$M")" "target=wNEW|wNEW:p9|wNEW:t9#c"
has "10 the hand loses hall's workspace variable too"       "$(calls)" "pane run wNEW:p9  env -u HERDR_WORKSPACE_ID -u HALL_WORKSPACE_ID REEVE_HAND='one' true"
L="$REEVE_HOME/errands/one/launch"
eq  "10 the launch is recorded, one line"                   "$(wc -l < "$L" | tr -d ' ')" 1
has "10 the record is the line handed to the backend"       "$(cat "$L")" "Z env -u HERDR_WORKSPACE_ID -u HALL_WORKSPACE_ID REEVE_HAND='one' true"
eq  "10 stamped in UTC, then the line exactly"              "$(sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z //' "$L")" \
    "$(grep '^pane run wNEW:p9 ' "$LOG" | sed -e 's/^pane run wNEW:p9  //' -e 's/ |sock=.*//')"
nas "10 every call on the socket, none by session"          "$(calls)" "--session"

# A hall from before the flag refuses at the availability check, before any
# copy is made, so the errand can go out once hall is updated.
lead "$ROOT/bin/reeve-brief" two web --office scout >/dev/null 2>&1
f="$REEVE_HOME/errands/two/brief.md"
sed -e 's/{INTENT}/x/' -e 's/{SPEC}/y/' "$f" > "$f.f" && mv "$f.f" "$f"
OUT=$(lead REEVE_ROOT="$STUB" STUB_WS=wNEW STUB_OLD=1 "$ROOT/bin/reeve-dispatch" two --harness stub 2>&1); RC=$?
eq  "10 a dispatch on a hall without the flag refuses"      "$RC" 1
has "10 saying hall needs updating"                         "$OUT" "predates --no-agent-resume; update hall"
eq  "10 before any copy was made"                           "$([ -e "$(grep '^worktree=' "$REEVE_HOME/state/two.meta" | cut -d= -f2-)" ] && echo made || echo none)" none

echo "--- 11. after a hall restart the hand's pane is gone, and it reads stale ---"
# hall drops a --no-agent-resume pane on restore, and the tab it leaves empty.
# The hand's target no longer resolves: its pane is not found, or its id now
# names another pane. Either reads missing, so the watch says stale and the
# reeve sends it out again. A server that does not answer proves nothing.
T=$(grep '^target=' "$M" | cut -d= -f2-)
eq  "11 a live hand reads alive"                            "$(STUB_PANES=wNEW:p9 STUB_FG=claude h agent_state "$T")" alive
eq  "11 its pane not found reads missing"                   "$(STUB_PANES='' h agent_state "$T")" missing
eq  "11 its pane id now another pane's reads missing"       "$(REEVE_IDENT_TRIES=1 STUB_PANES=wNEW:p9 STUB_CWD=/elsewhere STUB_FG=claude h agent_state "$T")" missing
eq  "11 a server that does not answer is not proof"         "$(STUB_PANES='' STUB_DOWN=1 h agent_state "$T")" unreadable
"$ROOT/bin/reeve-say" "$REEVE_HOME/errands/one/status" working 'mapping the parser' >/dev/null
OUT=$(lead REEVE_ROOT="$STUB" STUB_WS=wNEW STUB_PANES='' "$ROOT/bin/reeve-sentry" --once --no-reap 2>&1)
has "11 the watch says stale, its session gone"             "$OUT" "stale: one left no result and its session is missing, last reported working"
nas "11 not closed with its reeve's workspace, still there" "$OUT" "closed with its reeve's workspace"
OUT=$(lead REEVE_ROOT="$STUB" STUB_WS=wNEW STUB_PANES='' "$ROOT/bin/reeve-status" one 2>/dev/null | sed -n 's/^process  *//p')
eq  "11 the status shows the session gone"                  "$OUT" missing
# And the reeve sends it out again from its brief, into the copy it left.
WT=$(grep '^worktree=' "$M" | cut -d= -f2-)
: > "$LOG"
OUT=$(lead REEVE_ROOT="$STUB" STUB_WS=wNEW STUB_PANES='' STUB_FG=true "$ROOT/bin/reeve-dispatch" one --harness stub 2>&1); RC=$?
eq  "11 dispatching it again relaunches it"                 "$RC" 0
has "11 into the copy it left"                              "$OUT" "relaunching onto the existing copy $WT"
has "11 a fresh pane, marked like the first"                "$(calls)" "tab create --workspace wNEW --cwd $WT --label Scout of Escanor --no-focus --no-agent-resume"
has "11 told it is a relaunch"                              "$(calls)" "This is a relaunch"
has "11 its status file says so"                            "$(tail -n 1 "$REEVE_HOME/errands/one/status")" "relaunched onto existing copy after its session was lost"
eq  "11 the relaunch appends its own launch line"           "$(wc -l < "$REEVE_HOME/errands/one/launch" | tr -d ' ')" 2
has "11 the relaunch line is the one it ran"                "$(tail -n 1 "$REEVE_HOME/errands/one/launch")" "This is a relaunch"
nas "11 and the first launch's line is kept as it was"      "$(head -n 1 "$REEVE_HOME/errands/one/launch")" "This is a relaunch"

echo "--- 12. herdr was never run, HERDR_* never read ---"
eq  "12 the trap herdr was never called"                    "$(cat "$TRAP" 2>/dev/null)" ''
nas "12 no bogus herdr value reached any hall call"         "$(cat "$LOG")" "BOGUS"
eq  "12 hall.sh reads no HERDR_ variable"                   "$(grep -nE '\$\{?HERDR_' "$ROOT/backends/hall.sh")" ''
eq  "12 and never runs herdr or passes --session"           "$(grep -nE '(^|[^_a-z])herdr [a-z]|--session' "$ROOT/backends/hall.sh" | grep -v '^[0-9]*: *#')" ''

echo "--- 13. a repro that strips hall's socket changes no server ---"
# The ghost workspaces: a hand's ad hoc reeve-name, run from its hall pane with
# HALL_ENV, HALL_PANE_ID, HALL_SOCKET_PATH and REEVE_HAND stripped and the rest
# inherited (HERDR_ENV=1, REEVE_BACKEND=hall, HALL_BIN_PATH, HALL_TAB_ID), over
# a throwaway home. It reached the default session's server and made a
# workspace under the name. The stub is that default server here.
GH="$SCRATCH/ghost"
ghost() { # ghost <sid> [VAR=value...]   that repro's reeve-name, bare
  local sid=$1; shift
  rm -rf "$GH"; mkdir -p "$GH/state" "$GH/config"; : > "$LOG"
  printf 'w7:p1 w7:t92\n' > "$SCRATCH/pane-tabs13"
  env -u REEVE_HALL_BIN REEVE_HOME="$GH" REEVE_SESSION="$sid" REEVE_BACKEND=hall HALL_BIN_PATH="$FAKE/hall" \
    HERDR_ENV=1 HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SCRATCH/fake-herdr.sock" HALL_TAB_ID=w7:t92 \
    STUB_WS='w7 w8' STUB_TABS='w7:t92' STUB_PANE_TABS_FILE="$SCRATCH/pane-tabs13" "$@" "$ROOT/bin/reeve-name" 2>"$SCRATCH/err"
}
changed() { grep -E '^(workspace (create|rename|close)|tab (create|rename|close)|pane (close|run|send-keys)|worktree open) ' "$LOG"; }
out=$(ghost n5)
eq  "13 the repro still gets its name"                      "$out" Aldric
eq  "13 no workspace made, renamed or closed, no tab touched" "$(changed)" ''
eq  "13 and no group recorded in the throwaway home"        "$(ls "$GH/state/sessions/n5/" | grep -c '^group')" 0
out=$(ghost n5 HALL_ENV=1)
eq  "13 HALL_ENV alone, no pane or socket: nothing changed" "$(changed)" ''
out=$(ghost n5 HALL_ENV=1 HALL_PANE_ID=w7:p1 HALL_WORKSPACE_ID=w7)
eq  "13 nor with its workspace id but no socket"            "$(changed)" ''
out=$(ghost n5 HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_WORKSPACE_ID=w7)
eq  "13 nor with the socket but no pane of its own"         "$(changed)" ''
# The full pane env still labels, its own workspace and tab (section 9 too).
out=$(ghost n5 HALL_ENV=1 HALL_PANE_ID=w7:p1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_WORKSPACE_ID=w7)
has "13 a real hall pane still relabels its own workspace"  "$(changed)" "workspace rename w7 Aldric |sock=$STUB_SOCK"
has "13 and its own tab"                                    "$(changed)" "tab rename w7:t92 Aldric |sock=$STUB_SOCK"
# A real pane whose workspace is another reeve's: label_group never creates,
# the next dispatch does.
mkdir -p "$GH/state/sessions/r9"; printf 'Bran\n' > "$GH/state/sessions/r9/name"
out=$(rm -rf "$GH/state/sessions/n5"; : > "$LOG"
      env -u REEVE_HALL_BIN REEVE_HOME="$GH" REEVE_SESSION=n6 REEVE_BACKEND=hall HALL_BIN_PATH="$FAKE/hall" \
        HALL_ENV=1 HALL_PANE_ID=w7:p2 HALL_SOCKET_PATH="$STUB_SOCK" STUB_WS='w7' \
        "$ROOT/bin/reeve-name" 2>"$SCRATCH/err")
nas "13 a reeve with no workspace to relabel makes none"    "$(changed)" "workspace create"
eq  "13 and records no group"                               "$(ls "$GH/state/sessions/n6/" | grep -c '^group')" 0

# The backend's own guard: a call that changes the server needs a socket named
# by REEVE_HALL_SOCKET or HALL_SOCKET_PATH, never the default session's.
out=$(h ensure_group Aldric 2>"$SCRATCH/err"); rc=$?
eq  "13 no socket named: ensure_group makes nothing"        "$rc:$out:$(changed)" "1::"
has "13 saying why"                                         "$(cat "$SCRATCH/err")" "hall: workspace create refused: it changes the server and no socket is named"
h kill 'w5|w5:p1' 2>"$SCRATCH/err"; rc=$?
eq  "13 kill closes nothing on the default session"         "$rc:$(changed)" '1:'
has "13 and says why, for teardown to repeat"               "$(cat "$SCRATCH/err")" "hall: workspace close refused: it changes the server and no socket is named"
h kill 'w7|w7:p9|w7:t9' 2>"$SCRATCH/err"; rc=$?
eq  "13 nor a nested hand's tab"                            "$rc:$(changed)" '1:'
has "13 saying so for the tab"                              "$(cat "$SCRATCH/err")" "hall: tab close refused"
REEVE_HALL_SOCKET=$STUB_SOCK STUB_TABS='w7:t9' h kill 'w7|w7:p9|w7:t9'; rc=$?
has "13 with a socket named, kill closes the tab"           "$rc:$(changed)" "0:tab close w7:t9 |sock=$STUB_SOCK"
# deny: Escape at a dialog. The key changes the server, so a socket pinned for
# it is a named one or none: the default session never gets the key.
STUB_PANES='w7:p9' STUB_EXPLAIN='{"state":"blocked"}' h dismiss_dialog 'w7|w7:p9' 2>"$SCRATCH/err"; rc=$?
eq  "13 deny sends no key to the default session"           "$rc:$(changed)" '1:'
has "13 saying why"                                         "$(cat "$SCRATCH/err")" "hall: pane send-keys refused: it changes the server and no socket is named"
nas "13 and reads nothing first"                            "$(calls)" "agent explain"
STUB_PANES='w7:p9' STUB_EXPLAIN='{"state":"blocked"}' REEVE_HALL_SOCKET=$STUB_SOCK h dismiss_dialog 'w7|w7:p9'; rc=$?
has "13 with a socket named, deny sends Escape there"       "$rc:$(changed)" "0:pane send-keys w7:p9 esc |sock=$STUB_SOCK"
STUB_PANES='w7:p9' STUB_EXPLAIN='{"state":"blocked"}' HALL_SOCKET_PATH=$STUB_SOCK h dismiss_dialog 'w7|w7:p9'; rc=$?
has "13 and inside a hall pane, on its own socket"          "$rc:$(changed)" "0:pane send-keys w7:p9 esc |sock=$STUB_SOCK"
# doctor and reeve-backend list print describe: ok there is not "will dispatch".
has "13 describe says a change will refuse"                 "$(h describe)" "no socket named, so dispatch, kill, relabel and deny will refuse: set REEVE_HALL_SOCKET"
has "13 as reeve-backend list prints it"                    "$("$ROOT/bin/reeve-backend" list 2>/dev/null | grep '^hall')" "no socket named, so dispatch"
nas "13 not with REEVE_HALL_SOCKET"                         "$(REEVE_HALL_SOCKET=$STUB_SOCK h describe)" "no socket named"
nas "13 nor inside a hall pane"                             "$(HALL_SOCKET_PATH=$STUB_SOCK h describe)" "no socket named"
h relabel 'w7|w7:p9|w7:t9' "Scout of Percy" 2>"$SCRATCH/err"; rc=$?
eq  "13 nor does relabel rename anything"                   "$rc:$(changed)" '1:'
has "13 and says how to name a server"                      "$(cat "$SCRATCH/err")" "set REEVE_HALL_SOCKET"
STUB_PANES='w7:p9' h target_exists 'w7|w7:p9|w7:t9'; rc=$?
eq  "13 a read still finds the default session"             "$rc" 0
has "13 on its socket"                                      "$(calls)" "pane get w7:p9 |sock=$STUB_SOCK|"
out=$(REEVE_HALL_SOCKET=$STUB_SOCK h ensure_group Aldric 2>"$SCRATCH/err")
eq  "13 with a socket named, the create goes through"       "$out" "wNEW$S"
has "13 and is said, with its server"                       "$(cat "$SCRATCH/err")" "hall: created workspace wNEW for Aldric on $STUB_SOCK"
out=$(REEVE_GROUP_NO_CREATE=1 REEVE_HALL_SOCKET=$STUB_SOCK h ensure_group Aldric 2>/dev/null); rc=$?
eq  "13 no-create mode with nothing to relabel: rc 1"       "$rc:$out" "1:"
eq  "13 and nothing made"                                   "$(changed)" ''
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61' h ensure_group Aldric)
eq  "13 no-create mode still relabels its own workspace"    "$out" "w61$S"
out=$(REEVE_GROUP_NO_CREATE=1 REEVE_HALL_SOCKET=$STUB_SOCK STUB_LABEL=Aldric STUB_WS='w7' h ensure_group Aldric "w7$S")
eq  "13 and reuses a known one"                             "$out" "w7$S"

echo "--- 14. the reeve's own tab is first in its workspace ---"
# hall appends every new tab, so a reeve relaunched in a new tab after its
# hands, or started in a later one, sits behind them. Each hand's tab and each
# reeve-name put the reeve's own tab first again; the rest keep their order.
# Its own tab is the one its pane, HALL_PANE_ID, sits in now, read live, never
# HALL_TAB_ID, which a pane move leaves naming the old tab. Best effort: a
# failure is a note, never a failed call.
TF="$SCRATCH/tabs"; export STUB_TABS_FILE="$TF"
PT="$SCRATCH/pane-tabs"; export STUB_PANE_TABS_FILE="$PT"
moves() { grep -c '^tab move ' "$LOG"; }
printf 'w7:p1 w7:t1\nw61:p1 w61:t2\n' > "$PT"
printf 'w7:t3 w7:t4 w7:t1' > "$TF"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S"); rc=$?
eq  "14 a hand's tab opens as before"                       "$rc:${out%%#*}" "0:w7|w7:p9|w7:t9"
has "14 the reeve's tab, read from its own pane"            "$(calls)" "pane get w7:p1 |sock=$STUB_SOCK"
has "14 the reeve's tab, third, is moved to the front"      "$(calls)" "tab move w7:t1 0 |sock=$STUB_SOCK"
eq  "14 the hands keep their order after it, the new last"  "$(cat "$TF")" "w7:t1 w7:t3 w7:t4 w7:t9"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 already first: no move"                             "$(moves)" 0
has "14 asked by listing the tabs"                          "$(calls)" "tab list --workspace w7 |sock=$STUB_SOCK"
# The liege's shell and the reeve shared w7:t1; the reeve's pane was moved to a
# new tab, w7:t5, and put first. HALL_TAB_ID still says w7:t1, the liege's now.
printf 'w7:p1 w7:t5\n' > "$PT"
printf 'w7:t5 w7:t1 w7:t3' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 HALL_TAB_ID=w7:t1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 a moved pane: its tab first already, nothing moves" "$(moves):$(cat "$TF")" "0:w7:t5 w7:t1 w7:t3 w7:t9"
printf 'w7:t1 w7:t3 w7:t5' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 HALL_TAB_ID=w7:t1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 a moved pane's live tab is moved, never the old one" "$(grep '^tab move ' "$LOG" | cut -d'|' -f1):$(cat "$TF")" "tab move w7:t5 0 :w7:t5 w7:t1 w7:t3 w7:t9"
: > "$PT"
printf 'w7:t3 w7:t1' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 HALL_TAB_ID=w7:t1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null 2>"$SCRATCH/err"
eq  "14 a pane whose tab cannot be read: no move, no note"  "$(moves):$(grep -c '^tab list' "$LOG"):$(grep -c . "$SCRATCH/err")" "0:0:0"
HALL_SOCKET_PATH=$STUB_SOCK HALL_TAB_ID=w7:t1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 no HALL_PANE_ID: nothing asked, HALL_TAB_ID unused" "$(moves):$(grep -c '^pane get' "$LOG")" "0:0"
printf 'w7:p1 w7:t1\nw61:p1 w61:t2\n' > "$PT"
printf 'w7:t3 w7:t1' > "$TF"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 STUB_MOVE_FAIL=1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" 2>"$SCRATCH/err"); rc=$?
eq  "14 a refused move still opens the hand"                "$rc:${out%%#*}" "0:w7|w7:p9|w7:t9"
eq  "14 with one note"                                      "$(grep -c . "$SCRATCH/err")" 1
has "14 saying the reeve's tab stays where it is"           "$(cat "$SCRATCH/err")" "could not move this reeve's tab w7:t1 to the front of workspace w7"
printf 'w7:t3 w7:t1' > "$TF"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 STUB_TABS_FILE= h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" 2>"$SCRATCH/err"); rc=$?
eq  "14 tabs that cannot be listed: the hand opens"         "$rc:${out%%#*}:$(moves)" "0:w7|w7:p9|w7:t9:0"
has "14 with a note"                                        "$(cat "$SCRATCH/err")" "could not list the tabs of workspace w7"
printf 'w7:t3 w7:t4' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 a reeve sitting in another workspace moves nothing" "$(moves):$(grep -c '^pane get w61:p1' "$LOG")" "0:1"
printf 'w7:p1 w7:t8\n' > "$PT"
printf 'w7:t3 w7:t4' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 a tab id not in the workspace's list moves nothing" "$(moves)" 0
printf 'w7:p1 w7:t1\nw61:p1 w61:t2\n' > "$PT"
printf 'w7:t3 w7:t1' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 REEVE_HAND=x h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 never from a hand"                                  "$(moves)" 0
REEVE_HALL_SOCKET=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 never a tab id off the server it talks to"          "$(moves)" 0
for v in off OFF 0 no No false FALSE; do
  printf '%s\n' "$v" > "$REEVE_HOME/config/reeve-tab-first"
  HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
  eq  "14 config/reeve-tab-first $v leaves the order alone" "$(moves):$(grep -c '^tab list' "$LOG")" "0:0"
done
printf 'on\n' > "$REEVE_HOME/config/reeve-tab-first"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "Mason of Aldric" "w7$S" >/dev/null
eq  "14 config/reeve-tab-first on keeps it"                 "$(moves)" 1
rm -f "$REEVE_HOME/config/reeve-tab-first"
HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p1 h create_endpoint "$PLAIN" "scout: x" >/dev/null
nas "14 a hand with a workspace of its own lists no tabs"   "$(calls)" "tab list"
# reeve-name's path: ensure_group under REEVE_GROUP_NO_CREATE, the own
# workspace or a known one; a dispatch's ensure_group leaves it to the hand's
# tab, so a refused move is said once.
printf 'w61:t5 w61:t6 w61:t2' > "$TF"
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61' h ensure_group Aldric)
eq  "14 reeve-name's relabel puts its tab first"            "$out:$(cat "$TF")" "w61$S:w61:t2 w61:t5 w61:t6"
printf 'w7:p2 w7:t2\n' >> "$PT"
printf 'w7:t5 w7:t2' > "$TF"
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w7:p2 STUB_LABEL=Aldric STUB_WS='w7' h ensure_group Aldric "w7$S")
eq  "14 in a known workspace too"                           "$out:$(cat "$TF")" "w7$S:w7:t2 w7:t5"
printf 'w61:t5 w61:t2' > "$TF"
out=$(REEVE_GROUP_NO_CREATE=1 STUB_LABEL=Bran HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61' \
        h ensure_group Bran "" "w61$S" 2>/dev/null)
eq  "14 never in a workspace another reeve holds"           "$(moves):$(cat "$TF")" "0:w61:t5 w61:t2"
printf 'w61:t5 w61:t2' > "$TF"
HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61' h ensure_group Aldric >/dev/null
eq  "14 a dispatch's ensure_group leaves it to the hand"    "$(moves)" 0

# Through a dispatch: the reeve in its own workspace, third behind two hands.
lead2() { env REEVE_SESSION=lead2 HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_PANE_ID=w4:p1 \
            HALL_WORKSPACE_ID=w4 HALL_TAB_ID=w4:t1 REEVE_BACKEND=hall STUB_WS=w4 "$@"; }
lead2 "$ROOT/bin/reeve-name" claim Percy >/dev/null 2>&1
d14() { # d14 <id> [VAR=value...]   brief and dispatch one scout from lead2
  local id=$1; shift
  lead2 "$ROOT/bin/reeve-brief" "$id" web --office scout >/dev/null 2>&1
  f="$REEVE_HOME/errands/$id/brief.md"
  sed -e 's/{INTENT}/x/' -e 's/{SPEC}/y/' "$f" > "$f.f" && mv "$f.f" "$f"
  : > "$LOG"
  lead2 REEVE_ROOT="$STUB" STUB_FG=true "$@" "$ROOT/bin/reeve-dispatch" "$id" --harness stub 2>&1
}
printf 'w4:p1 w4:t1\n' > "$PT"
printf 'w4:t2 w4:t3 w4:t1' > "$TF"
OUT=$(d14 three); RC=$?
eq  "14 a dispatch with the reeve's tab third succeeds"     "$RC" 0
has "14 its hand opens in the reeve's workspace"            "$(grep '^target=' "$REEVE_HOME/state/three.meta")" "target=w4|w4:p9|w4:t9#c"
eq  "14 and the reeve's tab is moved first, once"           "$(moves):$(cat "$TF")" "1:w4:t1 w4:t2 w4:t3 w4:t9"
OUT=$(d14 four); RC=$?
eq  "14 already first: the dispatch moves nothing"          "$RC:$(moves)" "0:0"
printf 'w4:t2 w4:t1' > "$TF"
OUT=$(d14 five STUB_MOVE_FAIL=1); RC=$?
eq  "14 a refused move: the dispatch still succeeds"        "$RC" 0
eq  "14 saying so once"                                     "$(printf '%s\n' "$OUT" | grep -c "could not move this reeve's tab")" 1
# The reeve's pane moved out of w4:t1, which the liege's shell still holds, to
# w4:t6; its HALL_TAB_ID still says w4:t1. The dispatch moves w4:t6, never t1.
printf 'w4:p1 w4:t6\n' > "$PT"
printf 'w4:t1 w4:t2 w4:t6' > "$TF"
OUT=$(d14 six); RC=$?
eq  "14 a moved reeve pane: the dispatch moves its live tab" "$RC:$(grep '^tab move ' "$LOG" | cut -d'|' -f1):$(cat "$TF")" "0:tab move w4:t6 0 :w4:t6 w4:t1 w4:t2 w4:t9"
unset STUB_TABS_FILE STUB_PANE_TABS_FILE

echo "--- 15. the reeve's own workspace is the one its pane sits in now ---"
# HALL_WORKSPACE_ID names the workspace the reeve's pane started in. A pane
# moved since (`hall pane move --new-workspace`, or into another workspace's
# tab) leaves it naming the old one, which may hold the liege's own panes: its
# own workspace is read live from its pane, as its tab is, and the old one is
# never relabelled. Unread, HALL_WORKSPACE_ID stands, as it did.
PT="$SCRATCH/pane-tabs15"; export STUB_PANE_TABS_FILE="$PT"
TF="$SCRATCH/tabs15"
renames() { grep '^workspace rename ' "$LOG" | cut -d'|' -f1; }
printf 'w61:p1 w7:t2 w7\n' > "$PT"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' h ensure_group Aldric); rc=$?
eq  "15 a moved pane: the workspace it sits in now"         "$rc:$out" "0:w7$S"
eq  "15 that one is labelled, never the old"                "$(renames)" "workspace rename w7 Aldric "
eq  "15 asked once, of its own pane"                        "$(grep -c '^pane get w61:p1 ' "$LOG"):$(grep -c '^pane get' "$LOG")" "1:1"
printf 'w7:t5 w7:t2' > "$TF"
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' \
        STUB_TABS_FILE="$TF" h ensure_group Aldric); rc=$?
eq  "15 reeve-name's relabel: the new workspace, tab first" "$rc:$out:$(renames):$(cat "$TF")" "0:w7$S:workspace rename w7 Aldric :w7:t2 w7:t5"
eq  "15 one pane get for both the workspace and the tab"    "$(grep -c '^pane get' "$LOG")" 1
nas "15 no tab of the old workspace listed"                 "$(calls)" "tab list --workspace w61"
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61' \
        h ensure_group Aldric 2>/dev/null); rc=$?
eq  "15 the new workspace gone: the old is still not taken" "$rc:$out:$(renames)" "1::"
out=$(STUB_LABEL=Bran HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' \
        h ensure_group Bran "" "w7$S" 2>"$SCRATCH/err"); rc=$?
eq  "15 the new one held by another reeve: a workspace of its own" "$rc:$out" "0:wNEW$S"
nas "15 and the old one untouched"                          "$(calls)" "workspace rename w61"
has "15 saying whose it is"                                 "$(cat "$SCRATCH/err")" "workspace w7 belongs to another live reeve"
# Unread: the variable stands, as it always did.
printf 'w61:p1 w61:t2\n' > "$PT"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' h ensure_group Aldric)
eq  "15 a hall whose pane get names no workspace: the variable" "$out:$(renames)" "w61$S:workspace rename w61 Aldric "
: > "$PT"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' h ensure_group Aldric 2>"$SCRATCH/err")
eq  "15 a pane that cannot be read: the variable, no note"  "$out:$(renames):$(grep -c . "$SCRATCH/err")" "w61$S:workspace rename w61 Aldric :0"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 STUB_WS='w61 w7' h ensure_group Aldric)
eq  "15 no HALL_PANE_ID: the variable, nothing asked"       "$out:$(grep -c '^pane get' "$LOG")" "w61$S:0"
printf 'w61:p1 w7:t2 w7\n' > "$PT"
out=$(REEVE_GROUP_NO_CREATE=1 HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' h ensure_group Aldric 2>/dev/null); rc=$?
eq  "15 no HALL_WORKSPACE_ID: no own workspace, as before"  "$rc:$out:$(renames):$(grep -c '^pane get' "$LOG")" "1:::0"
out=$(REEVE_HAND=x HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' h ensure_group Bran)
eq  "15 never from a hand"                                  "$out:$(grep -c '^pane get' "$LOG"):$(renames)" "wNEW$S:0:"
out=$(REEVE_HALL_SOCKET=$STUB_SOCK HALL_SOCKET_PATH=/elsewhere.sock HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 STUB_WS='w61 w7' \
        h ensure_group Aldric 2>/dev/null)
eq  "15 never a pane off the server it talks to"            "$out:$(grep -c '^pane get' "$LOG"):$(renames)" "wNEW$S:0:"
# reeve-name, end to end: the moved reeve keeps the workspace it sits in now.
: > "$LOG"
env HALL_ENV=1 HALL_SOCKET_PATH="$STUB_SOCK" HALL_PANE_ID=w61:p1 HALL_TAB_ID=w61:t2 HALL_WORKSPACE_ID=w61 \
  HALL_SESSION=dev REEVE_BACKEND=hall REEVE_SESSION=r15 STUB_WS='w61 w7' "$ROOT/bin/reeve-name" >/dev/null 2>"$SCRATCH/err"
eq  "15 reeve-name keeps the group its pane sits in now"    "$(cat "$SESS/r15/group.hall" 2>/dev/null)" "w7$S"
has "15 and labels that workspace"                          "$(calls)" "workspace rename w7 "
nas "15 never the old one"                                  "$(calls)" "workspace rename w61"
has "15 and its own live tab"                               "$(calls)" "tab rename w7:t2 "
# own_workspace, the seat strict seating records: the same live read.
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_WORKSPACE_ID=w61 HALL_PANE_ID=w61:p1 h own_workspace); rc=$?
eq  "15 own_workspace: the one its pane sits in now"        "$rc:$out:$(grep -c '^pane get w61:p1 ' "$LOG")" "0:w7:1"
has "15 own_workspace: asked on its own socket"             "$(calls)" "pane get w61:p1 |sock=$STUB_SOCK|"
printf 'w61:p1 w61:t2\n' > "$PT"
out=$(HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 h own_workspace); rc=$?
eq  "15 own_workspace: a hall that does not say, rc 1"      "$rc:$out" "1:"
printf 'w61:p1 w7:t2 w7\n' > "$PT"
out=$(REEVE_HAND=x HALL_SOCKET_PATH=$STUB_SOCK HALL_PANE_ID=w61:p1 h own_workspace); rc=$?
eq  "15 own_workspace: never from a hand"                   "$rc:$out:$(grep -c . "$LOG")" "1::0"
out=$(REEVE_HALL_SOCKET=$STUB_SOCK HALL_SOCKET_PATH=/elsewhere.sock HALL_PANE_ID=w61:p1 h own_workspace); rc=$?
eq  "15 own_workspace: never off its pane's server"         "$rc:$out:$(grep -c . "$LOG")" "1::0"
out=$(HALL_PANE_ID=w61:p1 h own_workspace); rc=$?
eq  "15 own_workspace: no socket, nothing asked"            "$rc:$out:$(grep -c . "$LOG")" "1::0"
unset STUB_PANE_TABS_FILE

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
