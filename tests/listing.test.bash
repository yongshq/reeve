#!/usr/bin/env bash
# bin/reeve-listing: every reeve and errand in flight, as JSON, for a reader
# that polls it once a second.
#
# Pinned here:
#   1. the exact document, version 1, for a known home: the golden case
#   2. it is JSON: a question holding quotes, a backslash, a tab and control
#      characters comes out escaped
#   3. which errands: torn down out, never dispatched out, done but not yet
#      cleaned up in; a record with no backend reads herdr, with no place null
#   4. which reeves: live ones, and gone ones only while they own an errand in
#      flight; one row per name, a live one first; a session another took over
#      from is not live
#   5. waiting, idle and wedged from the sentry's own latches, at its own dwell
#      and window edges, and false while the owner's watch is not running; each
#      flag's since the first field of its latch, null while it is false
#   6. it writes nothing and calls no backend, whatever session it runs in
#   7. --home over REEVE_HOME over ~/.reeve; exit 1 and one stderr line only
#      for a home it cannot read, and nothing on stderr otherwise; a record it
#      cannot read left out, a status it cannot read unknown, as the help says
#   8. owner_reeve is the owning session's name now, so a hand still nests
#      under a renamed reeve; the recorded name only when the session has none
#   9. always valid UTF-8, whatever bytes a hand wrote
#  10. against the real sentry: a watch that wakes, exits and starts again over
#      the same silence, screen or dialog raises the flag with the same since;
#      a new one raises it with a new since
#  11. a quiet reeve with no errand: dropped once its heartbeat is past
#      session-stale, listed live while the documented gauge, run by its timer,
#      keeps it fresh, and gone again past session-stale once nothing runs it
#  12. work: an open errand's repo, copy, branch, base and landed off its
#      record and git; a finished unlanded one kept, an open pull request; a
#      finished landed one, its session freed, out; a steward, or a record
#      with no copy or branch on disk, null work; never dispatched still out;
#      and the repository untouched by the git it asks
#  13. landed as bin/reeve-teardown reads it: on the base, the holding's
#      default or a long-lived branch; a branch with no commits of its own
#      not landed; a finished errand never left out while its copy is on disk
#  14. --merged asked only for a branch and a target that exist
#  15. long_lived_branches not asked for a branch landed on the default, asked
#      for one landed only on another long-lived branch
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { case $2 in *"$3"*) ok "$1" ;; *) bad "$1" "did not mention [$3] in: $2" ;; esac; }
nas() { case $2 in *"$3"*) bad "$1" "should not have mentioned [$3]" ;; *) ok "$1" ;; esac; }

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'chmod -R u+rwx "$SCRATCH" 2>/dev/null; rm -rf "$SCRATCH"' EXIT
unset CLAUDE_CODE_SESSION_ID REEVE_SESSION REEVE_NAME REEVE_HAND REEVE_BACKEND REEVE_ROOT REEVE_NOW \
      REEVE_ATTN_NOW REEVE_ATTN_DWELL \
      HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID \
      HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
      HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION
H="$SCRATCH/home"
export REEVE_HOME="$H"
mkdir -p "$H/state/sessions" "$H/errands" "$H/config"

# Nothing may be asked of a backend: a code root whose backends record any
# call, and a herdr and a hall first on PATH that do the same.
CALLS="$SCRATCH/called"; export CALLS
export REEVE_ROOT="$SCRATCH/root"
mkdir -p "$REEVE_ROOT/backends"
ln -s "$ROOT/bin" "$REEVE_ROOT/bin"
for b in herdr hall; do
  printf 'echo "%s backend sourced" >> "$CALLS"\n' "$b" > "$REEVE_ROOT/backends/$b.sh"
done
FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
for b in herdr hall; do printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\nexit 1\n' "$b" > "$FAKE/$b"; chmod +x "$FAKE/$b"; done
export PATH="$FAKE:$PATH"

L() { "$ROOT/bin/reeve-listing" "$@"; }

# One clock for every process: the reeves' heartbeats and the latches' dwell.
NOW=1800000000
export REEVE_NOW=$NOW REEVE_ATTN_NOW=$NOW REEVE_ATTN_DWELL=90

# backdate <file> <seconds before NOW>   its mtime, on the test's clock
backdate() {
  local ts=$(( NOW - $2 )) stamp
  stamp=$(date -r "$ts" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$ts" +%Y%m%d%H%M.%S)
  touch -t "$stamp" "$1"
}

# --- the home -----------------------------------------------------------------
# session <sid> <name|-> <seen> [<pane>] [<place>]
session() {
  local d="$H/state/sessions/$1"; mkdir -p "$d"
  [ "$2" != - ] && printf '%s\n' "$2" > "$d/name"
  printf '%s\n' "$3" > "$d/seen"
  [ -n "${4:-}" ] && printf '%s\n' "$4" > "$d/pane"
  [ -n "${5:-}" ] && printf '%s\n' "$5" > "$d/place"
  return 0
}
# meta <id> <lines...>   the record, one key=value per argument
meta() { local id=$1; shift; printf '%s\n' "$@" > "$H/state/$id.meta"; }
# log <id> <lines...>    the status file
log() { local id=$1; shift; mkdir -p "$H/errands/$id"; printf '%s\n' "$@" > "$H/errands/$id/status"; }

session s-ald Aldric $NOW 'w1:p1@/run/hall.sock' 'hall default'
session s-bran Bran $NOW 'w4:p2@/run/herdr.sock'
session s-gone Cedric $((NOW - 5000)) 'w2:p1@/run/hall.sock' 'hall default'
session s-idle Osric $((NOW - 5000))
session s-anon - $NOW

meta fix-auth office=mason reeve=Aldric session=s-ald backend=hall place=default \
  'target=w1|w1:p3|w1:t2#c123l456' dispatched=2026-10-01T10:00:00
log fix-auth 'working: 2026-10-01T10:00:00Z reading' 'needs-decision [key=base]: 2026-10-01T10:05:00Z Which base?'
meta scout-x office=scout session=s-bran 'target=w4|w4:p7' dispatched=2026-10-01T10:00:00
log scout-x 'working: on it' 'done: 2026-10-01T11:00:00Z report written'
meta orphan office=scribe session=s-gone backend=hall place=default 'target=w2|w2:p5|w2:t3' \
  dispatched=2026-10-01T10:00:00
log orphan 'working: drafting'
meta old office=scout session=s-bran 'target=w4|w4:p1' dispatched=2026-09-01T10:00:00 tornDown=2026-09-02T10:00:00
log old 'done: finished'
meta briefed office=scout session=s-bran
meta silent office=warden session=s-ald dispatched=2026-10-01T10:00:00

echo "--- 1. the golden document ---"
out=$(L 2>"$SCRATCH/err"); rc=$?
eq  "1 exit 0"                                              "$rc" 0
eq  "1 nothing on stderr"                                   "$(cat "$SCRATCH/err")" ''
GOLD='{"version":1,"reeves":[{"name":"Aldric","session":{"backend":"hall","name":"default","pane_id":"w1:p1"},"live":true},{"name":"Bran","session":{"backend":"herdr","name":null,"pane_id":"w4:p2"},"live":true},{"name":"Cedric","session":{"backend":"hall","name":"default","pane_id":"w2:p1"},"live":false}],"errands":[{"id":"fix-auth","office":"mason","owner_reeve":"Aldric","hand_state":"needs-decision","question":"Which base?","open":1,"waiting":false,"idle":false,"wedged":false,"since":{"waiting":null,"idle":null,"wedged":null},"session":{"backend":"hall","name":"default","pane_id":"w1:p3"},"work":null},{"id":"orphan","office":"scribe","owner_reeve":"Cedric","hand_state":"working","question":null,"open":0,"waiting":false,"idle":false,"wedged":false,"since":{"waiting":null,"idle":null,"wedged":null},"session":{"backend":"hall","name":"default","pane_id":"w2:p5"},"work":null},{"id":"scout-x","office":"scout","owner_reeve":"Bran","hand_state":"done","question":null,"open":0,"waiting":false,"idle":false,"wedged":false,"since":{"waiting":null,"idle":null,"wedged":null},"session":{"backend":"herdr","name":null,"pane_id":"w4:p7"},"work":null},{"id":"silent","office":"warden","owner_reeve":"Aldric","hand_state":"absent","question":null,"open":0,"waiting":false,"idle":false,"wedged":false,"since":{"waiting":null,"idle":null,"wedged":null},"session":{"backend":"herdr","name":null,"pane_id":null},"work":null}]}'
eq  "1 exactly the document"                                "$out" "$GOLD"
if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$out" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; rc=$?
  eq  "1 which parses as JSON"                              "$rc" 0
else
  echo "skip  1 JSON parse: no python3"
fi

echo "--- 2. escaping ---"
log fix-auth 'working: reading' "$(printf 'needs-decision [key=q]: Say "yes" or \\no\\?\there%s%s%s' $'\001' $'\033' $'\037')"
out=$(L)
has "2 quotes, backslash, tab and control characters escaped" "$out" '"question":"Say \"yes\" or \\no\\?\there\u0001\u001b\u001f"'
if command -v python3 >/dev/null 2>&1; then
  q=$(printf '%s' "$out" | python3 -c 'import json,sys; print(repr([e["question"] for e in json.load(sys.stdin)["errands"] if e["id"]=="fix-auth"][0]))')
  eq  "2 and reads back as the question asked"              "$q" "'Say \"yes\" or \\\\no\\\\?\\there\\x01\\x1b\\x1f'"
fi
log fix-auth 'working: reading' 'needs-decision [key=a]: first?' 'needs-decision [key=b]: second?'
out=$(L)
has "2 the newest open question, with the count"            "$out" '"question":"second?","open":2'
log fix-auth 'working: reading' 'needs-decision [key=a]: first?' 'needs-decision [key=b]: second?' 'resolved [key=b]: ok'
has "2 one answered gives the one still open"               "$(L)" '"question":"first?","open":1'
log fix-auth 'working: 2026-10-01T10:00:00Z reading' 'needs-decision [key=base]: 2026-10-01T10:05:00Z Which base?'

echo "--- 3. which errands ---"
out=$(L)
nas "3 a torn down errand is out"                           "$out" '"id":"old"'
nas "3 one never dispatched is out"                         "$out" '"id":"briefed"'
has "3 one done but not cleaned up is in"                   "$out" '"id":"scout-x","office":"scout","owner_reeve":"Bran","hand_state":"done"'
has "3 one dispatched with no target yet is in, no pane"    "$out" '"id":"silent"'
has "3 no backend reads herdr, no place is null"            "$out" '"session":{"backend":"herdr","name":null,"pane_id":"w4:p7"}'
meta dup office=scout session=s-bran 'target=w4|w4:p8' dispatched=x tornDown= office=other
has "3 a key's first line wins, an empty tornDown is not one" "$(L)" '"id":"dup","office":"scout"'
rm -f "$H/state/dup.meta"

echo "--- 4. which reeves ---"
out=$(L)
has "4 a live reeve"                                        "$out" '{"name":"Aldric","session":{"backend":"hall","name":"default","pane_id":"w1:p1"},"live":true}'
has "4 a gone one that owns an errand in flight"            "$out" '"name":"Cedric"'
nas "4 not a gone one that owns nothing"                    "$out" '"name":"Osric"'
nas "4 nor a session with no name"                          "$out" 's-anon'
session s-ald2 Aldric $((NOW - 10)) 'w9:p9@/run/hall.sock' 'hall dev'
has "4 one row per name: the newest live one"               "$(L)" '{"name":"Aldric","session":{"backend":"hall","name":"default","pane_id":"w1:p1"},"live":true}'
eq  "4 and only one"                                        "$(L | grep -o '"name":"Aldric"' | wc -l | tr -d ' ')" 1
printf '%s\n' "$((NOW - 9000))" > "$H/state/sessions/s-ald/seen"
has "4 a live one over a gone one, whatever is newer"       "$(L)" '{"name":"Aldric","session":{"backend":"hall","name":"dev","pane_id":"w9:p9"},"live":true}'
printf '%s\n' "$NOW" > "$H/state/sessions/s-ald/seen"
rm -rf "$H/state/sessions/s-ald2"
printf 'hand\n' > "$H/state/sessions/s-bran/successor"
session hand - $NOW
backdate "$H/state/sessions/s-bran/successor" 0
has "4 a session another took over from is not live"        "$(L)" '"pane_id":"w4:p2"},"live":false'
rm -f "$H/state/sessions/s-bran/successor"
printf '900\n' > "$H/config/session-stale"
printf '%s\n' "$((NOW - 1000))" > "$H/state/sessions/s-bran/seen"
has "4 session-stale from config"                           "$(L)" '"pane_id":"w4:p2"},"live":false'
printf '2000\n' > "$H/config/session-stale"
has "4 every word of it"                                    "$(L)" '"pane_id":"w4:p2"},"live":true'
rm -f "$H/config/session-stale"; printf '%s\n' "$NOW" > "$H/state/sessions/s-bran/seen"

echo "--- 5. waiting, idle and wedged ---"
# The owner's watch: a live marker, this process, refreshed now on the real
# clock, which is the one marker_alive reads.
watch_on()  { printf '%s %s 15\n' "$$" "$(date +%s)" > "$H/state/.sentry.watch-s-ald"; }
watch_off() { rm -f "$H/state/.sentry.watch-s-ald"; }
flags() { L | grep -o '"id":"w-1"[^}]*' | grep -o '"waiting":[a-z]*,"idle":[a-z]*,"wedged":[a-z]*,"since"' | sed 's/,"since"$//'; }
# since <id>   that errand's since object, its three values as `w i d`
since() { L | grep -o "\"id\":\"$1\"[^}]*}" | sed -n 's/.*"since":{"waiting":\([^,]*\),"idle":\([^,]*\),"wedged":\([^}]*\)}.*/\1 \2 \3/p'; }
lib() { bash -c '. "$1/bin/reeve-lib.sh"; shift; "$@"' _ "$ROOT" "$@"; }
meta w-1 office=mason reeve=Aldric session=s-ald backend=hall place=default 'target=w1|w1:p8|w1:t8' dispatched=x
log w-1 'working: one' 'working: two'
backdate "$H/errands/w-1/status" 20000
watch_on
eq  "5 no latch: nothing"                                   "$(flags)" '"waiting":false,"idle":false,"wedged":false'
eq  "5 every flag false: every since null"                  "$(since w-1)" 'null null null'

printf '%s no\n' "$((NOW - 89))" > "$H/state/.attn-w-1"
eq  "5 waiting, one second inside the dwell: not yet"       "$(flags)" '"waiting":false,"idle":false,"wedged":false'
eq  "5 a latch whose flag is false: since still null"       "$(since w-1)" 'null null null'
printf '%s no\n' "$((NOW - 90))" > "$H/state/.attn-w-1"
eq  "5 waiting at the dwell, the moment the sentry wakes"   "$(flags)" '"waiting":true,"idle":false,"wedged":false'
eq  "5 its since: the latch's first field"                  "$(since w-1)" "$((NOW - 90)) null null"
printf '%s yes 2\n' "$((NOW - 900))" > "$H/state/.attn-w-1"
eq  "5 and while the dialog stands after it woke"           "$(flags)" '"waiting":true,"idle":false,"wedged":false'
eq  "5 since the latch's start, not when it woke"           "$(since w-1)" "$((NOW - 900)) null null"
watch_off
eq  "5 no watch running: every flag false, the latch frozen" "$(flags)" '"waiting":false,"idle":false,"wedged":false'
eq  "5 and every since null"                                "$(since w-1)" 'null null null'
printf '%s 1 15\n' "$$" "$(( $(date +%s) - 600 ))" > "$H/state/.sentry.watch-s-ald"
eq  "5 a watch marker gone stale is no watch"               "$(flags)" '"waiting":false,"idle":false,"wedged":false'
watch_on
rm -f "$H/state/.attn-w-1"

mark=$(lib stale_mark w-1)
printf '%s %s no\n' "$((NOW - 89))" "$mark" > "$H/state/.stale-w-1"
eq  "5 idle, one second inside the dwell: not yet"          "$(flags)" '"waiting":false,"idle":false,"wedged":false'
printf '%s %s yes\n' "$((NOW - 90))" "$mark" > "$H/state/.stale-w-1"
eq  "5 idle at the dwell"                                   "$(flags)" '"waiting":false,"idle":true,"wedged":false'
eq  "5 its since: the idle latch's first field"             "$(since w-1)" "null $((NOW - 90)) null"
printf '%s\n' "$((NOW - 10))" > "$H/state/.steered-w-1"
eq  "5 a steer since the latch started voids it"            "$(flags)" '"waiting":false,"idle":false,"wedged":false'
eq  "5 and its since"                                       "$(since w-1)" 'null null null'
rm -f "$H/state/.steered-w-1"
printf 'working: three\n' >> "$H/errands/w-1/status"; backdate "$H/errands/w-1/status" 20000
eq  "5 a line since voids it too: a new silence"            "$(flags)" '"waiting":false,"idle":false,"wedged":false'
rm -f "$H/state/.stale-w-1"

printf '100\n' > "$H/config/hand-wedged"
mark=$(lib stale_mark w-1)
printf '%s %s 123-45 no\n' "$((NOW - 99))" "$mark" > "$H/state/.wedged-w-1"
eq  "5 wedged, one second inside the window: not yet"       "$(flags)" '"waiting":false,"idle":false,"wedged":false'
printf '%s %s 123-45 yes\n' "$((NOW - 100))" "$mark" > "$H/state/.wedged-w-1"
eq  "5 wedged at the window"                                "$(flags)" '"waiting":false,"idle":false,"wedged":true'
eq  "5 its since: the wedged latch's first field"           "$(since w-1)" "null null $((NOW - 100))"
printf '%s yes 1\n' "$((NOW - 300))" > "$H/state/.attn-w-1"
printf '%s %s yes\n' "$((NOW - 200))" "$mark" > "$H/state/.stale-w-1"
eq  "5 all three up: each its own latch's since"           "$(since w-1)" "$((NOW - 300)) $((NOW - 200)) $((NOW - 100))"
rm -f "$H/state/.attn-w-1" "$H/state/.stale-w-1"
backdate "$H/errands/w-1/status" 99
eq  "5 not while the status file spoke inside the window"   "$(flags)" '"waiting":false,"idle":false,"wedged":false'
backdate "$H/errands/w-1/status" 20000
printf '0\n' > "$H/config/hand-wedged"
eq  "5 not with the check turned off"                       "$(flags)" '"waiting":false,"idle":false,"wedged":false'
printf '100\n' > "$H/config/hand-wedged"
printf '%s %s 123-45 yes\n' "$((NOW - 100))" "$mark" > "$H/state/.attn-w-1"
printf '%s %s yes\n' "$((NOW - 100))" "$mark" > "$H/state/.stale-w-1"
log w-1 'working: one' 'needs-decision [key=x]: asked'
eq  "5 a hand that is not working has no flag at all"       "$(flags)" '"waiting":false,"idle":false,"wedged":false'
eq  "5 nor any since"                                       "$(since w-1)" 'null null null'
rm -f "$H/state/.attn-w-1" "$H/state/.stale-w-1" "$H/state/.wedged-w-1" "$H/config/hand-wedged"
log w-1 'working: one'

echo "--- 6. it writes nothing and calls no backend ---"
# Every path and every file's contents, before and after, and nothing newer
# than a mark set after every mtime in the home was put in the past.
snap() { (cd "$H" && find . | sort; find . -type f -exec cksum {} + | sort); }
# A wake waiting in the spool of the session it runs as, which reeve-status
# would deliver, and a heartbeat old enough that any touch would show.
REEVE_SESSION=s-ald lib wake_leave s-ald 'signal: w-1 is done - x' w-1 1
printf '%s\n' "$((NOW - 100))" > "$H/state/sessions/s-ald/seen"
find "$H" -exec touch -h -t 202001010000 {} +
touch -t 202001010001 "$SCRATCH/mark"
before=$(snap); : > "$CALLS"
L >/dev/null 2>&1
L --home "$H" >/dev/null 2>&1
eq  "6 the home is byte for byte the same"                  "$(snap)" "$before"
CLAUDE_CODE_SESSION_ID=s-ald L >/dev/null 2>&1
REEVE_SESSION=s-ald L >/dev/null 2>&1
REEVE_SESSION=s-ald CLAUDE_CODE_SESSION_ID=s-ald HALL_ENV=1 HALL_PANE_ID=w5:p5 HALL_SOCKET_PATH=/s \
  HERDR_PANE_ID=w5:p5 HERDR_SOCKET_PATH=/s L >/dev/null 2>&1
eq  "6 and so as a session: no heartbeat, pane or wake taken" "$(snap)" "$before"
eq  "6 nothing in it written at all"                        "$(find "$H" -newer "$SCRATCH/mark")" ''
has "6 the wake is still waiting"                           "$(ls "$H/state/sessions/s-ald/wake")" "."
eq  "6 no backend sourced, no herdr or hall run"            "$(cat "$CALLS")" ''
printf '%s\n' "$NOW" > "$H/state/sessions/s-ald/seen"

echo "--- 7. which home, and when it cannot be read ---"
H2="$SCRATCH/other"; mkdir -p "$H2/state"
eq  "7 --home over REEVE_HOME"                              "$(L --home "$H2")" '{"version":1,"reeves":[],"errands":[]}'
eq  "7 --home= the same"                                    "$(L --home="$H2")" '{"version":1,"reeves":[],"errands":[]}'
eq  "7 REEVE_HOME when no --home"                           "$(REEVE_HOME="$H2" L)" '{"version":1,"reeves":[],"errands":[]}'
eq  "7 ~/.reeve when neither"                               "$(env -u REEVE_HOME HOME="$SCRATCH/fakehome" bash -c 'mkdir -p "$HOME/.reeve"; "$1/bin/reeve-listing"' _ "$ROOT")" '{"version":1,"reeves":[],"errands":[]}'
mkdir -p "$SCRATCH/fresh"
eq  "7 a home with no state yet is empty, not an error"     "$(L --home "$SCRATCH/fresh" 2>&1; echo "rc=$?")" '{"version":1,"reeves":[],"errands":[]}
rc=0'
out=$(L --home "$SCRATCH/nowhere" 2>"$SCRATCH/err"); rc=$?
eq  "7 a home that is not there: exit 1"                    "$rc" 1
eq  "7 nothing on stdout"                                   "$out" ''
eq  "7 one line on stderr"                                  "$(wc -l < "$SCRATCH/err" | tr -d ' ')" 1
has "7 naming it"                                           "$(cat "$SCRATCH/err")" "cannot read the home at $SCRATCH/nowhere"
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$H2/state"
  out=$(L --home "$H2" 2>"$SCRATCH/err"); rc=$?
  chmod 755 "$H2/state"
  eq  "7 a state folder it cannot read: exit 1, one line"   "$rc:$(wc -l < "$SCRATCH/err" | tr -d ' ')" "1:1"
  chmod 000 "$H/state/fix-auth.meta"
  out=$(L 2>"$SCRATCH/err"); rc=$?
  chmod 644 "$H/state/fix-auth.meta"
  eq  "7 one record it cannot read: still exit 0, quietly"  "$rc:$(cat "$SCRATCH/err")" "0:"
  has "7 and the rest still listed"                         "$out" '"id":"orphan"'
  nas "7 the record itself left out"                        "$out" '"id":"fix-auth"'
  chmod 000 "$H/errands/fix-auth/status"
  out=$(L 2>"$SCRATCH/err"); rc=$?
  chmod 644 "$H/errands/fix-auth/status"
  has "7 a status it cannot read: that errand unknown"      "$rc:$out" '"id":"fix-auth","office":"mason","owner_reeve":"Aldric","hand_state":"unknown"'
fi
help=$(L --help | tr -s ' \n' '  ')
has "7 the help says a status it cannot read shows unknown" "$help" 'whose status cannot be read shows hand_state "unknown"'
has "7 and that a record it cannot read is left out"        "$help" 'a record that cannot be read is left out'
out=$(L --bogus 2>&1); rc=$?
eq  "7 an unknown argument is refused"                      "$rc" 2

echo "--- 8. owner_reeve: the owning session's name now ---"
# The liege's rename rewrites the session's name and no errand record, so the
# name the brief recorded goes stale while the reeve row shows the new one.
printf 'Bertram\n' > "$H/state/sessions/s-ald/name"
out=$(L)
has "8 renamed after dispatch: the hand's owner is the new name" "$out" '"id":"fix-auth","office":"mason","owner_reeve":"Bertram"'
has "8 and so is the reeve row it nests under"              "$out" '{"name":"Bertram","session":{"backend":"hall","name":"default","pane_id":"w1:p1"}'
nas "8 the old name nowhere"                                "$out" '"Aldric"'
printf 'Aldric\n' > "$H/state/sessions/s-ald/name"
meta lost office=scout reeve=Dunstan session=s-vanished 'target=w3|w3:p1' dispatched=x
has "8 an owning session that is gone: the recorded name"   "$(L)" '"id":"lost","office":"scout","owner_reeve":"Dunstan"'
session s-noname - $NOW
meta lost office=scout reeve=Dunstan session=s-noname 'target=w3|w3:p1' dispatched=x
has "8 one with no valid name: the recorded name"           "$(L)" '"id":"lost","office":"scout","owner_reeve":"Dunstan"'
meta lost office=scout session=s-vanished 'target=w3|w3:p1' dispatched=x
has "8 neither: null"                                       "$(L)" '"id":"lost","office":"scout","owner_reeve":null'
rm -f "$H/state/lost.meta"; rm -rf "$H/state/sessions/s-noname"

echo "--- 9. bytes that are not UTF-8 ---"
# One bad byte in any field would make the whole document unreadable to a
# strict parser, every second, until that errand is cleaned up.
log fix-auth 'working: reading' "$(printf 'needs-decision [key=q]: caf\303\251 x \303 y \377 \364\220\200\200 \370 \355\240\200 \300\200 z')"
out=$(L 2>"$SCRATCH/err"); rc=$?
eq  "9 still exit 0, quietly"                               "$rc:$(cat "$SCRATCH/err")" "0:"
if command -v python3 >/dev/null 2>&1; then
  q=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.loads(sys.stdin.buffer.read().decode("utf-8")); print(len(d["errands"]), [e["question"] for e in d["errands"] if e["id"]=="fix-auth"][0])' 2>&1)
  has "9 the document is valid UTF-8 and JSON, every errand in it" "$q" '5 caf'
  has "9 the valid character kept"                          "$q" "$(printf 'caf\303\251 x')"
  nas "9 the bad bytes gone"                                "$q" "$(printf '\377')"
  NOICONV="$SCRATCH/noiconv"; mkdir -p "$NOICONV"
  printf '#!/bin/sh\nexit 127\n' > "$NOICONV/iconv"; chmod +x "$NOICONV/iconv"
  q=$(PATH="$NOICONV:$PATH" L | python3 -c 'import json,sys; d=json.loads(sys.stdin.buffer.read().decode("utf-8")); print([e["question"] for e in d["errands"] if e["id"]=="fix-auth"][0])' 2>&1)
  has "9 with no iconv: still JSON, each byte past ASCII a ?" "$q" 'caf?? x ? y'
else
  echo "skip  9 JSON parse: no python3"
fi
log fix-auth 'working: 2026-10-01T10:00:00Z reading' 'needs-decision [key=base]: 2026-10-01T10:05:00Z Which base?'

echo "--- 10. since across a watch that stops and starts again ---"
# The real sentry, over a stub backend, in a home of its own. A watch that wakes
# exits, so the listing drops every flag until a watch runs again, and the one
# started again over the same silence raises it again. A reader that rings once
# per since rings once only if that second rise carries the first one's since.
H3="$SCRATCH/watched"
mkdir -p "$H3/state/sessions/s-w" "$H3/errands/r-1" "$H3/config"
printf 'Wynn\n' > "$H3/state/sessions/s-w/name"; printf '%s\n' "$NOW" > "$H3/state/sessions/s-w/seen"
printf '%s\n' office=mason reeve=Wynn session=s-w backend=stub 'target=s|s:p1' dispatched=x > "$H3/state/r-1.meta"
export STUB_ATTN="$SCRATCH/stub-attn" STUB_PANE="$SCRATCH/stub-pane"
cat > "$REEVE_ROOT/backends/stub.sh" <<'STUB'
reeve_backend_stub_available()        { return 0; }
reeve_backend_stub_describe()         { echo stub; }
reeve_backend_stub_agent_state()      { echo alive; }
reeve_backend_stub_attention_state()  { cat "$STUB_ATTN"; }
reeve_backend_stub_capture()          { cat "$STUB_PANE"; }
reeve_backend_stub_wait_change()      { return 2; }
reeve_backend_stub_kill()             { :; }
reeve_backend_stub_send_text_submit() { :; }
STUB
ST3="$H3/errands/r-1/status"
# speak <line>   the hand says one more line, read by the watch as progress, and
# falls silent again long past every threshold
speak() {
  printf '%s\n' "$1" >> "$ST3"
  wc -l < "$ST3" | tr -d ' ' > "$H3/state/.cursor-r-1"
  backdate "$ST3" 20000
}
# watch <seconds past NOW>   one pass of the owner's watch at that time
watch() {
  OUT=$(REEVE_HOME="$H3" REEVE_SESSION=s-w REEVE_ATTN_NOW=$((NOW + $1)) \
        "$ROOT/bin/reeve-sentry" --once --no-reap 2>&1); RC=$?
}
# at <seconds past NOW>   the listing's since for r-1 at that time, with the
# owner's watch running, or with none as `at <s> off`
at() {
  if [ "${2:-}" = off ]; then rm -f "$H3/state/.sentry.watch-s-w"
  else printf '%s %s 15\n' "$$" "$(date +%s)" > "$H3/state/.sentry.watch-s-w"; fi
  REEVE_ATTN_NOW=$((NOW + $1)) "$ROOT/bin/reeve-listing" --home "$H3" \
    | sed -n 's/.*"since":{"waiting":\([^,]*\),"idle":\([^,]*\),"wedged":\([^}]*\)}.*/\1 \2 \3/p'
  rm -f "$H3/state/.sentry.watch-s-w"
}
: > "$ST3"; speak 'working: one'
printf 'frame one\n' > "$STUB_PANE"

# idle
printf 'settled\n' > "$STUB_ATTN"
watch 0;   eq "10 idle: the first look starts the latch, no wake"   "$RC" 4
watch 90;  has "10 idle: the watch wakes at the dwell"             "$OUT" 'idle: r-1'
eq  "10 idle: the watch gone, since null"                    "$(at 90 off)" 'null null null'
eq  "10 idle: since the latch's start"                       "$(at 90)" "null $NOW null"
watch 200; eq "10 idle: a watch started again does not wake again" "$RC" 4
eq  "10 idle: and since is the same over the same silence"   "$(at 200)" "null $NOW null"
speak 'working: two'
watch 300; watch 390; has "10 idle: a new silence wakes again"    "$OUT" 'idle: r-1'
eq  "10 idle: with a new since"                              "$(at 390)" "null $((NOW + 300)) null"

# wedged
printf 'working\n' > "$STUB_ATTN"; printf '100\n' > "$H3/config/hand-wedged"
watch 1000; eq "10 wedged: the first look starts the latch"        "$RC" 4
watch 1100; has "10 wedged: the watch wakes at the window"         "$OUT" 'wedged: r-1'
eq  "10 wedged: the watch gone, since null"                  "$(at 1100 off)" 'null null null'
eq  "10 wedged: since the latch's start"                     "$(at 1100)" "null null $((NOW + 1000))"
watch 1200; eq "10 wedged: a watch started again does not wake again" "$RC" 4
eq  "10 wedged: and since is the same over the same screen"  "$(at 1200)" "null null $((NOW + 1000))"
printf 'frame two\n' > "$STUB_PANE"
watch 1300; watch 1400; has "10 wedged: a screen that moved wakes again" "$OUT" 'wedged: r-1'
eq  "10 wedged: with a new since"                            "$(at 1400)" "null null $((NOW + 1300))"
rm -f "$H3/config/hand-wedged"

# waiting
printf 'waiting\n' > "$STUB_ATTN"
watch 2000; eq "10 waiting: the first look starts the latch"       "$RC" 4
watch 2090; has "10 waiting: the watch wakes at the dwell"         "$OUT" 'r-1 is waiting'
eq  "10 waiting: the watch gone, since null"                 "$(at 2090 off)" 'null null null'
eq  "10 waiting: since the latch's start"                    "$(at 2090)" "$((NOW + 2000)) null null"
watch 2200; eq "10 waiting: a watch started again does not wake again" "$RC" 4
eq  "10 waiting: and since is the same over the same dialog" "$(at 2200)" "$((NOW + 2000)) null null"
printf 'working\n' > "$STUB_ATTN"; watch 2300
printf 'waiting\n' > "$STUB_ATTN"; watch 2400; watch 2490
has "10 waiting: a new dialog wakes again"                   "$OUT" 'r-1 is waiting'
eq  "10 waiting: with a new since"                           "$(at 2490)" "$((NOW + 2400)) null null"

echo "--- 11. a quiet reeve, listed while the gauge runs (existing behavior) ---"
# Pins behavior that predates the refreshInterval change and passes without
# it: the documented gauge writes a fresh `seen`, and the listing keeps a
# reeve with no errand in flight live for session-stale after that write and
# no longer. That is the pairing reeve-doctor's refreshInterval advice relies
# on, so a change to either side that broke it fails here. It does not test
# the timer itself, which is Claude Code's and outside this repository: the
# gauge is run by hand, as a timer would run it while the session sits idle.
# The doctor's check is covered by tests/doctor-heartbeat.test.bash.
GAUGE=$(awk '/^if \[ -n "\$ctx_pct" \]/ { on = 1 } on { print } on && /^fi$/ { exit }' \
          "$ROOT/docs/context-and-handoff.md")
if [ -z "$GAUGE" ]; then
  bad "11 the gauge found in docs/context-and-handoff.md"
elif ! command -v jq >/dev/null 2>&1; then
  echo "skip  11: no jq, which the gauge reads its input with"
else
  H4="$SCRATCH/quiet"; mkdir -p "$H4/state/sessions/s-h" "$H4/config"
  printf 'Hugh\n' > "$H4/state/sessions/s-h/name"
  ROW='{"name":"Hugh","session":{"backend":"herdr","name":null,"pane_id":null},"live":true}'
  # tick   one run of the gauge for session s-h, as the statusline runs it
  tick() { env -u REEVE_NOW REEVE_HOME="$H4" input='{"session_id":"s-h"}' ctx_pct=12 bash -c "$GAUGE"; }
  seen4() { tr -dc '0-9' < "$H4/state/sessions/s-h/seen"; }
  # LQ <epoch>   the listing of that home at that time
  LQ() { REEVE_NOW=$1 "$ROOT/bin/reeve-listing" --home "$H4"; }
  real=$(date +%s)
  # Its last turn an hour ago: the statusline ran then, and with no timer not since.
  printf '%s\n' "$((real - 3600))" > "$H4/state/sessions/s-h/seen"
  nas "11 no timer: a reeve quiet an hour, no errand, drops out" "$(LQ "$real")" '"name":"Hugh"'
  tick; t=$(seen4)
  if [ -n "$t" ] && [ $(( $(date +%s) - t )) -le 5 ]; then ok "11 the timer's run writes a fresh seen"
  else bad "11 the timer's run writes a fresh seen" "seen [$t]"; fi
  has "11 so the same quiet reeve, its session open, is listed live" "$(LQ "$t")" "$ROW"
  has "11 and still at session-stale after the last run"      "$(LQ $((t + 900)))" "$ROW"
  nas "11 its session ended, no run since: gone past session-stale" "$(LQ $((t + 901)))" '"name":"Hugh"'
  printf '1200\n' > "$H4/config/session-stale"
  has "11 session-stale from config, unchanged"               "$(LQ $((t + 1200)))" "$ROW"
  nas "11 and past it, gone"                                  "$(LQ $((t + 1201)))" '"name":"Hugh"'
fi

echo "--- 12. work: the copy and branch each errand holds ---"
H5="$SCRATCH/home5"; mkdir -p "$H5/state/sessions" "$H5/errands"
R="$SCRATCH/repo5"; WTS="$SCRATCH/repo5.worktrees"
G() { git -C "$R" -c user.email=r@invalid -c user.name=r -c commit.gpgsign=false "$@"; }
git init -q -b main "$R" 2>/dev/null || { git init -q "$R" && git -C "$R" symbolic-ref HEAD refs/heads/main; }
G commit -q --allow-empty -m init
G branch feat/open-w main
G worktree add -q "$WTS/mason-open-w" feat/open-w
git -C "$WTS/mason-open-w" -c user.email=r@invalid -c user.name=r -c commit.gpgsign=false \
  commit -q --allow-empty -m 'open work'
for b in feat/done-unl fix/failed-unl; do
  G checkout -q -b "$b" main && G commit -q --allow-empty -m "$b"
done
G checkout -q main
G branch feat/done-landed main
G branch feat/landed-pane main
mkdir -p "$H5/state/sessions/s-a" "$H5/state/sessions/s-lone"
printf 'Aldric\n' > "$H5/state/sessions/s-a/name";  printf '%s\n' "$NOW" > "$H5/state/sessions/s-a/seen"
printf 'Lonny\n'  > "$H5/state/sessions/s-lone/name"; printf '%s\n' "$((NOW - 9000))" > "$H5/state/sessions/s-lone/seen"
# m5 <id> <lines...>   a record under $H5; l5 <id> <lines...> its status
m5() { local id=$1; shift; printf '%s\n' "$@" > "$H5/state/$id.meta"; }
l5() { local id=$1; shift; mkdir -p "$H5/errands/$id"; printf '%s\n' "$@" > "$H5/errands/$id/status"; }
# wk <id> <branch>   a mason's work keys, its copy where dispatch puts it
wk() { printf '%s\n' "repo=$R" "worktree=$WTS/mason-$1" "branch=$2" base=main; }

m5 open-w office=mason session=s-a 'target=w1|w1:p3' dispatched=x $(wk open-w feat/open-w)
l5 open-w 'working: building'
m5 done-unl office=mason session=s-a target= dispatched=x $(wk done-unl feat/done-unl)
l5 done-unl 'working: x' 'done: committed'
m5 failed-unl office=mason session=s-a target= dispatched=x $(wk failed-unl fix/failed-unl)
l5 failed-unl 'working: x' 'failed: tests red'
m5 done-landed office=mason session=s-lone target= dispatched=x $(wk done-landed feat/done-landed)
l5 done-landed 'working: x' 'done: landed'
m5 landed-pane office=mason session=s-a 'target=w1|w1:p9' dispatched=x $(wk landed-pane feat/landed-pane)
l5 landed-pane 'working: x' 'done: landed'
m5 done-dropped office=mason session=s-a target= dispatched=x $(wk done-dropped feat/done-dropped) \
   branchDropped=2026-10-01T10:00:00
l5 done-dropped 'working: x' 'done: landed'
m5 done-diverge office=mason session=s-a target= dispatched=x $(wk done-diverge feat/done-landed)
l5 done-diverge 'working: x' 'needs-decision [key=k]: which?' 'done: anyway'
m5 stew office=steward session=s-a 'target=w1|w1:p4' dispatched=x "repo=$R" worktree= branch= base=main
l5 stew 'working: tidying'
m5 nothing office=mason session=s-a 'target=w1|w1:p5' dispatched=x $(wk nothing feat/nothing)
l5 nothing 'working: starting'
m5 never office=mason session=s-a $(wk never feat/open-w)
m5 legacy office=scout session=s-a 'target=w1|w1:p6' dispatched=x
l5 legacy 'working: reading'

snapr() { (cd "$R" && find . | sort; find . -type f -exec cksum {} + | sort); }
before=$(snapr)
out=$("$ROOT/bin/reeve-listing" --home "$H5" 2>"$SCRATCH/err5"); rc=$?
eq  "12 exit 0, nothing on stderr"                          "$rc $(cat "$SCRATCH/err5")" '0 '
eq  "12 the repository is byte for byte the same"            "$(snapr)" "$before"
# w5 <id>   that errand's work value, as the document has it
w5() { printf '%s' "$out" | grep -o "\"id\":\"$1\".*" | sed 's/},{"id":.*//' | grep -o '"work":.*' | sed 's/}\]}$//'; }
eq  "12 an open errand: repo, copy, branch, base, not landed" "$(w5 open-w)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":\"$WTS/mason-open-w\",\"branch\":\"feat/open-w\",\"base\":\"main\",\"landed\":false}"
eq  "12 finished, unlanded, freed: kept, copy gone reads null" "$(w5 done-unl)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/done-unl\",\"base\":\"main\",\"landed\":false}"
has "12 failed and unlanded is kept as well"                 "$out" '"id":"failed-unl","office":"mason","owner_reeve":"Aldric","hand_state":"failed"'
nas "12 finished, landed, freed: out"                        "$out" '"id":"done-landed"'
nas "12 finished, branch dropped, freed: out"                "$out" '"id":"done-dropped"'
nas "12 and a gone reeve owning only that is not listed"     "$out" '"name":"Lonny"'
eq  "12 finished and landed, its pane still open: kept, landed" "$(w5 landed-pane)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/landed-pane\",\"base\":\"main\",\"landed\":true}"
has "12 landed with a question open stays: a divergence"     "$out" '"id":"done-diverge"'
eq  "12 a steward: null work"                                "$(w5 stew)" '"work":null'
eq  "12 a copy never made and no branch: null work"          "$(w5 nothing)" '"work":null'
eq  "12 a record naming no repo: null work"                  "$(w5 legacy)" '"work":null'
nas "12 one never dispatched is still out"                   "$out" '"id":"never"'
if command -v python3 >/dev/null 2>&1; then
  v=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(sorted(e["id"] for e in d["errands"]), [e["work"]["landed"] for e in d["errands"] if e["id"]=="failed-unl"])')
  eq  "12 parses, exactly these errands"                     "$v" "['done-diverge', 'done-unl', 'failed-unl', 'landed-pane', 'legacy', 'nothing', 'open-w', 'stew'] [False]"
fi
# A second base in the same repository: answered on its own, not main's. And
# a base that does not exist merges nothing.
G branch rel feat/done-unl
m5 on-rel office=mason session=s-a 'target=w1|w1:p7' dispatched=x "repo=$R" worktree= \
   branch=feat/done-unl base=rel
m5 no-base office=mason session=s-a 'target=w1|w1:p8' dispatched=x "repo=$R" worktree= \
   branch=feat/done-unl base=gone
m5 no-base-main office=mason session=s-a 'target=w1|w1:p2' dispatched=x "repo=$R" worktree= \
   branch=feat/landed-pane base=gone
l5 on-rel 'working: x'; l5 no-base 'working: x'; l5 no-base-main 'working: x'
out=$("$ROOT/bin/reeve-listing" --home "$H5")
eq  "12 the same branch, landed on its own base"             "$(w5 on-rel)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/done-unl\",\"base\":\"rel\",\"landed\":true}"
has "12 and still unlanded on main for its other errand"     "$(w5 done-unl)" '"landed":false'
eq  "12 a base that does not exist: shown, not landed"       "$(w5 no-base)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/done-unl\",\"base\":\"gone\",\"landed\":false}"
eq  "12 a base that does not exist, the branch on the default: landed, as teardown reads it" \
    "$(w5 no-base-main)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/landed-pane\",\"base\":\"gone\",\"landed\":true}"
rm -f "$H5/state/on-rel.meta" "$H5/state/no-base.meta" "$H5/state/no-base-main.meta"
G worktree remove "$WTS/mason-open-w"
out=$("$ROOT/bin/reeve-listing" --home "$H5")
eq  "12 a copy removed reads null, the branch still shown"   "$(w5 open-w)" \
    "\"work\":{\"repo\":\"$R\",\"copy\":null,\"branch\":\"feat/open-w\",\"base\":\"main\",\"landed\":false}"

echo "--- 13. landed where teardown reads it landed, and a copy never hidden ---"
H6="$SCRATCH/home6"; mkdir -p "$H6/state/sessions/s-a" "$H6/errands"
printf 'Aldric\n' > "$H6/state/sessions/s-a/name"; printf '%s\n' "$NOW" > "$H6/state/sessions/s-a/seen"
R6="$SCRATCH/repo6"; W6="$SCRATCH/repo6.worktrees"
G6() { git -C "$R6" -c user.email=r@invalid -c user.name=r -c commit.gpgsign=false "$@"; }
git init -q -b main "$R6" 2>/dev/null || { git init -q "$R6" && git -C "$R6" symbolic-ref HEAD refs/heads/main; }
G6 commit -q --allow-empty -m init
G6 branch dev main
# born <branch>   the record's branchMade=, as dispatch writes it: the ref's birth
born() { printf 'branchMade=%s 0' "$(G6 rev-parse "refs/heads/$1")"; }
# m6 <id> <lines...>, l6 <id> <lines...>   a record and its status under $H6
m6() { local id=$1; shift; printf '%s\n' "$@" > "$H6/state/$id.meta"; }
l6() { local id=$1; shift; mkdir -p "$H6/errands/$id"; printf '%s\n' "$@" > "$H6/errands/$id/status"; }
w6() { printf '%s' "$out" | grep -o "\"id\":\"$1\".*" | sed 's/},{"id":.*//' | grep -o '"work":.*' | sed 's/}\]}$//'; }
# (a) a mend chain: fix/mend-a stacked on feat/a, its tip fast-forwarded onto main
G6 branch feat/a main; a_born=$(born feat/a)
G6 checkout -q feat/a && G6 commit -q --allow-empty -m a
G6 branch fix/mend-a feat/a; ma_born=$(born fix/mend-a)
G6 checkout -q fix/mend-a && G6 commit -q --allow-empty -m mend
G6 checkout -q main && G6 merge -q --ff-only fix/mend-a
m6 a office=mason session=s-a 'target=w1|w1:p1' dispatched=x "repo=$R6" "worktree=$W6/mason-a" \
   branch=feat/a base=main "$a_born"
m6 mend-a office=mason session=s-a 'target=w1|w1:p2' dispatched=x "repo=$R6" "worktree=$W6/mason-mend-a" \
   branch=fix/mend-a base=feat/a "$ma_born"
m6 mend-freed office=mason session=s-a target= dispatched=x "repo=$R6" "worktree=$W6/mason-mend-freed" \
   branch=fix/mend-a base=feat/a "$ma_born"
# (b) feat/d based on dev, merged into main, dev untouched
G6 checkout -q -b feat/d dev && G6 commit -q --allow-empty -m d && G6 checkout -q main
G6 merge -q --no-edit --no-ff feat/d
m6 d office=mason session=s-a 'target=w1|w1:p3' dispatched=x "repo=$R6" "worktree=$W6/mason-d" \
   branch=feat/d base=dev
m6 d-freed office=mason session=s-a target= dispatched=x "repo=$R6" "worktree=$W6/mason-d-freed" \
   branch=feat/d base=dev
# (c) the holding's default, from manors.md, a branch none of main, master, dev or develop
G6 branch trunk main
G6 checkout -q -b feat/t trunk && G6 commit -q --allow-empty -m t && G6 checkout -q trunk
G6 merge -q --ff-only feat/t && G6 checkout -q main
printf -- '- holding: six | manor: six | path: %s | base: trunk\n' "$R6" > "$H6/manors.md"
m6 t office=mason session=s-a 'target=w1|w1:p4' dispatched=x holding=six "repo=$R6" \
   "worktree=$W6/mason-t" branch=feat/t base=feat/gone
m6 t-noholding office=mason session=s-a 'target=w1|w1:p5' dispatched=x "repo=$R6" \
   "worktree=$W6/mason-t2" branch=feat/t base=feat/gone
# (d) a long-lived name an errand's own branch= holds is never a landing place
G6 branch develop main
G6 checkout -q -b feat/v main && G6 commit -q --allow-empty -m v && G6 checkout -q develop
G6 merge -q --ff-only feat/v && G6 checkout -q main
m6 v office=mason session=s-a 'target=w1|w1:p6' dispatched=x "repo=$R6" "worktree=$W6/mason-v" \
   branch=feat/v base=feat/gone
m6 holds-develop office=mason session=s-a target= dispatched=x "repo=$R6" worktree= \
   branch=develop base=main
# (e) no commits of its own, uncommitted work in its copy, failed, freed
G6 branch feat/z main; z_born=$(born feat/z)
G6 worktree add -q "$W6/mason-z" feat/z
printf 'wip\n' > "$W6/mason-z/wip.txt"
m6 z office=mason session=s-a target= dispatched=x "repo=$R6" "worktree=$W6/mason-z" \
   branch=feat/z base=main "$z_born"
# (f) a working mason that has not committed yet
G6 branch feat/w main; w_born=$(born feat/w)
G6 worktree add -q "$W6/mason-w" feat/w
m6 w office=mason session=s-a 'target=w1|w1:p7' dispatched=x "repo=$R6" "worktree=$W6/mason-w" \
   branch=feat/w base=main "$w_born"
# (g) landed and freed, but its copy still on disk
G6 checkout -q -b feat/k main && G6 commit -q --allow-empty -m k && G6 checkout -q main
k_born="branchMade=$(G6 rev-parse feat/k~1) 0"
G6 merge -q --ff-only feat/k
G6 worktree add -q "$W6/mason-k" feat/k 2>/dev/null || G6 worktree add -q -f "$W6/mason-k" feat/k
m6 k office=mason session=s-a target= dispatched=x "repo=$R6" "worktree=$W6/mason-k" \
   branch=feat/k base=main "$k_born"
for i in a mend-a mend-freed d d-freed t t-noholding v holds-develop k; do l6 "$i" 'working: x' 'done: built'; done
l6 z 'working: x' 'failed: x'; l6 w 'working: x'
out=$("$ROOT/bin/reeve-listing" --home "$H6")
eq  "13 a mend landed on main through its stack: landed" "$(w6 mend-a)" \
    "\"work\":{\"repo\":\"$R6\",\"copy\":null,\"branch\":\"fix/mend-a\",\"base\":\"feat/a\",\"landed\":true}"
nas "13 and freed, its copy gone: out, as its cleanup would take it" "$out" '"id":"mend-freed"'
has "13 its original, on its own base"                         "$(w6 a)" '"landed":true'
eq  "13 based on dev, merged into main, dev untouched: landed"   "$(w6 d)" \
    "\"work\":{\"repo\":\"$R6\",\"copy\":null,\"branch\":\"feat/d\",\"base\":\"dev\",\"landed\":true}"
has "13 on the holding's default from manors.md: landed"        "$(w6 t)" '"landed":true'
has "13 the same branch with no holding: main is the default, not landed" "$(w6 t-noholding)" '"landed":false'
has "13 on a long-lived name an errand's branch= holds: not landed" "$(w6 v)" '"landed":false'
eq  "13 no commits of its own, a dirty copy, failed, freed: listed, not landed" "$(w6 z)" \
    "\"work\":{\"repo\":\"$R6\",\"copy\":\"$W6/mason-z\",\"branch\":\"feat/z\",\"base\":\"main\",\"landed\":false}"
has "13 and kept failed, as teardown refuses it"               "$out" '"id":"z","office":"mason","owner_reeve":"Aldric","hand_state":"failed"'
eq  "13 a working mason with no commit yet: not landed"        "$(w6 w)" \
    "\"work\":{\"repo\":\"$R6\",\"copy\":\"$W6/mason-w\",\"branch\":\"feat/w\",\"base\":\"main\",\"landed\":false}"
eq  "13 landed and freed, its copy still on disk: kept"        "$(w6 k)" \
    "\"work\":{\"repo\":\"$R6\",\"copy\":\"$W6/mason-k\",\"branch\":\"feat/k\",\"base\":\"main\",\"landed\":true}"
# (h) teardown agrees on every landed and every refused one above
if [ -x "$ROOT/bin/reeve-teardown" ]; then
  tdr() { REEVE_HOME="$H6" "$ROOT/bin/reeve-teardown" "$1" --drop-branch --dry-run 2>&1; }
  has "13 teardown reads the mend landed too"                  "$(tdr mend-freed)" 'landed-work checks passed'
  has "13 teardown reads the dev-based one landed too"         "$(tdr d-freed)" 'landed-work checks passed'
  nas "13 and the listing leaves that one out, freed, no copy" "$out" '"id":"d-freed"'
  has "13 teardown refuses the dirty copy"                     "$(tdr z)" 'uncommitted'
fi

echo "--- 14. --merged only for a branch and a target that exist ---"
H7="$SCRATCH/home7"; mkdir -p "$H7/state/sessions/s-a" "$H7/errands"
printf 'Aldric\n' > "$H7/state/sessions/s-a/name"; printf '%s\n' "$NOW" > "$H7/state/sessions/s-a/seen"
GITLOG="$SCRATCH/gitlog"; : > "$GITLOG"
GW="$SCRATCH/gitwrap"; mkdir -p "$GW"
realgit=$(command -v git)
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$GITLOG" "$realgit" > "$GW/git"
chmod +x "$GW/git"
m7() { local id=$1; shift; printf '%s\n' "$@" > "$H7/state/$id.meta"; }
for i in 1 2 3; do
  m7 "gone-$i" office=mason session=s-a 'target=w1|w1:p1' dispatched=x "repo=$R6" worktree= \
     "branch=feat/never-$i" "base=feat/base-$i"
  l7d="$H7/errands/gone-$i"; mkdir -p "$l7d"; printf 'working: x\n' > "$l7d/status"
done
m7 nobase office=mason session=s-a 'target=w1|w1:p2' dispatched=x "repo=$R6" worktree= \
   branch=feat/d base=feat/nowhere
mkdir -p "$H7/errands/nobase"; printf 'working: x\n' > "$H7/errands/nobase/status"
out=$(PATH="$GW:$PATH" "$ROOT/bin/reeve-listing" --home "$H7")
merged=$(grep -c -- '--merged' "$GITLOG")
has "14 a branch that is gone: listed, no branch"              "$out" '"id":"gone-1"'
nas "14 no --merged for a base that does not exist"            "$(cat "$GITLOG")" 'refs/heads/feat/nowhere'
nas "14 none for a branch that is gone"                        "$(cat "$GITLOG")" 'refs/heads/feat/base-'
eq  "14 only the default, asked once for the one live branch"  "$merged" 1
eq  "14 one heads call for the one repository"                 "$(grep -c 'for-each-ref --format' "$GITLOG")" 1

echo "--- 15. the long-lived helper only for a long-lived branch other than the default ---"
H8="$SCRATCH/home8"; mkdir -p "$H8/state/sessions/s-a" "$H8/errands"
printf 'Aldric\n' > "$H8/state/sessions/s-a/name"; printf '%s\n' "$NOW" > "$H8/state/sessions/s-a/seen"
m8() { local id=$1; shift; printf '%s\n' "$@" > "$H8/state/$id.meta"; mkdir -p "$H8/errands/$id"; printf 'working: x\n' > "$H8/errands/$id/status"; }
# fix/mend-a: on main, the default, and not on its base feat/a
m8 on-def office=mason session=s-a 'target=w1|w1:p1' dispatched=x "repo=$R6" worktree= \
   branch=fix/mend-a base=feat/a "$ma_born"
: > "$GITLOG"
out=$(PATH="$GW:$PATH" "$ROOT/bin/reeve-listing" --home "$H8")
has "15 landed on the default, not on its base: landed"        "$(w6 on-def)" '"landed":true'
nas "15 and long_lived_branches never asked"                   "$(cat "$GITLOG")" 'rev-parse --verify --quiet refs/heads/'
# feat/v: on develop only, a long-lived branch no record here names
m8 on-dev office=mason session=s-a 'target=w1|w1:p2' dispatched=x "repo=$R6" worktree= \
   branch=feat/v base=feat/gone
: > "$GITLOG"
out=$(PATH="$GW:$PATH" "$ROOT/bin/reeve-listing" --home "$H8")
has "15 landed on develop only: landed"                        "$(w6 on-dev)" '"landed":true'
has "15 and there the helper is asked"                         "$(cat "$GITLOG")" 'rev-parse --verify --quiet refs/heads/develop'
has "15 the one on the default still landed beside it"         "$(w6 on-def)" '"landed":true'

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
