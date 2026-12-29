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
#   9. the harness that started first holds the seat: of two live reeves an
#      older version seated together, through either one's /clear and a
#      rename; a crash restart, a new harness, is the reeve carried on alone
#      in its workspace and refused where another live reeve sat down
#      meanwhile, as is a reeve resumed back into a workspace another now
#      holds, and told at its start to close to carry the reeve on
#      elsewhere; a newcomer in a gone reeve's pane is refused; a session
#      with no name never outranks a live holder, however early its harness
#      started, save a /clear of a named reeve's own harness (a pre-upgrade
#      reeve's /clear beside another is refused, an accepted limit, and one
#      returning after another sat down is refused too); a refusal names the
#      newest session of the holder's harness, and a resumed earlier session
#      of the holder, renamed or not, is told to close, a resumed session
#      never named is told who holds the workspace;
#      records from before the harness was recorded rank by when their pane was
#  10. a harness stamp reads alike whatever the reader's zone and locale
#  11. a harness another runs directly, no shell between, is its own
#  12. a session refused a seat briefs and dispatches nothing
#  13. a record sharing a live harness, with no heartbeat, is read quietly
#  14. a hall reeve whose pane moved holds the workspace it sits in now, read
#      live once per command, and lets go of the one it left, its group
#      record there included, once no hand tab of its is open there; a read
#      unanswered holds both workspaces it might sit in, and judges its own
#      command, a /clear or resume included, by the one its pane recorded;
#      that second seat refuses only a session taking a new seat, never a
#      reeve seated by good reads nor its /clear, holds nothing once its
#      harness is gone, and reeve-session-end takes it away
#  15. records with no heartbeat are read quietly by successor_of,
#      session_ended and pane_superseded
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
hook_in() { # hook_in <sid> <source> [<event> <reason>]
  python3 -c 'import json, sys; print(json.dumps({"session_id": sys.argv[1], "source": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": sys.argv[4], "reason": sys.argv[5], "transcript_path": "/x.jsonl"}))' \
    "$1" "$2" "$SCRATCH/work" "${3:-SessionStart}" "${4:-}"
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

printf '\n--- 9. the harness that started first holds the seat ---\n'
now=$(date +%s)
mkrec() { # mkrec <sid> <name> <pane> <ws> <pane mtime> [<harness pid>]
  mkdir -p "$(SESS "$1")"
  printf '%s\n' "$2" > "$(SESS "$1")/name"; date +%s > "$(SESS "$1")/seen"
  printf '%s@%s\n' "$3" "$SOCK" > "$(SESS "$1")/pane"; printf '%s@%s\n' "$4" "$SOCK" > "$(SESS "$1")/workspace"
  [ -z "${6:-}" ] || bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$6" > "$(SESS "$1")/harness-pid"
  stamp "$(SESS "$1")/pane" "$5"
}
BRIEF="$ROOT/bin/reeve-brief"
REPO="$SCRATCH/repo9"
git init -q "$REPO" && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

# Two live reeves an older version seated together: the earlier harness holds,
# whichever pane was recorded first, through its own /clear, the other's
# /clear, and a rename. A stray `seated` from that version is read by nothing.
fresh pair
harness; HX=$H
sleep 1
harness; HY=$H
mkrec x Aldric w1:p1 w1 $((now - 1800)) "$HX"
mkrec y Bran w1:p2 w1 $((now - 3600)) "$HY"
printf '1\n' > "$(SESS y)/seated"
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the earlier harness is not refused, though its pane was recorded later" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later harness is, whatever its stray seated says" "1" "$rc"
has "9 by the earlier one" "$out" "reeve Aldric (session x) already holds this workspace"
out=$(as xc "$HX" w1:p1 w1 bash -c '. "$1"; seat_rival' _ "$LIB"); rc=$?
eq "9 an unnamed /clear of the earlier harness ranks by it, not after the later one" "1" "$rc"
meta e9 Aldric x
trail "w1:p1@$SOCK" x Aldric clear
out=$(hook_in x2 clear | as x2 "$HX" w1:p1 w1 "$START")
hasnt "9 the earlier one's /clear is not refused a seat" "$out" "Not a reeve here"
out=$(as x2 "$HX" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 its /clear keeps the name" "0 Aldric" "$rc $out"
as x2 "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"
eq "9 the errand is the /clear's" "x2" "$(owner e9)"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later one is still the rival" "1" "$rc"
has "9 held out by Aldric" "$out" "reeve Aldric (session x"
trail "w1:p1@$SOCK" x2 Aldric clear
hook_in x3 clear | as x3 "$HX" w1:p1 w1 "$START" >/dev/null 2>&1
eq "9 a /clear of that /clear keeps the name" "Aldric" "$(as x3 "$HX" w1:p1 w1 "$N" 2>/dev/null)"
as x3 "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"
out=$(as y2 "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 the later one's own /clear is refused a name" "1" "$rc"
has "9 by Aldric" "$out" "reeve Aldric (session x"
eq "9 a rename keeps the seat" "Alder" "$(as x3 "$HX" w1:p1 w1 "$N" set Alder 2>/dev/null)"
as x3 "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the renamed reeve adopts" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 the later one is refused by the renamed reeve" "1" "$rc"
has "9 by its new name" "$out" "reeve Alder (session x3) already holds this workspace"
harness; HC=$H
out=$(as c "$HC" w1:p4 w1 "$N" claim Aldric 2>&1); rc=$?
eq "9 a fresh claim of the old name there is refused (S3)" "1" "$rc"
has "9 by the renamed reeve" "$out" "reeve Alder (session x3) already holds this workspace"
eq "9 and takes no name" "" "$(cat "$(SESS c)/name" 2>/dev/null)"

# A crashed reeve alone in its workspace: its restart, by a new session in its
# pane or by claude --resume in a new pane, is the reeve carried on.
crashed_x() { # crashed_x   Aldric seated in w1:p1 an hour ago, its harness gone
  harness; HX=$H
  mkrec x Aldric w1:p1 w1 $(( $(date +%s) - 3600 )) "$HX"
  printf '%s\n' $(( $(date +%s) - 3000 )) > "$(SESS x)/seen"
  kill "$HX" 2>/dev/null; wait "$HX" 2>/dev/null
}
fresh alone-restart
crashed_x
meta e9a Aldric x
harness; HX2=$H
out=$(hook_in x2 startup | as x2 "$HX2" w1:p1 w1 "$START")
has "9 alone in its workspace, a crash restart is offered its name" "$(sys_of "$out")" "Aldric was here"
out=$(as x2 "$HX2" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 and keeps it" "0 Aldric" "$rc $out"
as x2 "$HX2" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"
eq "9 the errand is the restart's" "x2" "$(owner e9a)"
as x2 "$HX2" w1:p1 w1 "$BRIEF" t9a "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"
fresh alone-resume
crashed_x
harness; HX2=$H
out=$(hook_in x resume | as x "$HX2" w1:p4 w1 "$START")
hasnt "9 alone, claude --resume in a new pane is not refused" "$out" "Not a reeve here"
as x "$HX2" w1:p4 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts" "0" "$rc"

# Another live reeve seated while it was down holds the workspace: the restart
# is a new harness, started after it, and is refused however it comes back.
fresh down
crashed_x
meta e9d Aldric x
harness; HY=$H
out=$(as y "$HY" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 while the first is down, a reeve in its workspace is named" "0 Bran" "$rc $out"
harness; HX2=$H
out=$(hook_in x2 startup | as x2 "$HX2" w1:p1 w1 "$START")
has "9 the first's restart in its pane is told it is not a reeve here" "$(sys_of "$out")" "Not a reeve here: reeve Bran"
hasnt "9 and is offered no resume" "$out" "Aldric was here"
out=$(as x2 "$HX2" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 it takes no name" "1" "$rc"
has "9 told which reeve holds the workspace" "$out" "reeve Bran (session y) already holds this workspace"
out=$(as x2 "$HX2" w1:p1 w1 "$N" claim Aldric 2>&1); rc=$?
eq "9 nor by claiming its own name back" "1" "$rc"
out=$(as x2 "$HX2" w1:p1 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 it adopts nothing" "1" "$rc"
eq "9 the errand stays where it was" "x" "$(owner e9d)"
out=$(as x2 "$HX2" w1:p1 w1 "$BRIEF" t9d "$REPO" --office scout 2>&1); rc=$?
eq "9 and briefs nothing" "1" "$rc"
has "9 saying who holds it" "$out" "reeve Bran (session y) already holds this workspace"
as y "$HY" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the reeve seated while it was down adopts" "0" "$rc"
as y "$HY" w1:p2 w1 "$BRIEF" t9e "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"
harness; HX3=$H
out=$(hook_in x resume | as x "$HX3" w1:p3 w1 "$START")
hasnt "9 claude --resume of the first in its workspace is offered nothing" "$out" "was here"
has "9 its start is told, on screen, who holds the workspace" "$(sys_of "$out")" "Not a reeve here: reeve Bran"
has "9 and to close it to carry Aldric on elsewhere" "$(sys_of "$out")" "Close this session to carry Aldric on in another workspace"
has "9 and in its context, by session" "$(ctx_of "$out")" "reeve Bran (session y) already holds this workspace"
has "9 the context says so too" "$(ctx_of "$out")" "close this session to carry Aldric on in another workspace"
out=$(as x "$HX3" w1:p3 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "9 its --resume refuses" "1" "$rc"
has "9 by the seat, not as nothing to resume" "$out" "reeve Bran (session y) already holds this workspace"
has "9 saying how to carry it on" "$out" "close this session to carry Aldric on in another workspace"
as x "$HX3" w1:p3 w1 "$START" --check "$SCRATCH/work" >/dev/null 2>&1; rc=$?
eq "9 and no resume is routed to it" "1" "$rc"
out=$(as x "$HX3" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 and adopts nothing, though it holds the name" "1" "$rc"
has "9 refused by the reeve seated while it was down" "$out" "reeve Bran (session y) already holds this workspace"
as y "$HY" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the holder is not shut out by it" "0" "$rc"

# A reeve that sat in w1, lives on in w2, and is resumed back into w1 while
# another live reeve sits there: a new harness, refused (S4). Back in its own
# w2 it is the reeve as ever.
fresh move-back
harness; H0=$H; mkrec x0 Aldric w1:p1 w1 $((now - 7200)) "$H0"; kill "$H0"; wait "$H0" 2>/dev/null
harness; HX=$H; mkrec x Aldric w2:p1 w2 $((now - 5000)) "$HX"
harness; HY=$H; mkrec y Bran w1:p2 w1 $((now - 3600)) "$HY"
kill "$HX"; wait "$HX" 2>/dev/null
harness; HX2=$H
out=$(hook_in x resume | as x "$HX2" w1:p3 w1 "$START")
hasnt "9 resumed back into a workspace another reeve now holds: offered nothing" "$out" "was here"
out=$(as x "$HX2" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 it adopts nothing there" "1" "$rc"
has "9 held out by the reeve there" "$out" "reeve Bran (session y) already holds this workspace"
as y "$HY" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 that reeve adopts as ever" "0" "$rc"
kill "$HX2"; wait "$HX2" 2>/dev/null
harness; HX3=$H
out=$(hook_in x resume | as x "$HX3" w2:p1 w2 "$START")
hasnt "9 resumed into its own workspace, it is not refused" "$out" "Not a reeve here"
as x "$HX3" w2:p1 w2 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 and adopts there" "0" "$rc"

# Another reeve landing in a gone reeve's pane, or a fresh session naming
# another there, is a newcomer: held out by the live reeve of the workspace.
fresh foreign
harness; HZ=$H; mkrec z Zeno w1:p3 w1 $((now - 172800)) "$HZ"; kill "$HZ"; wait "$HZ" 2>/dev/null
harness; HX=$H; mkrec x Aldric w1:p1 w1 $((now - 3600)) "$HX"
harness; HB=$H; mkrec y Bran w2:p1 w2 $((now - 1800)) "$HB"; kill "$HB"; wait "$HB" 2>/dev/null
harness; HB2=$H
out=$(hook_in y resume | as y "$HB2" w1:p3 w1 "$START")
hasnt "9 another reeve resumed into a gone reeve's pane is offered nothing" "$out" "was here"
out=$(as y "$HB2" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 and adopts nothing" "1" "$rc"
has "9 held out by the holder" "$out" "reeve Aldric (session x) already holds this workspace"
kill "$HB2" 2>/dev/null; wait "$HB2" 2>/dev/null
rm -f "$(SESS y)/pane" "$(SESS y)/workspace"
harness; HC=$H
out=$(as c "$HC" w1:p3 w1 env REEVE_NAME=Cole "$N" 2>&1); rc=$?
has "9 a fresh session named another by REEVE_NAME in that pane is refused" "$out" \
   "reeve Aldric (session x) already holds this workspace"
eq "9 and takes no name" "" "$(cat "$(SESS c)/name" 2>/dev/null)"
harness; HC2=$H
out=$(as c2 "$HC2" w1:p3 w1 "$N" claim Cole 2>&1); rc=$?
eq "9 a fresh session claiming another name in that pane is refused" "1" "$rc"
has "9 by the holder" "$out" "reeve Aldric (session x) already holds this workspace"
eq "9 and takes no name by the claim" "" "$(cat "$(SESS c2)/name" 2>/dev/null)"
as x "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 the holder adopts" "0" "$rc"
as x "$HX" w1:p1 w1 "$BRIEF" t9f "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"

# A plain claude already open in a workspace before a reeve sat down there is
# no reeve: asking for a name later, by any form, never puts it ahead of the
# reeve sitting, however early its harness started.
fresh older-plain
harness; HP=$H
as p "$HP" w1:p2 w1 bash -c '. "$1"; session_touch' _ "$LIB"
sleep 1
harness; HX=$H
out=$(as x "$HX" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 a reeve sits down in a workspace an older plain claude is open in" "0 Aldric" "$rc $out"
meta e9p Aldric x
out=$(as p "$HP" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 the older plain claude asking for a name gets none" "1" "$rc"
has "9 told which reeve holds the workspace" "$out" "reeve Aldric (session x) already holds this workspace"
out=$(as p "$HP" w1:p2 w1 "$N" claim Cole 2>&1); rc=$?
eq "9 nor by a claim" "1" "$rc"
has "9 by the reeve sitting" "$out" "reeve Aldric (session x) already holds this workspace"
eq "9 nor by REEVE_NAME" "" "$(REEVE_NAME=Hugh as p "$HP" w1:p2 w1 bash -c '. "$1"; reeve_name' _ "$LIB" 2>/dev/null)"
eq "9 it holds no name" "" "$(cat "$(SESS p)/name" 2>/dev/null)"
as x "$HX" w1:p1 w1 "$ADOPT" e9p >/dev/null 2>&1; rc=$?
eq "9 the reeve sitting adopts its own errand" "0" "$rc"
eq "9 which stays its own" "x" "$(owner e9p)"
as x "$HX" w1:p1 w1 "$BRIEF" t9p "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "9 and briefs" "0" "$rc"

# A refusal names the newest session the holder's harness ran, never the one
# its /clear replaced.
fresh clear-holder
harness; HA=$H
as a "$HA" w1:p1 w1 "$N" >/dev/null 2>&1
printf '%s\n' $(( $(date +%s) - 60 )) > "$(SESS a)/seen"
out=$(as z "$HA" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 a /clear under the same harness keeps the name" "0 Aldric" "$rc $out"
harness; HC=$H
out=$(as c "$HC" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 a newcomer in its workspace is refused" "1" "$rc"
has "9 naming the live session" "$out" "reeve Aldric (session z) already holds this workspace"
hasnt "9 never the one its /clear replaced" "$out" "(session a)"

# A pre-upgrade pair (PU): Aldric seated before its record held a harness,
# Bran later in another pane of its workspace, neither recorded one. Aldric's
# /clear, with no name yet and no named record on its harness, ranks after
# every holder, so Bran keeps the workspace: a limit the liege accepted, gone
# once each has run on a version that records its harness.
fresh pu-clear
harness; HA=$H
sleep 1
mkrec x Aldric w1:p1 w1 $(( $(date +%s) - 3600 ))
mkrec y Bran w1:p2 w1 "$(date +%s)"
eq "9 PU: the pre-upgrade predecessor recorded no harness" "unknown" \
   "$(bash -c '. "$1"; harness_state x' _ "$LIB")"
out=$(as z "$HA" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 PU: its /clear is refused, the accepted limit" "1" "$rc"
has "9 PU: naming the reeve seated after it" "$out" "reeve Bran (session y) already holds this workspace"
eq "9 PU: and takes no name" "" "$(cat "$(SESS z)/name" 2>/dev/null)"

# A pre-upgrade reeve that exited (PUE): a plain claude opened in its pane
# afterwards, its harness started before Bran sat down in that workspace,
# never ranks ahead of Bran by asking for a name, and Bran keeps adopting.
fresh pu-exit
as x '' w1:p1 w1 "$N" >/dev/null 2>&1
meta e9u Aldric x
hook_in x clear SessionEnd prompt_input_exit | as x '' w1:p1 w1 "$ROOT/bin/reeve-session-end"
eq "9 PUE: the pre-upgrade reeve recorded no harness" "unknown" \
   "$(bash -c '. "$1"; harness_state x' _ "$LIB")"
harness; HZ=$H
as z "$HZ" w1:p1 w1 bash -c '. "$1"; session_touch' _ "$LIB"
sleep 1.1
harness; HY=$H
eq "9 PUE: Bran sits down in that workspace" "Bran" "$(as y "$HY" w1:p2 w1 "$N" set Bran 2>/dev/null)"
out=$(as z "$HZ" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 PUE: the plain claude in the old pane is refused" "1" "$rc"
has "9 PUE: naming Bran" "$out" "reeve Bran (session y) already holds this workspace"
eq "9 PUE: and takes no name" "" "$(cat "$(SESS z)/name" 2>/dev/null)"
as z "$HZ" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 PUE: it adopts nothing" "1" "$rc"
as y "$HY" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 PUE: Bran still adopts" "0" "$rc"
out=$(as y "$HY" w1:p2 w1 "$BRIEF" e9ub "$REPO" --office scout 2>&1); rc=$?
eq "9 PUE: and still briefs" "0" "$rc"

# The same, the returning reeve taken up by its own resume (PUEH): the plain
# claude offered Aldric's trail says resume after Bran sat down. It is
# refused, told who holds the workspace, and Bran keeps adopting.
fresh pu-exit-resume
printf '3600\n' > "$REEVE_HOME/config/resume-window"
as x '' w1:p1 w1 "$N" >/dev/null 2>&1
meta e9h Aldric x
hook_in x clear SessionEnd prompt_input_exit | as x '' w1:p1 w1 "$ROOT/bin/reeve-session-end"
harness; HZ=$H
out=$(hook_in z startup | as z "$HZ" w1:p1 w1 "$START")
has "9 PUEH: the plain claude in its pane is offered the resume" "$(sys_of "$out")" "Aldric was here"
as z "$HZ" w1:p1 w1 bash -c '. "$1"; session_touch' _ "$LIB"
sleep 1.1
harness; HY=$H
eq "9 PUEH: Bran sits down in that workspace" "Bran" "$(as y "$HY" w1:p2 w1 "$N" set Bran 2>/dev/null)"
out=$(as z "$HZ" w1:p1 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "9 PUEH: the resume is refused" "1" "$rc"
has "9 PUEH: naming Bran" "$out" "reeve Bran (session y) already holds this workspace"
eq "9 PUEH: and takes no name" "" "$(cat "$(SESS z)/name" 2>/dev/null)"
eq "9 PUEH: the errand is not taken" "x" "$(owner e9h)"
as y "$HY" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 PUEH: Bran still adopts" "0" "$rc"

# A `claude --resume` of a reeve's pre-/clear session while its /clear still
# runs (OLD): the reeve already carries on as the /clear, so the resumed
# session is told it is an earlier session of that reeve and to close, never
# to carry the reeve on elsewhere. A newcomer is then told the /clear, not the
# resumed session seen afresh (OLD2): the newest named, then the newest seen.
fresh old-resume
harness; HX=$H
as x "$HX" w1:p1 w1 "$N" >/dev/null 2>&1
meta e9o Aldric x
sleep 1.1
out=$(as z "$HX" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 OLD: the /clear keeps the name" "0 Aldric" "$rc $out"
as z "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1
sleep 1.1
harness; HO=$H
out=$(hook_in x resume | as x "$HO" w1:p3 w1 "$START")
eq "9 OLD2: the resumed session is seen after the /clear" "yes" \
   "$([ "$(cat "$(SESS x)/seen")" -gt "$(cat "$(SESS z)/seen")" ] && echo yes || echo no)"
harness; HC=$H
out2=$(as c "$HC" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 OLD2: a newcomer in that workspace is refused" "1" "$rc"
has "9 OLD2: naming the /clear, the newest named" "$out2" "reeve Aldric (session z) already holds this workspace"
hasnt "9 OLD2: never the resumed session seen afresh" "$out2" "(session x)"
has "9 OLD: the resumed earlier session is told so, on screen" "$(sys_of "$out")" \
   "Not a reeve here: this is an earlier session of reeve Aldric, which runs as session z. Close this session."
hasnt "9 OLD: never to carry Aldric on elsewhere" "$out" "carry Aldric on in another workspace"
has "9 OLD: and in its context" "$(ctx_of "$out")" "reeve Aldric already carries on as session z"
out=$(as x "$HO" w1:p3 w1 "$START" --resume "$SCRATCH/work" 2>&1); rc=$?
eq "9 OLD: its --resume refuses" "1" "$rc"
has "9 OLD: saying it is an earlier session" "$out" "this is an earlier session of reeve Aldric, which runs as session z"
hasnt "9 OLD: with no advice to carry on elsewhere" "$out" "another workspace"
out=$(as x "$HO" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 OLD: it adopts nothing" "1" "$rc"
has "9 OLD: its adopt says it is an earlier session" "$out" \
   "this is an earlier session of reeve Aldric, which runs as session z"
hasnt "9 OLD: never to start a new reeve elsewhere" "$out" "another workspace"
out=$(as x "$HO" w1:p3 w1 "$ADOPT" e9o 2>&1); rc=$?
eq "9 OLD: nor by id" "1 yes" "$rc $(printf '%s' "$out" | grep -qF 'earlier session of reeve Aldric' && echo yes)"
out=$(as x "$HO" w1:p3 w1 "$N" claim Aldric 2>&1); rc=$?
eq "9 OLD: its claim refuses" "1" "$rc"
has "9 OLD: saying the same" "$out" "this is an earlier session of reeve Aldric, which runs as session z"
out=$(as x "$HO" w1:p3 w1 "$BRIEF" e9ob "$REPO" --office scout 2>&1); rc=$?
eq "9 OLD: its brief refuses" "1" "$rc"
has "9 OLD: saying the same" "$out" "this is an earlier session of reeve Aldric, which runs as session z"
hasnt "9 OLD: with no advice to start a new reeve" "$out" "another workspace"
as z "$HX" w1:p1 w1 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "9 OLD: the /clear still adopts" "0" "$rc"
eq "9 OLD: the errand stays the /clear's" "z" "$(owner e9o)"

# The same, the /clear renamed since (OLD3): the resumed earlier session still
# runs on record under the holder's harness, so it is told it is an earlier
# session of that reeve, by its new name, never to carry the old name on
# elsewhere.
fresh old-renamed
harness; HX=$H
as x "$HX" w1:p1 w1 "$N" >/dev/null 2>&1
sleep 1.1
as z "$HX" w1:p1 w1 "$N" >/dev/null 2>&1
eq "9 OLD3: the /clear is renamed" "Ector" "$(as z "$HX" w1:p1 w1 "$N" set Ector 2>/dev/null)"
sleep 1.1
harness; HO=$H
out=$(hook_in x resume | as x "$HO" w1:p3 w1 "$START")
eq "9 OLD3: the resumed session still records the holder's harness" "$HX" \
   "$(bash -c '. "$1"; harness_recorded x' _ "$LIB")"
has "9 OLD3: told it is an earlier session of the renamed reeve" "$(sys_of "$out")" \
   "Not a reeve here: this is an earlier session of reeve Ector, which runs as session z. Close this session."
hasnt "9 OLD3: never to carry the old name on elsewhere" "$out" "carry Aldric on in another workspace"
out=$(as x "$HO" w1:p3 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 OLD3: it adopts nothing" "1" "$rc"
has "9 OLD3: saying the same" "$out" "this is an earlier session of reeve Ector, which runs as session z"

# A plain claude, never named, whose /clear became a reeve on its harness, then
# resumed in another pane of that workspace (R3): it never was a reeve, so it
# is no earlier session of one. Told who holds the workspace, never to close.
fresh plain-resume
harness; HX=$H
as u "$HX" w1:p1 w1 bash -c '. "$1"; session_touch' _ "$LIB"
eq "9 R3: the plain claude recorded its harness" "$HX" "$(bash -c '. "$1"; harness_recorded u' _ "$LIB")"
sleep 1.1
out=$(as z "$HX" w1:p1 w1 "$N" 2>&1); rc=$?
eq "9 R3: its /clear takes a name" "0 Aldric" "$rc $out"
sleep 1.1
harness; HO=$H
out=$(hook_in u resume | as u "$HO" w1:p2 w1 "$START")
eq "9 R3: its start, a plain claude with nothing to resume, says nothing" "" "$out"
out=$(as u "$HO" w1:p2 w1 "$N" 2>&1); rc=$?
eq "9 R3: it gets no name" "1" "$rc"
has "9 R3: by the workspace" "$out" "reeve Aldric (session z) already holds this workspace"
has "9 R3: and to start the new reeve in another workspace" "$out" "start the new reeve in another workspace"
hasnt "9 R3: never that it is an earlier session" "$out" "earlier session"
hasnt "9 R3: never to close" "$out" "close this session"
out=$(as u "$HO" w1:p2 w1 "$ADOPT" --mine 2>&1); rc=$?
eq "9 R3: it adopts nothing" "1" "$rc"
has "9 R3: its adopt names the workspace's reeve" "$out" "reeve Aldric (session z) already holds this workspace"
hasnt "9 R3: never that it is an earlier session, by adopt" "$out" "earlier session"
eq "9 R3: it holds no name" "" "$(cat "$(SESS u)/name" 2>/dev/null)"

# Two reeves an older version seated together, before either recorded a
# harness, and this one's own unknown: ranked by when each pane was recorded,
# so they never shut each other out.
fresh pre-upgrade
mkrec x Aldric w1:p1 w1 $((now - 3600))
mkrec y Bran w1:p2 w1 $((now - 1800))
as x '' w1:p1 w1 bash -c '. "$1"; seat_rival' _ "$LIB" >/dev/null; rc=$?
eq "9 with no harness to go by, the pane recorded first holds" "1" "$rc"
out=$(as y '' w1:p2 w1 bash -c '. "$1"; seat_rival' _ "$LIB"); rc=$?
eq "9 and the one recorded later is the rival" "0 x Aldric workspace" "$rc $out"
# Recorded in the same second, nothing parts them: each holds, fail closed.
stamp "$(SESS y)/pane" $((now - 3600))
out=$(as y '' w1:p2 w1 bash -c '. "$1"; seat_rival' _ "$LIB"); rc=$?
eq "9 a tie holds against the one asking" "0 x Aldric workspace" "$rc $out"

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

printf '\n--- 13. a harness sharer with no heartbeat says nothing on stderr ---\n'
# A named record whose live harness this one shares, its `seen` never written:
# read as seen 0, as ever, and the missing file is no message of the shell's.
# `< seen 2>/dev/null` said one: the input redirection fails before the one
# meant to hide it is in effect.
fresh sharer
harness; HS2=$H
mkdir -p "$(SESS s1)"
printf 'Aldric\n' > "$(SESS s1)/name"
bash -c '. "$1"; harness_stamp "$2"' _ "$LIB" "$HS2" > "$(SESS s1)/harness-pid"
out=$(bash -c '. "$1"; harness_sharers "$2" me' _ "$LIB" "$HS2" 2>"$SCRATCH/err13")
eq "13 the sharer is listed, seen 0" "$(printf '%012d %012d s1' 0 0)" "$out"
eq "13 nothing on stderr" "" "$(cat "$SCRATCH/err13")"

printf '\n--- 14. a hall reeve whose pane moved holds the workspace it sits in now ---\n'
# HALL_WORKSPACE_ID names the workspace a hall pane started in. A pane moved
# since (`hall pane move --workspace w2`) leaves it naming the old one, so a
# seat recorded from it kept w1 held, and refused a new reeve in the workspace
# Aldric had left. The seat is read live from the pane, as the reeve's group
# is (backends/hall.sh ensure_group); unread, the variable stands.
# A stateful hall: `pane get` answers from $PANES14, `<pane> <workspace>` per
# line, its tab `<pane>:t`, one tab per pane; `workspace get` and `workspace
# rename` from $LABELS14, `<workspace> <label>`, for any workspace a pane is
# in; `tab list` one tab per pane of the workspace, listed in $PANES14 order.
# So reeve-name labels the reeve's workspace and records it as its group
# (`group.hall`). Only on $SOCK; every call logged. Anything else refused.
LIVE="$SCRATCH/fakebin-live"; mkdir -p "$LIVE"
PANES14="$SCRATCH/panes14"; LOG14="$SCRATCH/log14"; LABELS14="$SCRATCH/labels14"
cat > "$LIVE/hall" <<'HALL'
#!/usr/bin/env bash
printf '%s |sock=%s\n' "$*" "${HALL_SOCKET_PATH-}" >> "$LOG14"
[ "${HALL_SOCKET_PATH-}" = "$SOCK14" ] || exit 1
case "$1 ${2:-}" in
  'pane get')
    [ -n "${FAIL14:-}" ] && [ "$(cat "$FAIL14" 2>/dev/null)" = "$3" ] && exit 1
    w=$(awk -v p="$3" '$1 == p { print $2; exit }' "$PANES14" 2>/dev/null)
    [ -n "$w" ] || { printf '{"error":{"code":"pane_not_found"}}\n' >&2; exit 1; }
    printf '{"result":{"pane":{"pane_id":"%s","tab_id":"%s:t","workspace_id":"%s"}}}\n' "$3" "$3" "$w" ;;
  'workspace get')
    awk -v w="$3" '$2 == w { f = 1 } END { exit !f }' "$PANES14" 2>/dev/null || exit 1
    l=$(awk -v w="$3" '$1 == w { print $2 }' "$LABELS14" 2>/dev/null | tail -n 1)
    printf '{"result":{"workspace":{"workspace_id":"%s","label":"%s"}}}\n' "$3" "$l" ;;
  'workspace rename')
    printf '%s %s\n' "$3" "$4" >> "$LABELS14"; printf '{"result":{}}\n' ;;
  'tab list')
    t=$(awk -v w="$4" '$2 == w { printf "%s{\"tab_id\":\"%s:t\"}", (n++ ? "," : ""), $1 }' "$PANES14")
    printf '{"result":{"tabs":[%s]}}\n' "$t" ;;
  *) exit 1 ;;
esac
HALL
chmod +x "$LIVE/hall"
export PANES14 LOG14 LABELS14 SOCK14="$SOCK"
live_as() { REEVE_HALL_BIN="$LIVE/hall" hall_as "$@"; }
pane_gets() { grep -c '^pane get ' "$LOG14" 2>/dev/null; }
fresh moved
harness; HA=$H
harness; HF=$H
harness; HG=$H
printf 'w1:p2 w1\nw1:p1 w1\nw2:p5 w2\n' > "$PANES14"; : > "$LABELS14"
eq "14 the reeve is named in its hall pane" "Aldric" "$(live_as a "$HA" w1:p2 w1 "$N" 2>/dev/null)"
eq "14 its seat, the workspace its pane sits in" "w1@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
eq "14 and its group, the same workspace, labelled" "w1@$SOCK:Aldric" \
  "$(cat "$(SESS a)/group.hall" 2>/dev/null):$(awk '$1 == "w1" { print $2 }' "$LABELS14" | tail -n 1)"
# The pane moves to w2. hall keeps the pane id; HALL_WORKSPACE_ID still says w1.
# Aldric then only watches: adopt and status, never reeve-name or dispatch,
# so its group record still names w1.
printf 'w1:p2 w2\nw1:p1 w1\nw2:p5 w2\n' > "$PANES14"
live_as a "$HA" w1:p2 w1 "$ADOPT" --mine >/dev/null 2>&1
live_as a "$HA" w1:p2 w1 "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 its next command records the workspace it moved to" "w2@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
eq "14 watching rewrites no group: it still names the one it left" "w1@$SOCK" "$(cat "$(SESS a)/group.hall" 2>/dev/null)"
# A hand tab of Aldric's errand still open in w1: w1 stays Aldric's, as the
# group its hands open in (group_keeps_hands), so a new reeve there is refused.
printf 'reeve=Aldric\nsession=a\noffice=scout\nbackend=hall\ntarget=w1|w1:p9|w1:t9\n' > "$REEVE_HOME/state/t14.meta"
printf 'w1:p9 w1\n' >> "$PANES14"
out=$(live_as f "$HF" w1:p1 w1 "$N" 2>&1); rc=$?
eq "14 a new reeve where its hand tab is still open is refused" "1" "$rc"
has "14 naming the reeve whose hand is there" "$out" "reeve Aldric (session a) already holds this workspace"
# The hand's tab closes: nothing rewritten, and w1 is free.
printf 'w1:p2 w2\nw1:p1 w1\nw2:p5 w2\n' > "$PANES14"
out=$(live_as f "$HF" w1:p1 w1 "$N" 2>/dev/null); rc=$?
eq "14 a new reeve in the workspace it left is named" "0:Bran" "$rc:$out"
eq "14 and takes that workspace as its own group, labelled" "w1@$SOCK:Bran" \
  "$(cat "$(SESS f)/group.hall" 2>/dev/null):$(awk '$1 == "w1" { print $2 }' "$LABELS14" | tail -n 1)"
out=$(live_as g "$HG" w2:p5 w2 "$N" 2>&1); rc=$?
eq "14 one in the workspace it moved to is refused" "1" "$rc"
has "14 naming the reeve that sits there now" "$out" "reeve Aldric (session a) already holds this workspace"
# One Aldric command whose read of its own pane goes unanswered (a timeout, a
# busy server): its record keeps w2, never the variable's w1, so the workspace
# it sits in stays held and the one it left stays free.
FAIL14="$SCRATCH/fail14"; export FAIL14; printf 'w1:p2\n' > "$FAIL14"
: > "$LOG14"
live_as a "$HA" w1:p2 w1 "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 an unanswered read was asked" "1" "$([ "$(pane_gets)" -ge 1 ] && echo 1)"
: > "$FAIL14"
eq "14 an unanswered read keeps the workspace it recorded" "w2@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
out=$(live_as g "$HG" w2:p5 w2 "$N" 2>&1); rc=$?
eq "14 so one in the workspace it moved to is still refused" "1" "$rc"
has "14 still naming the reeve that sits there" "$out" "reeve Aldric (session a) already holds this workspace"
# A first record with the read unanswered: the variable, as before.
printf 'w1:p7\n' > "$FAIL14"
out=$(live_as n "$HG" w1:p7 w1 bash -c '. "$1"; pane_store n; cat "$(session_dir n)/workspace"' _ "$LIB" 2>/dev/null)
eq "14 a first record, unread: the variable" "w1@$SOCK" "$out"
# Recorded for another pane: that pane's workspace is not this one's.
printf 'w1:p8\n' > "$FAIL14"
out=$(live_as n "$HG" w1:p8 w3 bash -c '. "$1"; pane_store n; cat "$(session_dir n)/workspace"' _ "$LIB" 2>/dev/null)
eq "14 a record of another pane, unread: the variable" "w3@$SOCK" "$out"
: > "$FAIL14"
# One hall call per command: the seat asked again in a subshell, and the
# record, read once.
: > "$LOG14"
out=$(live_as a "$HA" w1:p2 w1 bash -c '. "$1"; reeve_workspace_load; x=$(seat_rival); pane_store a; reeve_workspace' _ "$LIB")
eq "14 read once in a command" "w2@$SOCK:1" "$out:$(pane_gets)"
has "14 of its own pane, on its own server" "$(cat "$LOG14")" "pane get w1:p2 |sock=$SOCK"
# A long watch reads it afresh each poll: the sentry clears the key.
: > "$LOG14"
out=$(live_as a "$HA" w1:p2 w1 bash -c '. "$1"; reeve_workspace_load; printf "%s " "$(reeve_workspace)";
  printf "w1:p2 w1\n" > "$PANES14"; reeve_workspace_load; printf "%s " "$(reeve_workspace)";
  _REEVE_WS_KEY=; reeve_workspace' _ "$LIB")
eq "14 cached in a command, afresh once cleared" "w2@$SOCK w2@$SOCK w1@$SOCK:2" "$out:$(pane_gets)"
# Unread: the workspace this pane recorded for the session, else the
# variable, as before. Unset: none, and hall is not asked.
: > "$PANES14"; : > "$LOG14"
out=$(live_as a "$HA" w1:p2 w1 bash -c '. "$1"; reeve_workspace' _ "$LIB" 2>"$SCRATCH/err14")
eq "14 a pane hall cannot read: its record of that pane, quietly" "w2@$SOCK:1:" "$out:$(pane_gets):$(cat "$SCRATCH/err14")"
: > "$LOG14"
out=$(live_as z "$HG" w1:p2 w1 bash -c '. "$1"; reeve_workspace' _ "$LIB" 2>"$SCRATCH/err14")
eq "14 no record of that pane: the variable, quietly" "w1@$SOCK:1:" "$out:$(pane_gets):$(cat "$SCRATCH/err14")"
: > "$LOG14"
out=$(REEVE_HALL_BIN="$LIVE/hall" env REEVE_HARNESS_PID="$HA" HALL_ENV=1 HALL_PANE_ID=w1:p2 HALL_SOCKET_PATH="$SOCK" \
  bash -c '. "$1"; reeve_workspace' _ "$LIB")
eq "14 no HALL_WORKSPACE_ID: no workspace, nothing asked" ":0" "$out:$(pane_gets)"
printf 'w1:p2 w2\n' > "$PANES14"; : > "$LOG14"
out=$(REEVE_HAND=x live_as a "$HA" w1:p2 w1 bash -c '. "$1"; reeve_workspace' _ "$LIB")
eq "14 never asked from a hand" "w1@$SOCK:0" "$out:$(pane_gets)"
out=$(REEVE_HALL_SOCKET=/elsewhere.sock live_as z "$HG" w1:p2 w1 bash -c '. "$1"; reeve_workspace' _ "$LIB")
eq "14 never of a server other than its pane's" "w1@$SOCK:0" "$out:$(pane_gets)"
: > "$LOG14"
out=$(REEVE_HOME="$SCRATCH/home-none" live_as a "$HA" w1:p2 w1 bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null)
eq "14 no sessions recorded: no seat, nothing asked" ":0" "$out:$(pane_gets)"

# Moved away, read, moved back, then one read unanswered: the workspace it
# recorded (w6) is as stale as the variable once was. Neither is known good,
# so both are held (`workspace` and `workspace.unread`) until the next good
# read, which takes the stale one away.
fresh moved-back
harness; HA=$H
harness; HF=$H
harness; HG=$H
printf 'w5:p1 w5\nw5:p2 w5\nw6:p3 w6\n' > "$PANES14"; : > "$LABELS14"; : > "$FAIL14"
eq "14 MB: the reeve is named in w5" "Aldric" "$(live_as a "$HA" w5:p1 w5 "$N" 2>/dev/null)"
printf 'w5:p1 w6\nw5:p2 w5\nw6:p3 w6\n' > "$PANES14"
live_as a "$HA" w5:p1 w5 "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 MB: moved away, read: w6" "w6@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
printf 'w5:p1 w5\nw5:p2 w5\nw6:p3 w6\n' > "$PANES14"; printf 'w5:p1\n' > "$FAIL14"
live_as a "$HA" w5:p1 w5 "$ROOT/bin/reeve-status" >/dev/null 2>&1
: > "$FAIL14"
eq "14 MB: moved back, unread: both held" "w6@$SOCK w5@$SOCK" \
  "$(cat "$(SESS a)/workspace" 2>/dev/null) $(cat "$(SESS a)/workspace.unread" 2>/dev/null)"
out=$(live_as f "$HF" w5:p2 w5 "$N" 2>&1); rc=$?
eq "14 MB: one in the workspace it came back to is refused" "1" "$rc"
has "14 MB: naming the reeve back there" "$out" "reeve Aldric (session a) already holds this workspace"
out=$(live_as g "$HG" w6:p3 w6 "$N" 2>&1); rc=$?
eq "14 MB: the one it left, unread, is held too" "1" "$rc"
has "14 MB: naming the same reeve" "$out" "reeve Aldric (session a) already holds this workspace"
live_as a "$HA" w5:p1 w5 "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 MB: the next good read records w5 alone" "w5@$SOCK:no" \
  "$(cat "$(SESS a)/workspace" 2>/dev/null):$([ -e "$(SESS a)/workspace.unread" ] && echo yes || echo no)"
out=$(live_as g "$HG" w6:p3 w6 "$N" 2>/dev/null); rc=$?
eq "14 MB: then the one it left is free" "0:Bran" "$rc:$out"
out=$(live_as f "$HF" w5:p2 w5 "$N" 2>&1); rc=$?
eq "14 MB: and the one it sits in still held" "1" "$rc"

# In the command itself, unread: its own seat is the workspace this pane
# recorded for it (a /clear: the session it replaced, same harness, same
# pane), not the variable's. Bran's harness is older; Aldric moved w7 -> w8
# and Bran sat down in w7. Aldric is judged as a good read judges it.
seat_moved_setup() {
  fresh "$1"
  harness; HB=$H
  harness; HA=$H
  printf 'w7:p1 w7\nw7:p2 w7\n' > "$PANES14"; : > "$LABELS14"; : > "$FAIL14"
  live_as a "$HA" w7:p1 w7 "$N" >/dev/null 2>&1
  printf 'w7:p1 w8\nw7:p2 w7\n' > "$PANES14"
  live_as a "$HA" w7:p1 w7 "$ROOT/bin/reeve-status" >/dev/null 2>&1
}
seat_moved_setup seat-unread
eq "14 SU: Aldric moved to w8" "w8@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
out=$(live_as b "$HB" w7:p2 w7 "$N" 2>/dev/null); rc=$?
eq "14 SU: Bran, the older harness, sits down in w7" "0:Bran" "$rc:$out"
out=$(live_as a "$HA" w7:p1 w7 bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null); rc=$?
eq "14 SU: a good read: Aldric holds its seat" "1:" "$rc:$out"
printf 'w7:p1\n' > "$FAIL14"
out=$(live_as a "$HA" w7:p1 w7 bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null); rc=$?
eq "14 SU: unread: the same, never refused by the workspace it left" "1:" "$rc:$out"
trail "w7:p1@$SOCK" a Aldric clear
out=$(hook_in a2 clear | live_as a2 "$HA" w7:p1 w7 "$START" 2>&1)
hasnt "14 SU: its /clear, unread, is no stranger here" "$out" "Not a reeve here"
eq "14 SU: and keeps its name" "Aldric" "$(live_as a2 "$HA" w7:p1 w7 bash -c '. "$1"; session_name a2' _ "$LIB" 2>/dev/null)"
: > "$FAIL14"
seat_moved_setup seat-unread-resume
live_as b "$HB" w7:p2 w7 "$N" >/dev/null 2>&1
kill "$HA" 2>/dev/null; wait "$HA" 2>/dev/null
harness; HA=$H
printf 'w7:p1\n' > "$FAIL14"
out=$(hook_in a resume | live_as a "$HA" w7:p1 w7 "$START" 2>&1)
hasnt "14 SU: its restart resumed there, unread, is no stranger either" "$out" "Not a reeve here"
: > "$FAIL14"
out=$(hook_in a resume | live_as a "$HA" w7:p1 w7 "$START" 2>&1)
hasnt "14 SU: as with a good read" "$out" "Not a reeve here"

# The other way: Aldric (older) sits in w9, Bran moves its pane in from wA.
# Unread, Bran's command is judged by the workspace its pane recorded, so
# once one command recorded w9 it is refused, as a good read refuses it.
# Before any (only refused commands ran there, which record nothing), its
# record and its variable both say wA: unknowable, it passes, the accepted
# limit.
fresh seat-into
harness; HC=$H
harness; HA=$H
printf 'w9:p1 w9\nwA:p1 wA\n' > "$PANES14"; : > "$LABELS14"; : > "$FAIL14"
live_as c "$HC" w9:p1 w9 "$N" >/dev/null 2>&1
live_as a "$HA" wA:p1 wA "$N" >/dev/null 2>&1
printf 'w9:p1 w9\nwA:p1 w9\n' > "$PANES14"
out=$(live_as a "$HA" wA:p1 wA bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null); rc=$?
eq "14 SI: moved into w9, a good read: refused, naming Aldric" "0:c Aldric workspace" "$rc:$out"
printf 'wA:p1\n' > "$FAIL14"
out=$(live_as a "$HA" wA:p1 wA bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null); rc=$?
eq "14 SI: unread, nothing recorded there yet: passes, the accepted limit" "1:" "$rc:$out"
: > "$FAIL14"
live_as a "$HA" wA:p1 wA "$ROOT/bin/reeve-status" >/dev/null 2>&1
printf 'wA:p1\n' > "$FAIL14"
out=$(live_as a "$HA" wA:p1 wA bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null); rc=$?
eq "14 SI: unread once w9 is recorded: refused, naming Aldric" "0:c Aldric workspace" "$rc:$out"
: > "$FAIL14"

# A rival's unread second seat refuses only a session taking a new seat.
# Aldric (older) moves w9 -> wA, read; Bran (newer) sits down in w9 by good
# reads. One Aldric read unanswered holds w9 again (`workspace.unread`): a
# nameless newcomer there is refused by it, Bran and its /clear never are.
unread_moved_setup() { # unread_moved_setup <home> <from ws> <to ws>   Aldric, unread
  fresh "$1"
  harness; HA=$H
  harness; HB=$H
  harness; HF=$H
  printf '%s:p1 %s\n%s:p2 %s\n%s:p3 %s\n' "$2" "$2" "$2" "$2" "$2" "$2" > "$PANES14"
  : > "$LABELS14"; : > "$FAIL14"
  live_as a "$HA" "$2:p1" "$2" "$N" >/dev/null 2>&1
  printf '%s:p1 %s\n%s:p2 %s\n%s:p3 %s\n' "$2" "$3" "$2" "$2" "$2" "$2" > "$PANES14"
  live_as a "$HA" "$2:p1" "$2" "$ROOT/bin/reeve-status" >/dev/null 2>&1
}
unread_moved_setup rival-unread w9 wA
out=$(live_as b "$HB" w9:p2 w9 "$N" 2>/dev/null); rc=$?
eq "14 RU: Bran sits down in the workspace Aldric left" "0:Bran" "$rc:$out"
printf 'w9:p1\n' > "$FAIL14"
live_as a "$HA" w9:p1 w9 "$ROOT/bin/reeve-status" >/dev/null 2>&1
: > "$FAIL14"
eq "14 RU: Aldric, unread, holds w9 as a second seat" "wA@$SOCK w9@$SOCK" \
  "$(cat "$(SESS a)/workspace" 2>/dev/null) $(cat "$(SESS a)/workspace.unread" 2>/dev/null)"
out=$(live_as b "$HB" w9:p2 w9 "$BRIEF" t14ru "$REPO" --office scout 2>&1); rc=$?
eq "14 RU: Bran, seated by good reads, still briefs" "0" "$rc"
hasnt "14 RU: never refused by Aldric's side file" "$out" "already holds this workspace"
trail "w9:p2@$SOCK" b Bran clear
out=$(hook_in b2 clear | live_as b2 "$HB" w9:p2 w9 "$START" 2>&1)
hasnt "14 RU: Bran's /clear is no stranger here" "$out" "Not a reeve here"
eq "14 RU: and keeps its name" "Bran" "$(cat "$(SESS b2)/name" 2>/dev/null)"
out=$(live_as b2 "$HB" w9:p2 w9 "$N" 2>&1)
hasnt "14 RU: and keeps the workspace it sits in to label" "$out" "no workspace of this reeve's"
eq "14 RU: its group, still w9" "w9@$SOCK" "$(cat "$(SESS b2)/group.hall" 2>/dev/null)"
out=$(live_as b2 "$HB" w9:p2 w9 bash -c '. "$1"; group_held_elsewhere b2 hall' _ "$LIB" 2>/dev/null)
eq "14 RU: never held against it by Aldric's side file" "" "$out"
out=$(live_as z "$HF" wZ:p1 wZ bash -c '. "$1"; group_seats a hall' _ "$LIB" 2>/dev/null); rc=$?
eq "14 RU: asked for no seated reeve, the side file holds Aldric's group" "0" "$rc"
live_as b2 "$HB" w9:p2 w9 "$ADOPT" --mine >/dev/null 2>&1; rc=$?
eq "14 RU: and adopts its errand" "0:b2" "$rc:$(owner t14ru)"
out=$(live_as f "$HF" w9:p3 w9 "$N" 2>&1); rc=$?
eq "14 RU: a nameless newcomer in w9 is still refused" "1" "$rc"
# Aldric's side file and Bran's seat both hold w9: the refusal names Bran,
# whose recorded seat is w9, never Aldric, which sits in wA, whatever the
# glob order (a before b2).
has "14 RU: naming the reeve seated there, not the side file's" "$out" "reeve Bran (session b2) already holds this workspace"
out=$(live_as f "$HF" w9:p3 w9 bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null)
eq "14 RU: seat_rival prefers the recorded seat over the side file" "b2 Bran workspace" "$out"
live_as a "$HA" w9:p1 w9 "$ROOT/bin/reeve-status" >/dev/null 2>&1
out=$(live_as f "$HF" w9:p3 w9 bash -c '. "$1"; seat_rival' _ "$LIB" 2>/dev/null)
eq "14 RU: Aldric's next good read lets go: Bran's seat is what holds w9" "b2 Bran workspace" "$out"

# A crashed reeve never makes the good read that takes its side file away, so
# the file holds nothing once its harness is gone: a new reeve in the workspace
# it left labels it as its own group.
unread_moved_setup crashed-unread wF wG
eq "14 CU: Aldric's group, the workspace it left" "wF@$SOCK" "$(cat "$(SESS a)/group.hall" 2>/dev/null)"
printf 'wF:p1\n' > "$FAIL14"
live_as a "$HA" wF:p1 wF "$ROOT/bin/reeve-status" >/dev/null 2>&1
: > "$FAIL14"
eq "14 CU: unread, wF held as a second seat" "wF@$SOCK" "$(cat "$(SESS a)/workspace.unread" 2>/dev/null)"
live_as b "$HB" wF:p2 wF bash -c '. "$1"; group_seats a hall' _ "$LIB" >/dev/null 2>&1; rc=$?
eq "14 CU: its group held by the side file while Aldric's harness runs" "0:wF@$SOCK" \
  "$rc:$(live_as b "$HB" wF:p2 wF bash -c '. "$1"; workspace_unread a' _ "$LIB" 2>/dev/null)"
kill "$HA" 2>/dev/null; wait "$HA" 2>/dev/null
live_as b "$HB" wF:p2 wF bash -c '. "$1"; group_seats a hall' _ "$LIB" >/dev/null 2>&1; rc=$?
eq "14 CU: its harness gone, its side file holds nothing" "1:" \
  "$rc:$(live_as b "$HB" wF:p2 wF bash -c '. "$1"; workspace_unread a' _ "$LIB" 2>/dev/null)"
out=$(live_as b "$HB" wF:p2 wF bash -c '. "$1"; group_held_elsewhere b hall' _ "$LIB" 2>/dev/null)
eq "14 CU: nor holds Aldric's group against a new reeve" "" "$out"
out=$(live_as b "$HB" wF:p2 wF "$N" 2>&1); rc=$?
eq "14 CU: a new reeve there is named" "0" "$rc"
hasnt "14 CU: with a workspace to label" "$out" "no workspace of this reeve's"
eq "14 CU: and labels the workspace Aldric left" "wF@$SOCK:Bran" \
  "$(cat "$(SESS b)/group.hall" 2>/dev/null):$(awk '$1 == "wF" { print $2 }' "$LABELS14" | tail -n 1)"

# An ended session's side file goes with it.
unread_moved_setup end-unread wH wI
printf 'wH:p1\n' > "$FAIL14"
live_as a "$HA" wH:p1 wH "$ROOT/bin/reeve-status" >/dev/null 2>&1
: > "$FAIL14"
eq "14 EU: unread, a side file" "yes" "$([ -e "$(SESS a)/workspace.unread" ] && echo yes || echo no)"
hook_in a startup SessionEnd prompt_input_exit | live_as a "$HA" wH:p1 wH "$ROOT/bin/reeve-session-end" >/dev/null 2>&1
eq "14 EU: reeve-session-end takes it away" "no" "$([ -e "$(SESS a)/workspace.unread" ] && echo yes || echo no)"

# Moved back, every read good: Aldric (older) named in wE, moved to wF; Bran
# (newer) sits down in wE and labels it; Aldric's pane moves back into wE.
# Aldric holds the seat by the seat order, so wE is its group again: its hands
# go there and its reeve-name relabels it. Bran, outranked, finds wE held: no
# brief, no dispatch, and its reeve-name labels nothing and makes nothing.
fresh moved-back-labelled
harness; HA=$H
harness; HB=$H
printf 'wE:p1 wE\nwE:p2 wE\n' > "$PANES14"; : > "$LABELS14"; : > "$FAIL14"
eq "14 MX: Aldric is named in wE" "Aldric" "$(live_as a "$HA" wE:p1 wE "$N" 2>/dev/null)"
printf 'wE:p1 wF\nwE:p2 wE\n' > "$PANES14"
live_as a "$HA" wE:p1 wE "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 MX: moved to wF, read" "wF@$SOCK" "$(cat "$(SESS a)/workspace" 2>/dev/null)"
out=$(live_as b "$HB" wE:p2 wE "$N" 2>/dev/null); rc=$?
eq "14 MX: Bran sits down in wE" "0:Bran" "$rc:$out"
eq "14 MX: and labels it" "wE@$SOCK:Bran" \
  "$(cat "$(SESS b)/group.hall" 2>/dev/null):$(awk '$1 == "wE" { print $2 }' "$LABELS14" | tail -n 1)"
printf 'wE:p1 wE\nwE:p2 wE\n' > "$PANES14"
live_as a "$HA" wE:p1 wE "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 MX: Aldric moved back into wE, read" "wE@$SOCK:no" \
  "$(cat "$(SESS a)/workspace" 2>/dev/null):$([ -e "$(SESS a)/workspace.unread" ] && echo yes || echo no)"
live_as a "$HA" wE:p1 wE "$BRIEF" t14mx "$REPO" --office scout >/dev/null 2>&1; rc=$?
eq "14 MX: Aldric, first in the seat order, briefs" "0" "$rc"
out=$(live_as b "$HB" wE:p2 wE "$BRIEF" t14mb "$REPO" --office scout 2>&1); rc=$?
eq "14 MX: Bran is refused" "1" "$rc"
has "14 MX: naming Aldric" "$out" "reeve Aldric (session a) already holds this workspace"
out=$(live_as a "$HA" wE:p1 wE bash -c '. "$1"; group_args a hall Aldric' _ "$LIB" 2>/dev/null)
eq "14 MX: Aldric's group is wE, held by nobody against it" "wE@$SOCK" "$out"
: > "$LOG14"
out=$(live_as a "$HA" wE:p1 wE "$N" 2>&1); rc=$?
eq "14 MX: Aldric's reeve-name" "0" "$rc"
hasnt "14 MX: finds its workspace to label" "$out" "no workspace of this reeve's"
eq "14 MX: and relabels wE Aldric" "wE@$SOCK:Aldric" \
  "$(cat "$(SESS a)/group.hall" 2>/dev/null):$(awk '$1 == "wE" { print $2 }' "$LABELS14" | tail -n 1)"
out=$(live_as b "$HB" wE:p2 wE bash -c '. "$1"; group_args b hall Bran' _ "$LIB" 2>/dev/null)
eq "14 MX: Bran's group args: its known wE, held by Aldric" "wE@$SOCK wE@$SOCK" "$(printf '%s' "$out" | tr '\n' ' ')"
out=$(live_as b "$HB" wE:p2 wE "$N" 2>&1)
has "14 MX: Bran's reeve-name labels nothing" "$out" "no workspace of this reeve's to label Bran"
eq "14 MX: wE keeps Aldric's label" "Aldric" "$(awk '$1 == "wE" { print $2 }' "$LABELS14" | tail -n 1)"
hasnt "14 MX: and makes no workspace" "$(cat "$LOG14")" "workspace create"
out=$(live_as b "$HB" wE:p2 wE "$DISPATCH" t14mx --dry-run 2>&1); rc=$?
eq "14 MX: nor dispatches, a dry run included" "1" "$rc"
has "14 MX: saying why" "$out" "reeve Aldric (session a) already holds this workspace"

# The same, but Aldric's group follows it to wF first (its dispatch there
# calls reeve_group), so back in wE it sits by its recorded seat while its
# group still names wF. No group rule holds wE against Bran then: Bran's
# reeve-name, outranked in its seat, still labels nothing and makes nothing,
# and Aldric's next reeve-name takes wE back.
fresh moved-back-grouped
harness; HA=$H
harness; HB=$H
printf 'wE:p1 wE\nwE:p2 wE\n' > "$PANES14"; : > "$LABELS14"; : > "$FAIL14"
live_as a "$HA" wE:p1 wE "$N" >/dev/null 2>&1
printf 'wE:p1 wF\nwE:p2 wE\n' > "$PANES14"
live_as a "$HA" wE:p1 wE "$ROOT/bin/reeve-status" >/dev/null 2>&1
out=$(live_as a "$HA" wE:p1 wE bash -c '. "$1"; reeve_group "$2" hall Aldric' _ "$LIB" "$ROOT/bin" 2>/dev/null)
eq "14 MXv: Aldric's group follows it to wF" "wF@$SOCK:wF@$SOCK:Aldric" \
  "$out:$(cat "$(SESS a)/group.hall" 2>/dev/null):$(awk '$1 == "wF" { print $2 }' "$LABELS14" | tail -n 1)"
out=$(live_as b "$HB" wE:p2 wE "$N" 2>/dev/null); rc=$?
eq "14 MXv: Bran sits down in wE and labels it" "0:Bran:Bran" \
  "$rc:$out:$(awk '$1 == "wE" { print $2 }' "$LABELS14" | tail -n 1)"
printf 'wE:p1 wE\nwE:p2 wE\n' > "$PANES14"
live_as a "$HA" wE:p1 wE "$ROOT/bin/reeve-status" >/dev/null 2>&1
eq "14 MXv: Aldric moved back into wE, its group still wF" "wE@$SOCK:wF@$SOCK" \
  "$(cat "$(SESS a)/workspace" 2>/dev/null):$(cat "$(SESS a)/group.hall" 2>/dev/null)"
: > "$LOG14"
out=$(live_as b "$HB" wE:p2 wE "$N" 2>&1); rc=$?
eq "14 MXv: Bran's reeve-name keeps its name" "0" "$rc"
has "14 MXv: and labels nothing, naming Aldric" "$out" \
  "no workspace of this reeve's to label Bran: reeve Aldric (session a) already holds the one it sits in"
hasnt "14 MXv: no workspace renamed" "$(cat "$LOG14")" "workspace rename"
hasnt "14 MXv: none made" "$(cat "$LOG14")" "workspace create"
hasnt "14 MXv: nor its own tab" "$(cat "$LOG14")" "tab rename"
hasnt "14 MXv: nor any tab moved" "$(cat "$LOG14")" "tab move"
out=$(live_as a "$HA" wE:p1 wE "$N" 2>&1); rc=$?
hasnt "14 MXv: Aldric's next reeve-name finds wE to label" "$out" "no workspace of this reeve's"
eq "14 MXv: and relabels wE Aldric, its group again" "0:wE@$SOCK:Aldric" \
  "$rc:$(cat "$(SESS a)/group.hall" 2>/dev/null):$(awk '$1 == "wE" { print $2 }' "$LABELS14" | tail -n 1)"

printf '\n--- 15. records with no heartbeat are read quietly ---\n'
# A `seen` never written reads as none, as ever, with no message of the
# shell's: `< seen 2>/dev/null` said one, its input redirection failing before
# the one meant to hide it is in effect.
fresh quiet
mkdir -p "$(SESS q1)" "$(SESS q3)" "$(SESS q4)" "$(SESS q5)" "$(SESS q6)" "$(SESS q7)" "$REEVE_HOME/state/trails"
printf 'q2\n' > "$(SESS q1)/successor"
out=$(bash -c '. "$1"; successor_of q1' _ "$LIB" 2>"$SCRATCH/err15")
eq "15 successor_of: the successor, quietly" "q2:" "$out:$(cat "$SCRATCH/err15")"
printf 'session=q3\nended=%s\n' "$(date +%s)" > "$REEVE_HOME/state/trails/t15"
bash -c '. "$1"; session_ended q3' _ "$LIB" 2>"$SCRATCH/err15"; rc=$?
eq "15 session_ended: ended, quietly" "0:" "$rc:$(cat "$SCRATCH/err15")"
printf 'w9:p1@%s\n' "$SOCK" > "$(SESS q4)/pane"; printf 'w9:p1@%s\n' "$SOCK" > "$(SESS q5)/pane"
date +%s > "$(SESS q5)/seen"
bash -c '. "$1"; pane_superseded q4 "$2"' _ "$LIB" "w9:p1@$SOCK" 2>"$SCRATCH/err15"; rc=$?
eq "15 pane_superseded, its own seen missing: superseded, quietly" "0:" "$rc:$(cat "$SCRATCH/err15")"
printf 'w8:p1@%s\n' "$SOCK" > "$(SESS q6)/pane"; printf 'w8:p1@%s\n' "$SOCK" > "$(SESS q7)/pane"
printf '1\n' > "$(SESS q6)/seen"
bash -c '. "$1"; pane_superseded q6 "$2"' _ "$LIB" "w8:p1@$SOCK" 2>"$SCRATCH/err15"; rc=$?
eq "15 pane_superseded, the other's seen missing: not superseded, quietly" "1:" "$rc:$(cat "$SCRATCH/err15")"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
