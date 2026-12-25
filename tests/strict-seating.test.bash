#!/usr/bin/env bash
# Strict seating: one live reeve per pane, and one per workspace.
#
# The liege: "make it strict, only 1 reeve instance in the same panel and ...
# in this tab group or whatever it's called, workspace? only 1 reeve should be
# allowed". A session that would become a reeve where another live reeve sits
# does not: no name, no adoption, no resume offered, and it is told which
# reeve holds the seat. A /clear or a restart in the reeve's own pane is that
# reeve carried on, never a rival.
#
# A harness is a `sleep` this test starts, named to the code by
# REEVE_HARNESS_PID: alive while it runs, gone once killed, as a claude is.
#   1. a second harness nested in a live reeve's pane: no name (bare, claim,
#      set), no adoption (by id, --force, --mine), no offer (hook, --check,
#      --resume); the reeve itself unaffected, set still renames it
#   2. /clear in the same pane, same harness: keeps the name, takes its errands
#   3. restart after a crash, and after an exit, in the same pane: keeps it
#   4. a second reeve in another pane of the same workspace: refused, by the
#      workspace its holder sits in or the group its hands open in, herdr or hall
#   5. a reeve in a different workspace: named as ever
#   6. a hand in a reeve's workspace: never refused, seats nothing
#   7. a record from before the harness was recorded: carried on, as today
#   8. a holder whose server socket is gone frees its workspace and its group
#   9. two reeves an older version seated together: the later one is the rival,
#      through the earlier one's /clear and restart; a crash restart is a
#      /clear, so one seated while the first was down is the rival when it
#      comes back, by a new session, by claude --resume or by a claim of its
#      name, in its pane or a new pane of its workspace, as is one seated
#      after it; the seat goes with the name, so another reeve landing in a
#      gone reeve's pane, or claiming another name there, carries none of its
#      seat
#  10. a harness stamp reads alike whatever the reader's zone and locale
#  11. a harness another runs directly, no shell between, is its own
#  12. a session refused a seat briefs and dispatches nothing
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
N="$ROOT/bin/reeve-name"
ADOPT="$ROOT/bin/reeve-adopt"
START="$ROOT/bin/reeve-session-start"
LIB="$ROOT/bin/reeve-lib.sh"

PASS=0; FAIL=0
eq() { # eq <name> <want> <got>
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      want: %s\n      got:  %s\n' "$1" "$2" "$3"; fi
}
has() { # has <name> <haystack> <needle>
  if printf '%s' "$2" | grep -qF -- "$3"; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      missing: %s\n      in:      %s\n' "$1" "$3" "$2"; fi
}
hasnt() { # hasnt <name> <haystack> <needle>
  if printf '%s' "$2" | grep -qF -- "$3"; then
    FAIL=$((FAIL+1)); printf 'FAIL  %s\n      should not mention: %s\n      in:      %s\n' "$1" "$3" "$2"
  else PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; fi
}

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/reeve-strict-seating-test.XXXXXX") && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
HARNESSES=''
# Only the harnesses this test started, by the pids it was given.
cleanup() { for p in $HARNESSES; do { kill "$p"; wait "$p"; } 2>/dev/null; done; rm -rf "$SCRATCH"; }
trap cleanup EXIT

unset CLAUDE_CODE_SESSION_ID REEVE_SESSION REEVE_NAME REEVE_HAND REEVE_HARNESS_PID \
  HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_BIN_PATH HERDR_SESSION \
  REEVE_BACKEND HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
  HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION \
  REEVE_HERDR_SOCKET REEVE_HERDR_SESSION

# herdr and hall that refuse everything: no server is ever asked anything.
mkdir -p "$SCRATCH/fakebin"
printf '#!/bin/sh\nexit 1\n' > "$SCRATCH/fakebin/herdr"; chmod +x "$SCRATCH/fakebin/herdr"
printf '#!/bin/sh\nexit 1\n' > "$SCRATCH/fakebin/hall"; chmod +x "$SCRATCH/fakebin/hall"
PATH="$SCRATCH/fakebin:$PATH"; export PATH

# The server's socket file is there, so its panes are never read as on a
# server that is gone; GONE is a socket no file is at.
SOCK="$SCRATCH/herdr.sock"; : > "$SOCK"
GONE="$SCRATCH/gone.sock"
mkdir -p "$SCRATCH/work"

fresh() {
  export REEVE_HOME="$SCRATCH/home-$1"
  mkdir -p "$REEVE_HOME/state/sessions" "$REEVE_HOME/config"
  printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
}
SESS() { printf '%s/state/sessions/%s\n' "$REEVE_HOME" "$1"; }
harness() { sleep 600 </dev/null >/dev/null 2>&1 & HARNESSES="$HARNESSES $!"; H=$!; } # sets H
# as <sid> <harness pid> <pane id> <workspace id or -> <cmd...>   in a herdr pane
as() {
  local sid=$1 hp=$2 pn=$3 ws=$4; shift 4
  if [ "$ws" = - ]; then
    env REEVE_SESSION="$sid" REEVE_HARNESS_PID="$hp" HERDR_PANE_ID="$pn" HERDR_SOCKET_PATH="$SOCK" "$@"
  else
    env REEVE_SESSION="$sid" REEVE_HARNESS_PID="$hp" HERDR_PANE_ID="$pn" HERDR_SOCKET_PATH="$SOCK" \
      HERDR_WORKSPACE_ID="$ws" "$@"
  fi
}
hook_in() { # hook_in <sid> <source>
  python3 -c 'import json, sys; print(json.dumps({"session_id": sys.argv[1], "source": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "SessionStart", "transcript_path": "/x.jsonl"}))' \
    "$1" "$2" "$SCRATCH/work"
}
sys_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null; }
ctx_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null; }
meta() { # meta <id> <reeve> <owner session>
  printf 'reeve=%s\nsession=%s\noffice=scout\ndispatched=2026-12-01T00:00:00\n' "$2" "$3" \
    > "$REEVE_HOME/state/$1.meta"
}
owner() { sed -n 's/^session=//p' "$REEVE_HOME/state/$1.meta" | tail -n 1; }
stamp() { # stamp <file> <epoch>   set its mtime
  touch -t "$(date -r "$2" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$2" +%Y%m%d%H%M.%S)" "$1"
}
trail() { # trail <pane key> <sid> <name> <reason>   what reeve-session-end leaves
  local f
  f=$(bash -c '. "$1"; trail_file "pane $2"' _ "$LIB" "$1")
  mkdir -p "$(dirname "$f")"
  printf 'key=pane %s\nsession=%s\nname=%s\nreason=%s\nended=%s\n' "$1" "$2" "$3" "$4" "$(date +%s)" > "$f"
}

printf '\n--- 1. a second harness nested in a live reeve pane ---\n'
fresh nested
harness; HA=$H
harness; HB=$H
eq "1 the reeve takes its name" "Aldric" "$(as a "$HA" w1:p1 w1 "$N" 2>/dev/null)"
eq "1 its record keeps its harness" "$HA" "$(cut -d' ' -f1 "$(SESS a)/harness-pid" 2>/dev/null)"
eq "1 and the workspace its pane sits in" "w1@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
out=$(as b "$HB" w1:p1 w1 "$N" 2>&1); rc=$?
eq "1 a claude nested in its pane gets no name" "1" "$rc"
has "1 and is told which reeve holds the pane, by name and session" "$out" "reeve Aldric (session a) already sits in this pane"
has "1 and to start the new reeve in another workspace" "$out" "start the new reeve in another workspace"
eq "1 nothing was stored for it" "" "$(cat "$(SESS b)/name" 2>/dev/null)"
out=$(as b "$HB" w1:p1 w1 "$N" claim Bran 2>&1); rc=$?
eq "1 claim refuses it too" "1" "$rc"
has "1 with the same reason" "$out" "already sits in this pane"
out=$(as b "$HB" w1:p1 w1 "$N" claim Aldric 2>&1); rc=$?
eq "1 and never hands it the reeve's own name" "1" "$rc"
out=$(as b "$HB" w1:p1 w1 "$N" set Bran 2>&1); rc=$?
eq "1 set seats no second reeve" "1" "$rc"
eq "1 still no name stored" "" "$(cat "$(SESS b)/name" 2>/dev/null)"
eq "1 REEVE_NAME names none either" "" "$(REEVE_NAME=Hugh as b "$HB" w1:p1 w1 bash -c '. "$1"; reeve_name' _ "$LIB" 2>/dev/null)"

meta e1 Aldric a
out=$(as b "$HB" w1:p1 w1 "$ADOPT" e1 2>&1); rc=$?
eq "1 it adopts nothing by id" "1" "$rc"
has "1 saying why" "$out" "reeve Aldric (session a)"
eq "1 the errand is still the reeve's" "a" "$(owner e1)"
out=$(as b "$HB" w1:p1 w1 "$ADOPT" e1 --force 2>&1); rc=$?
eq "1 nor with --force" "1" "$rc"
eq "1 the errand is still the reeve's after --force" "a" "$(owner e1)"
out=$(as b "$HB" w1:p1 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "1 nor --mine" "1" "$rc"
has "1 --mine says the seat is held" "$out" "already sits in this pane"

out=$(hook_in b startup | as b "$HB" w1:p1 w1 "$START")
has "1 its start is told, on screen, it is not a reeve here" "$(sys_of "$out")" "Not a reeve here: reeve Aldric"
has "1 and in its context, by session" "$(ctx_of "$out")" "reeve Aldric (session a)"
has "1 and told brief and dispatch are not for it" "$(ctx_of "$out")" "reeve-brief, reeve-dispatch"
hasnt "1 it is offered no resume" "$out" "was here"
eq "1 and recorded no offer" "no" "$([ -f "$(SESS b)/offer" ] && echo yes || echo no)"
as b "$HB" w1:p1 w1 "$START" --check "$SCRATCH/work" >/dev/null 2>&1; rc=$?
eq "1 a bare resume is never routed to it" "1" "$rc"
out=$(as b "$HB" w1:p1 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "1 --resume refuses" "1" "$rc"
has "1 by the seat" "$out" "already sits in this pane"
eq "1 and the reeve is not carried on by it" "" "$(cat "$(SESS a)/successor" 2>/dev/null)"

eq "1 the reeve itself is unaffected" "Aldric" "$(as a "$HA" w1:p1 w1 "$N" 2>/dev/null)"
as a "$HA" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "1 and adopts as ever" "0" "$rc"
eq "1 set still renames the reeve that holds the seat" "Odo" "$(as a "$HA" w1:p1 w1 "$N" set Odo 2>/dev/null)"

printf '\n--- 2. /clear in the same pane ---\n'
fresh clear
harness; HA=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
meta e2 Aldric a
eq "2 a new session under the same harness keeps the name" "Aldric" "$(as c "$HA" w1:p1 w1 "$N" 2>/dev/null)"
as c "$HA" w1:p1 w1 "$ADOPT" e2 >/dev/null 2>&1; rc=$?
eq "2 and takes the errands of the session it replaced" "0" "$rc"
eq "2 which are now its own" "c" "$(owner e2)"
out=$(as c "$HA" w1:p1 w1 bash -c '. "$1"; seat_rival' _ "$LIB"); rc=$?
eq "2 no seat is held against it" "1" "$rc"

printf '\n--- 3. restart in the same pane ---\n'
fresh crash
harness; HA=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
meta e3 Aldric a
kill "$HA" 2>/dev/null; wait "$HA" 2>/dev/null
harness; HD=$H
eq "3 after a crash, the harness gone, the restart keeps the name" "Aldric" "$(as d "$HD" w1:p1 w1 "$N" 2>/dev/null)"
as d "$HD" w1:p1 w1 "$ADOPT" e3 >/dev/null 2>&1; rc=$?
eq "3 and takes its errands" "0" "$rc"
# The same crash, through the session start: the heartbeat still reads alive,
# the harness gone says it is the restart, so nothing waits on the heartbeat.
fresh crash-start
harness; HA=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
kill "$HA" 2>/dev/null; wait "$HA" 2>/dev/null
harness; HD=$H
out=$(hook_in d startup | as d "$HD" w1:p1 w1 "$START")
has "3 its restart is offered it" "$(sys_of "$out")" "Aldric was here"
hasnt "3 with no wait on the old heartbeat" "$out" "still reads alive"
out=$(as d "$HD" w1:p1 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "3 and --resume takes it at once" "0" "$rc"
eq "3 the name with it" "Aldric" "$(cat "$(SESS d)/name" 2>/dev/null)"

fresh exit
harness; HA=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
trail "w1:p1@$SOCK" a Aldric exit
kill "$HA" 2>/dev/null; wait "$HA" 2>/dev/null
harness; HE=$H
out=$(hook_in e startup | as e "$HE" w1:p1 w1 "$START")
has "3 after an exit, the next session in the pane is offered it" "$(sys_of "$out")" "Aldric was here"
hasnt "3 and not refused a seat" "$out" "Not a reeve here"
eq "3 and claims the name" "Aldric" "$(as e "$HE" w1:p1 w1 "$N" claim Aldric 2>/dev/null)"

printf '\n--- 4. a second reeve in another pane of the same workspace ---\n'
fresh workspace
harness; HA=$H
harness; HF=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
out=$(as f "$HF" w1:p2 w1 "$N" 2>&1); rc=$?
eq "4 a reeve-to-be in another pane of a held workspace gets no name" "1" "$rc"
has "4 and is told which reeve holds the workspace" "$out" "reeve Aldric (session a) already holds this workspace"
has "4 and to go to another" "$out" "start the new reeve in another workspace"
out=$(as f "$HF" w1:p2 w1 "$N" claim Bran 2>&1); rc=$?
eq "4 claim is refused" "1" "$rc"
out=$(as f "$HF" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "4 adoption is refused" "1" "$rc"
has "4 by the workspace" "$out" "already holds this workspace"
# A holder's hands' group holds the workspace too.
fresh group
harness; HG=$H
harness; HF=$H
mkdir -p "$(SESS g)"
printf 'Bran\n' > "$(SESS g)/name"; date +%s > "$(SESS g)/seen"
printf 'w9:p1@%s\n' "$SOCK" > "$(SESS g)/pane"
printf 'w1@%s\n' "$SOCK" > "$(SESS g)/group.herdr"
bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HG" > "$(SESS g)/harness-pid"
out=$(as f "$HF" w1:p2 w1 "$N" 2>&1); rc=$?
eq "4 the workspace a reeve's hands open in is held too" "1" "$rc"
has "4 naming that reeve" "$out" "reeve Bran (session g)"

# Inside hall, by hall's own pane and workspace.
fresh hall
harness; HA=$H
harness; HF=$H
hall_as() { # hall_as <sid> <harness pid> <pane id> <workspace id> <cmd...>
  local sid=$1 hp=$2 pn=$3 ws=$4; shift 4
  env REEVE_SESSION="$sid" REEVE_HARNESS_PID="$hp" HALL_ENV=1 HALL_PANE_ID="$pn" HALL_SOCKET_PATH="$SOCK" \
    HALL_WORKSPACE_ID="$ws" HERDR_PANE_ID="$pn" HERDR_SOCKET_PATH="$SOCK" "$@"
}
eq "4 a reeve in a hall pane takes its name" "Aldric" "$(hall_as a "$HA" w4:p1 w4 "$N" 2>/dev/null)"
out=$(hall_as f "$HF" w4:p2 w4 "$N" 2>&1); rc=$?
eq "4 a second in the same hall workspace gets none" "1" "$rc"
has "4 told which reeve holds it" "$out" "reeve Aldric (session a) already holds this workspace"
eq "4 one in another hall workspace is named" "Bran" "$(hall_as f "$HF" w5:p1 w5 "$N" 2>/dev/null)"

printf '\n--- 5. a reeve in a different workspace ---\n'
fresh elsewhere
harness; HA=$H
harness; HF=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
eq "5 a reeve in another workspace is named as ever" "Bran" "$(as f "$HF" w2:p1 w2 "$N" 2>/dev/null)"
eq "5 and a reeve in a plain terminal too" "Cedric" \
   "$(REEVE_SESSION=t REEVE_HARNESS_PID="$HF" "$N" 2>/dev/null)"

printf '\n--- 6. a hand in its reeve workspace ---\n'
fresh hand
harness; HA=$H
harness; HH=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
REEVE_HAND=fix-x as h "$HH" w1:p3 w1 "$ROOT/bin/reeve-status" --no-wake >/dev/null 2>&1
out=$(REEVE_HAND=fix-x as h "$HH" w1:p3 w1 bash -c '. "$1"; seat_rival' _ "$LIB"); rc=$?
eq "6 a hand is never refused a seat" "1" "$rc"
eq "6 and its record seats nothing: no pane" "no" "$([ -f "$(SESS h)/pane" ] && echo yes || echo no)"
eq "6 no workspace" "no" "$([ -f "$(SESS h)/workspace" ] && echo yes || echo no)"
eq "6 the reeve keeps its name beside its hands" "Aldric" "$(as a "$HA" w1:p1 w1 "$N" 2>/dev/null)"
as a "$HA" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "6 and is not refused anything" "0" "$rc"

printf '\n--- 7. a record from before the harness was recorded ---\n'
fresh upgrade
harness; HB=$H
mkdir -p "$(SESS old)"
printf 'Aldric\n' > "$(SESS old)/name"; date +%s > "$(SESS old)/seen"
printf 'w1:p1@%s\n' "$SOCK" > "$(SESS old)/pane"
meta e7 Aldric old
eq "7 a session in its pane carries it on, as before" "Aldric" "$(as n "$HB" w1:p1 w1 "$N" 2>/dev/null)"
as n "$HB" w1:p1 w1 "$ADOPT" e7 >/dev/null 2>&1; rc=$?
eq "7 and takes its errands" "0" "$rc"

printf '\n--- 8. a holder whose server socket is gone ---\n'
fresh gone
harness; HK=$H
harness; HM=$H
mkdir -p "$(SESS k)"
printf 'Aldric\n' > "$(SESS k)/name"; date +%s > "$(SESS k)/seen"
printf 'w3:p1@%s\n' "$GONE" > "$(SESS k)/pane"
printf 'w3@%s\n' "$GONE" > "$(SESS k)/group.herdr"
eq "8 its group is held against no one" "" \
   "$(REEVE_SESSION=me bash -c '. "$1"; group_held_elsewhere me herdr' _ "$LIB")"
REEVE_SESSION=me bash -c '. "$1"; holder_live k' _ "$LIB"; rc=$?
eq "8 it is not live, whatever its heartbeat" "1" "$rc"
# A workspace id kept bare, before the socket was, matches on any server.
printf 'w3\n' > "$(SESS k)/workspace"
bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HK" > "$(SESS k)/harness-pid"
eq "8 a reeve-to-be in that workspace is not refused by it" "Bran" \
   "$(as m "$HM" w3:p2 w3 "$N" 2>/dev/null)"

printf '\n--- 9. two reeves an older version seated together ---\n'
fresh older
harness; HX=$H
harness; HY=$H
for s in x:Aldric:w1:p1:$HX y:Bran:w1:p2:$HY; do
  IFS=: read -r sid nm w p hp <<EOF
$s
EOF
  mkdir -p "$(SESS "$sid")"
  printf '%s\n' "$nm" > "$(SESS "$sid")/name"; date +%s > "$(SESS "$sid")/seen"
  printf '%s:%s@%s\n' "$w" "$p" "$SOCK" > "$(SESS "$sid")/pane"
  printf '%s@%s\n' "$w" "$SOCK" > "$(SESS "$sid")/workspace"
  bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$hp" > "$(SESS "$sid")/harness-pid"
done
stamp "$(SESS x)/pane" $(( $(date +%s) - 3600 ))
stamp "$(SESS y)/pane" $(( $(date +%s) - 1800 ))
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the one seated first is not refused" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated later is" "1" "$rc"
has "9 by the first" "$out" "reeve Aldric (session x)"

# The first one's /clear: a new session under its same harness, in its pane.
meta e9 Aldric x
out=$(hook_in x2 clear | as x2 "$HX" w1:p1 w1 "$START")
hasnt "9 its /clear is not refused a seat by the later one" "$out" "Not a reeve here"
out=$(as x2 "$HX" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 its /clear keeps the name" "0 Aldric" "$rc $out"
as x2 "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and, named, still adopts" "0" "$rc"
eq "9 the errand is the /clear's" "x2" "$(owner e9)"
eq "9 its record carries the first seat time" "$(bash -c '. "$1"; seat_since x' _ "$LIB")" \
   "$(cut -d' ' -f1 "$(SESS x2)/seated" 2>/dev/null)"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later one is still the rival" "1" "$rc"
has "9 held out by Aldric" "$out" "reeve Aldric (session x"
# And a /clear of that /clear: the seat time is carried on again.
eq "9 a second /clear keeps the name" "Aldric" "$(as x3 "$HX" w1:p1 w1 "$N" 2>/dev/null)"
as x3 "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"
# Then a crash: the harness gone, a restart in the same pane.
kill "$HX" 2>/dev/null; wait "$HX" 2>/dev/null
harness; HX2=$H
out=$(as x4 "$HX2" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 its restart after a crash keeps the name" "0 Aldric" "$rc $out"
as x4 "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"
eq "9 the errand is the restart's" "x4" "$(owner e9)"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later one is the rival still" "1" "$rc"

# The restart's own hook path: offered, not refused.
fresh older-restart
harness; HX=$H
harness; HY=$H
for s in x:Aldric:w1:p1:$HX y:Bran:w1:p2:$HY; do
  IFS=: read -r sid nm w p hp <<EOF
$s
EOF
  mkdir -p "$(SESS "$sid")"
  printf '%s\n' "$nm" > "$(SESS "$sid")/name"; date +%s > "$(SESS "$sid")/seen"
  printf '%s:%s@%s\n' "$w" "$p" "$SOCK" > "$(SESS "$sid")/pane"
  printf '%s@%s\n' "$w" "$SOCK" > "$(SESS "$sid")/workspace"
  bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$hp" > "$(SESS "$sid")/harness-pid"
done
stamp "$(SESS x)/pane" $(( $(date +%s) - 3600 ))
stamp "$(SESS y)/pane" $(( $(date +%s) - 1800 ))
kill "$HX" 2>/dev/null; wait "$HX" 2>/dev/null
harness; HX2=$H
out=$(hook_in x2 startup | as x2 "$HX2" w1:p1 w1 "$START")
has "9 a restart of the first is offered its name" "$(sys_of "$out")" "Aldric was here"
hasnt "9 and not refused by the later one" "$out" "Not a reeve here"
out=$(as x2 "$HX2" w1:p1 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "9 and --resume takes it" "0" "$rc"

# A crash restart is a /clear: a reeve seated in the workspace while the
# first was down took it legitimately, but is the rival once the first comes
# back, by a new session in its pane or by `claude --resume` of its own.
crashed_x() { # crashed_x   Aldric seated in w1:p1 an hour ago, its harness gone
  harness; HX=$H
  mkdir -p "$(SESS x)"
  printf 'Aldric\n' > "$(SESS x)/name"; printf '%s\n' $(( $(date +%s) - 3000 )) > "$(SESS x)/seen"
  printf 'w1:p1@%s\n' "$SOCK" > "$(SESS x)/pane"; printf 'w1@%s\n' "$SOCK" > "$(SESS x)/workspace"
  bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HX" > "$(SESS x)/harness-pid"
  stamp "$(SESS x)/pane" $(( $(date +%s) - 3600 ))
  kill "$HX" 2>/dev/null; wait "$HX" 2>/dev/null
}
BRIEF="$ROOT/bin/reeve-brief"
REPO="$SCRATCH/repo9"
git init -q "$REPO" && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

fresh down-restart
crashed_x
harness; HY=$H
out=$(as y "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 while the first is down, a reeve in its workspace is named" "0 Bran" "$rc $out"
harness; HX2=$H
out=$(as x2 "$HX2" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 the first's crash restart, a new session in its pane, keeps the name" "0 Aldric" "$rc $out"
eq "9 carrying its first seat time" "$(bash -c '. "$1"; seat_since x' _ "$LIB")" \
   "$(cat "$(SESS x2)/seated" 2>/dev/null)"
as x2 "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 it adopts" "0" "$rc"
as x2 "$HX2" w1:p1 w1 "$BRIEF" t9a "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated while it was down is now the rival" "1" "$rc"
has "9 held out by the restart" "$out" "reeve Aldric (session x2) already holds this workspace"
out=$(as y "$HY" w1:p2 w1 "$BRIEF" t9b "$REPO" --office scout 2>&1); rc=$?
eq "9 and briefs nothing" "1" "$rc"

fresh down-resume
crashed_x
harness; HY=$H
out=$(as y "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 while the first is down, a reeve in its workspace is named (resume)" "0 Bran" "$rc $out"
harness; HX2=$H
out=$(hook_in x resume | as x "$HX2" w1:p1 w1 "$START")
hasnt "9 claude --resume of the first is not refused a seat" "$out" "Not a reeve here"
as x "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 it adopts" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated while it was down is the rival, as after a restart" "1" "$rc"
has "9 held out by the resumed session" "$out" "reeve Aldric (session x) already holds this workspace"

# One seated after the restart, here a named session resumed in another pane
# of the workspace, is the rival too, through the restart's own /clear.
fresh after-restart
crashed_x
harness; HX2=$H
out=$(as x2 "$HX2" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 a restart keeps the name" "0 Aldric" "$rc $out"
sleep 1
harness; HY=$H
mkdir -p "$(SESS y)"
printf 'Bran\n' > "$(SESS y)/name"; date +%s > "$(SESS y)/seen"
as y "$HY" w1:p2 w1 bash -c '. "$1"; pane_store y' _ "$LIB"
as x2 "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 one seated after the restart does not lock the restart out" "0" "$rc"
as x2 "$HX2" w1:p1 w1 "$BRIEF" t9 "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 which still briefs" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated after the restart is the rival" "1" "$rc"
has "9 held out by the restart" "$out" "reeve Aldric (session x2) already holds this workspace"
eq "9 the restart's /clear keeps the name" "Aldric" "$(as x3 "$HX2" w1:p1 w1 "$N" 2>/dev/null)"
eq "9 and the same seat time" "$(cat "$(SESS x2)/seated")" "$(cat "$(SESS x3)/seated" 2>/dev/null)"
as x3 "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and is not locked out either" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later one is still the rival" "1" "$rc"
has "9 held out by Aldric's line" "$out" "reeve Aldric (session x"

# The seat goes with the name: another reeve landing in a gone reeve's pane
# carries none of its seat. Zeno sat in w1:p3 two days ago, its harness gone;
# Aldric holds w1 from w1:p1, seated an hour ago, alive; Bran is a reeve of
# w2, crashed.
fresh foreign
now=$(date +%s)
mkrec() { # mkrec <sid> <name> <pane> <ws> <pane mtime> <harness pid>
  mkdir -p "$(SESS "$1")"
  printf '%s\n' "$2" > "$(SESS "$1")/name"; date +%s > "$(SESS "$1")/seen"
  printf '%s@%s\n' "$3" "$SOCK" > "$(SESS "$1")/pane"; printf '%s@%s\n' "$4" "$SOCK" > "$(SESS "$1")/workspace"
  bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$6" > "$(SESS "$1")/harness-pid"
  stamp "$(SESS "$1")/pane" "$5"
}
harness; HZ=$H; mkrec z Zeno w1:p3 w1 $((now - 172800)) "$HZ"; kill "$HZ"; wait "$HZ" 2>/dev/null
harness; HX=$H; mkrec x Aldric w1:p1 w1 $((now - 3600)) "$HX"
harness; HB=$H; mkrec y Bran w2:p1 w2 $((now - 1800)) "$HB"; kill "$HB"; wait "$HB" 2>/dev/null
harness; HB2=$H
hook_in y resume | as y "$HB2" w1:p3 w1 "$START" >/dev/null 2>&1
eq "9 another reeve resumed into a gone reeve's pane carries no seat" "" "$(cat "$(SESS y)/seated" 2>/dev/null)"
out=$(as y "$HB2" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 and is the rival in the held workspace" "1" "$rc"
has "9 held out by the holder" "$out" "reeve Aldric (session x) already holds this workspace"
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the holder still adopts" "0" "$rc"
as x "$HX" w1:p1 w1 "$BRIEF" t9f "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"
kill "$HB2" 2>/dev/null; wait "$HB2" 2>/dev/null
rm -f "$(SESS y)/pane" "$(SESS y)/workspace" "$(SESS y)/seated"
harness; HC=$H
out=$(as c "$HC" w1:p3 w1 env REEVE_NAME=Cole "$N" 2>&1); rc=$?
has "9 a fresh session named another by REEVE_NAME in that pane is refused" "$out" \
   "reeve Aldric (session x) already holds this workspace"
eq "9 and takes no name" "" "$(cat "$(SESS c)/name" 2>/dev/null)"
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the holder adopts still" "0" "$rc"
# Nor by claiming another name there (a handoff resume): judged as the name it
# takes, never by the gone reeve's pane, and it keeps none of that seat.
harness; HC2=$H
out=$(as c2 "$HC2" w1:p3 w1 "$N" claim Cole 2>&1); rc=$?
eq "9 a fresh session claiming another name in that pane is refused" "1" "$rc"
has "9 by the holder" "$out" "reeve Aldric (session x) already holds this workspace"
eq "9 and takes no name by the claim" "" "$(cat "$(SESS c2)/name" 2>/dev/null)"
eq "9 and records no seat" "" "$(cat "$(SESS c2)/seated" 2>/dev/null)"
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the holder adopts after the claim" "0" "$rc"
as x "$HX" w1:p1 w1 "$BRIEF" t9g "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"

# A crashed reeve whose pane closed with it, back by claude --resume in a new
# pane of its workspace, keeps its seat time there; in another workspace its
# seat starts afresh.
fresh pane-move
crashed_x
harness; HY=$H
out=$(as y "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 while the first is down, a reeve in its workspace is named (pane move)" "0 Bran" "$rc $out"
first=$(bash -c '. "$1"; seat_since x' _ "$LIB")
sleep 1
harness; HX2=$H
out=$(hook_in x resume | as x "$HX2" w1:p4 w1 "$START")
hasnt "9 claude --resume in a new pane of its workspace is not refused" "$out" "Not a reeve here"
eq "9 it keeps its seat time there" "$first" "$(cat "$(SESS x)/seated" 2>/dev/null)"
as x "$HX2" w1:p4 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 it adopts" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated while it was down is the rival" "1" "$rc"
has "9 held out by the returning reeve" "$out" "reeve Aldric (session x) already holds this workspace"
kill "$HX2" 2>/dev/null; wait "$HX2" 2>/dev/null
harness; HX3=$H
hook_in x resume | as x "$HX3" w2:p1 w2 "$START" >/dev/null 2>&1
eq "9 resumed into another workspace, its seat starts afresh" "" "$(cat "$(SESS x)/seated" 2>/dev/null)"

# The seat is keyed by the name and the workspace, not the session: a fresh
# session in a new pane of the workspace taking the crashed reeve's name back
# (a handoff claim) keeps its seat too. Its pane closed with it: here its
# server's socket gone, so its name is free.
fresh claim-back
crashed_x
printf 'w1:p1@%s\n' "$GONE" > "$(SESS x)/pane"; stamp "$(SESS x)/pane" $(( $(date +%s) - 3600 ))
harness; HY=$H
out=$(as y "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 while the first is down, a reeve in its workspace is named (claim back)" "0 Bran" "$rc $out"
sleep 1
harness; HX2=$H
out=$(as x2 "$HX2" w1:p4 w1 "$N" claim Aldric 2>&1); rc=$?
eq "9 a fresh session in a new pane claims the crashed reeve's name" "0 Aldric" "$rc $out"
eq "9 with its seat time there" "$(bash -c '. "$1"; seat_since x' _ "$LIB")" \
   "$(cat "$(SESS x2)/seated" 2>/dev/null)"
as x2 "$HX2" w1:p4 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 it adopts" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the one seated while it was down is the rival" "1" "$rc"
has "9 held out by the claim" "$out" "reeve Aldric (session x2) already holds this workspace"

printf '\n--- 10. the harness stamp reads alike in any zone and locale ---\n'
fresh stamp
harness; HS=$H
mkdir -p "$(SESS s)"
bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HS" > "$(SESS s)/harness-pid"
eq "10 written here, read here: alive" "alive" "$(bash -c '. "$1"; harness_state s' _ "$LIB")"
eq "10 read in UTC: alive" "alive" "$(TZ=UTC bash -c '. "$1"; harness_state s' _ "$LIB")"
eq "10 read in another zone: alive" "alive" "$(TZ=Asia/Tokyo bash -c '. "$1"; harness_state s' _ "$LIB")"
eq "10 read in another locale: alive" "alive" "$(LC_ALL=fr_FR.UTF-8 bash -c '. "$1"; harness_state s' _ "$LIB")"
# A stamp in the form written before: the writer's own zone and locale.
printf '%s %s\n' "$HS" "$(TZ=Asia/Tokyo ps -o lstart= -p "$HS" | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')" \
  > "$(SESS s)/harness-pid"
if [ "$(cat "$(SESS s)/harness-pid")" != "$(bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HS")" ]; then
  PASS=$((PASS+1)); printf 'ok    10 the older form differs from the new\n'
else FAIL=$((FAIL+1)); printf 'FAIL  10 the older form differs from the new\n'; fi
eq "10 an older stamp still reads alive to a reader in its zone" "alive" \
   "$(TZ=Asia/Tokyo bash -c '. "$1"; harness_state s' _ "$LIB")"
kill "$HS" 2>/dev/null; wait "$HS" 2>/dev/null
eq "10 and gone once its harness is" "gone" "$(TZ=Asia/Tokyo bash -c '. "$1"; harness_state s' _ "$LIB")"

printf '\n--- 11. a harness run directly by another is its own ---\n'
mkdir -p "$SCRATCH/hbin"
BASH_BIN=$(command -v bash)
ln -s "$BASH_BIN" "$SCRATCH/hbin/claude"; ln -s "$BASH_BIN" "$SCRATCH/hbin/codex"
# codex runs claude with no shell between; `; :` keeps it from exec'ing claude.
out=$(LIBP="$LIB" CL="$SCRATCH/hbin/claude" "$SCRATCH/hbin/codex" -c \
  '"$CL" -c ". \"\$LIBP\"; printf \"%s %s\\n\" \"\$(harness_pid)\" \$\$"; :')
eq "11 claude under codex reads as claude, not codex" "${out#* }" "${out%% *}"
# The same harness above itself is still its own helper: the outermost one.
out=$(LIBP="$LIB" CL="$SCRATCH/hbin/claude" "$SCRATCH/hbin/claude" -c \
  '"$CL" -c ". \"\$LIBP\"; printf \"%s %s\\n\" \"\$(harness_pid)\" \$PPID"; :')
eq "11 claude under claude reads as the outer one" "${out#* }" "${out%% *}"

printf '\n--- 12. a session refused a seat briefs and dispatches nothing ---\n'
fresh brief
BRIEF="$ROOT/bin/reeve-brief"
DISPATCH="$ROOT/bin/reeve-dispatch"
REPO="$SCRATCH/repo"
git init -q "$REPO" && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
harness; HA=$H
harness; HF=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
out=$(as f "$HF" w1:p2 w1 "$BRIEF" t12 "$REPO" --office scout 2>&1); rc=$?
eq "12 a session refused a seat writes no brief" "1" "$rc"
has "12 told which reeve holds the seat" "$out" "reeve Aldric (session a) already holds this workspace"
eq "12 nothing written for the errand" "no" "$([ -e "$REEVE_HOME/errands/t12" ] || [ -e "$REEVE_HOME/state/t12.meta" ] && echo yes || echo no)"
eq "12 not even its heartbeat" "no" "$([ -e "$(SESS f)/seen" ] && echo yes || echo no)"
as a "$HA" w1:p1 w1 "$BRIEF" t12 "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "12 the reeve that holds it briefs as ever" "0" "$rc"
out=$(as f "$HF" w1:p2 w1 "$DISPATCH" t12 --dry-run 2>&1); rc=$?
eq "12 the refused session dispatches nothing, not even a dry run" "1" "$rc"
has "12 saying why" "$out" "reeve Aldric (session a) already holds this workspace"
out=$(as f "$HF" w1:p2 w1 "$DISPATCH" t12 2>&1); rc=$?
eq "12 nor for real" "1" "$rc"
eq "12 the errand has no hand" "" "$(sed -n 's/^target=//p' "$REEVE_HOME/state/t12.meta" 2>/dev/null)"
out=$(REEVE_SESSION=t REEVE_HARNESS_PID="$HF" "$BRIEF" t12b "$REPO" --office scout 2>&1); rc=$?
eq "12 a session with no seat, in a plain terminal, briefs as ever" "0" "$rc"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
