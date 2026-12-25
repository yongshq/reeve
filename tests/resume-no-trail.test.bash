#!/usr/bin/env bash
# A pane whose last session was a reeve, and a bare "resume" typed in it.
# Reproduces the report: a reeve sat quiet for weeks with its session open, its
# record was pruned under it, so its SessionEnd saw no reeve and left no trail,
# and the next session in its pane could not resume it.
#   1. sessions_prune keeps a named record past session-retain, up to
#      session-retain-named, and still prunes unnamed ones
#   2. the report end to end: quiet 19 days, pruned by another reeve, ends,
#      and the next session in the pane is offered it and resumes it
#   3. no trail at all (killed, crashed): the pane's last reeve is offered, and
#      --resume carries it on, once
#   4. bin/reeve-resume-route: a bare "resume", "continue" or "let's continue
#      <Name>", or one word no other record carries ("resume please"), points
#      at --resume, anything else, a hand, a stranger pane, a never-reeve
#      home: nothing, writing nothing
#   5. its registrations
#   6. the review's probes: a bare "resume" routes only in the session whose
#      own start offered a reeve, and never past what --resume would take:
#      stale trail, live rival, a pane reeve past resume-window, a non-reeve
#      session in between, a pane reeve still alive (offered, never taken);
#      doctor names both windows
#   7. the second review's probes: a crashed reeve's pane reopened at once is
#      offered and routed, taken once its heartbeat is stale, and never leaves
#      a record that withholds a later session (F, E2); F2 the control
#   8. the third review's probes: a session offered while the reeve read alive
#      that outlived it counts as the session in between (PB-alive, PB-clear,
#      PB-offered the control), and a start that offered nothing is never
#      routed (PA)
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

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/reeve-resume-no-trail-test.XXXXXX") || exit 1
SCRATCH=$(cd -P "$SCRATCH" && pwd)
# The servers' socket files are there, so a holder on them is one that cannot
# be asked, never one whose server is gone (which frees its name).
SOCKD="$SCRATCH/sock"; mkdir -p "$SOCKD"; : > "$SOCKD/herdr.sock"; : > "$SOCKD/other.sock"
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
  # The say-resume offer, as before auto-resume: tests/auto-resume.test.bash
  # covers the automatic one.
  printf '0\n' > "$REEVE_HOME/config/auto-resume-window"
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
gone() { [ -d "$REEVE_HOME/state/sessions/$1" ] && printf 'kept\n' || printf 'pruned\n'; }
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
sys_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null; }
ctx_of() { printf '%s' "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null; }
prune() { REEVE_SESSION=${1:-other} bash -c '. "$0"/bin/reeve-lib.sh; sessions_prune' "$ROOT"; }
NOW=$(date +%s)
DAY=86400
P=wT:p3@$SOCKD/herdr.sock

echo '--- 1. a named record outlasts session-retain ---'
fresh_home home1
reeve quiet-reeve Bran $((NOW - 19 * DAY)) "$P"
reeve ancient-reeve Cedric $((NOW - 100 * DAY))
mkdir -p "$REEVE_HOME/state/sessions/plain"; printf '%s\n' $((NOW - 19 * DAY)) > "$REEVE_HOME/state/sessions/plain/seen"
n=$(prune)
ck_eq '1 a named record quiet 19 days is kept' "$(gone quiet-reeve)" kept
ck_eq '1 an unnamed one as old still goes' "$(gone plain)" pruned
ck_eq '1 a named one past session-retain-named goes' "$(gone ancient-reeve)" pruned
ck_eq '1 it counts what it removed' "$n" 2
printf '%s\n' $((10 * DAY)) > "$REEVE_HOME/config/session-retain-named"
prune >/dev/null
ck_eq '1 session-retain-named is configurable' "$(gone quiet-reeve)" pruned
reeve short Bran $((NOW - 8 * DAY))
printf '%s\n' $((DAY)) > "$REEVE_HOME/config/session-retain-named"
prune >/dev/null
ck_eq '1 never shorter than session-retain' "$(gone short)" pruned
reeve short Bran $((NOW - 6 * DAY))
prune >/dev/null
ck_eq '1 ... so inside session-retain it is kept' "$(gone short)" kept

echo '--- 2. the report: a quiet reeve ends, the next session in its pane resumes it ---'
fresh_home home2
reeve bran-old Bran $((NOW - 19 * DAY)) "$P"
reeve aldric Aldric "$NOW" wS:p1@$SOCKD/herdr.sock
# Another reeve's command prunes, as it did on the machine.
prune aldric >/dev/null
ck_eq '2 the quiet reeve keeps its record' "$(gone bran-old)" kept
hook SessionEnd bran-old "$SCRATCH/bran.jsonl" prompt_input_exit | HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$END"
ck_eq '2 so its end leaves a trail' "$(ls "$REEVE_HOME/state/trails" 2>/dev/null | wc -l | tr -d ' ')" 1
OUT=$(hook SessionStart bran-new "$SCRATCH/new.jsonl" startup /Users/x | HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$START" 2>&1)
ck_eq '2 the next session in the pane is offered Bran' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
OUT=$(prompt bran-new resume /Users/x | HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$ROUTE" 2>&1)
ck_has '2 a bare resume is routed to the reeve' "$OUT" 'reeve-session-start --resume'
ck_has '2 ... naming Bran' "$OUT" 'reeve Bran (session bran-old)'
OUT=$(cd "$SCRATCH" && REEVE_SESSION=bran-new HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$START" --resume "$HOME" 2>&1); RC=$?
ck_eq '2 --resume from another directory: taken by the pane' "$RC" 0
ck_has '2 ... as Bran' "$OUT" 'Name: Bran, claimed'
ck_eq '2 ... the name recorded' "$(cat "$REEVE_HOME/state/sessions/bran-new/name" 2>/dev/null)" Bran

echo '--- 3. no trail at all: the pane last reeve ---'
fresh_home home3
reeve gone-reeve Bran $((NOW - 3600)) "$P"
printf 'office=scout\nbackend=stub\ndispatched=2026-10-07T10:00:00\nsession=gone-reeve\nreeve=Bran\n' > "$REEVE_HOME/state/e1.meta"
mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
H="HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/herdr.sock"
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 startup in the pane: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
C=$(ctx_of "$OUT")
ck_has '3 ... says it left no trail' "$C" 'left no trail'
ck_has '3 ... says how to take it' "$C" 'reeve-session-start --resume'
ck_not '3 ... nothing taken' "$(ls "$REEVE_HOME/state/sessions/gone-reeve")" successor
ck_eq '3 ... no name for the new session' "$(cat "$REEVE_HOME/state/sessions/new1/name" 2>/dev/null)" ''
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | HERDR_PANE_ID=wT:p4 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$START" 2>&1)
ck_eq '3 another pane: nothing' "$OUT" ''
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | "$START" 2>&1)
ck_eq '3 outside herdr, no trail: nothing' "$OUT" ''
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | HERDR_PANE_ID=wT:p3 HERDR_SOCKET_PATH=$SOCKD/other.sock "$START" 2>&1)
ck_eq '3 the same id on another server: nothing' "$OUT" ''
printf '%s\n' 60 > "$REEVE_HOME/config/resume-window"
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 past resume-window: no offer' "$OUT" ''
rm -f "$REEVE_HOME/config/resume-window"

OUT=$(REEVE_SESSION=new1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '3 --resume: exit 0' "$RC" 0
ck_has '3 --resume: carries on the pane last reeve' "$OUT" "carries on reeve Bran's session gone-reeve, the last reeve in this pane"
ck_has '3 --resume: no digest, said' "$OUT" 'no conversation digest'
ck_has '3 --resume: the name' "$OUT" 'Name: Bran, claimed'
ck_eq '3 --resume: its errand adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" new1
ck_eq '3 --resume: successor recorded' "$(cat "$REEVE_HOME/state/sessions/gone-reeve/successor" 2>/dev/null)" new1
OUT=$(REEVE_SESSION=new1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '3 --resume twice: already resumed, exit 0' "$RC" 0
ck_has '3 --resume twice: said' "$OUT" 'already resumed: this session is reeve Bran, carried over from session gone-reeve by reeve-session-start --resume at'
ck_has '3 --resume twice: its errand counted' "$OUT" '; 1 errand(s) in flight'
ck_not '3 --resume twice: never nothing to resume' "$OUT" 'nothing to resume'
# new1 is the pane's reeve now; once it has gone quiet past session-stale, it
# is the one offered.
printf '%s\n' $((NOW - 3600)) > "$REEVE_HOME/state/sessions/new1/seen"
OUT=$(hook SessionStart new2 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_not '3 once carried on: never offered again' "$(ctx_of "$OUT")" 'gone-reeve'
ck_has '3 ... the one that carried it on is the pane last reeve now' "$(ctx_of "$OUT")" "Bran's session new1"

# A live reeve holding the name on another pane: never offered or resumed.
fresh_home home3b
reeve gone-reeve Bran $((NOW - 3600)) "$P"
reeve rival Bran "$NOW" wX:p1
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '3 name live elsewhere: no offer' "$OUT" ''
OUT=$(REEVE_SESSION=new1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '3 name live elsewhere: --resume refused' "$RC" 1
ck_has '3 ... said' "$OUT" 'is live again as session rival'

echo '--- 4. the resume route ---'
fresh_home home4
reeve gone-reeve Bran $((NOW - 3600)) "$P"
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_eq '4 no offer on record for this session: nothing' "$OUT" ''
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '4 the start offered it' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
ck_eq '4 ... and recorded the offer' "$(cat "$REEVE_HOME/state/sessions/new1/offer" 2>/dev/null)" 'gone-reeve offered'
for p in resume Resume 'resume.' '  RESUME! '; do
  OUT=$(prompt new1 "$p" | env $H "$ROUTE" 2>&1)
  ck_has "4 [$p]: routed" "$OUT" 'reeve Bran (session gone-reeve), the last reeve in this pane'
done
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_has '4 routed to this code root' "$OUT" "$ROOT/bin/reeve-session-start --resume $SCRATCH/work"
ck_has '4 not a generic skill' "$OUT" 'Do not use a generic handoff or resume skill'
for p in continue "let's continue Bran" 'Continue, bran!' 'resume Bran' 'carry on' 'pick up bran'; do
  OUT=$(prompt new1 "$p" | env $H "$ROUTE" 2>&1)
  ck_has "4 [$p]: routed" "$OUT" 'reeve Bran (session gone-reeve), the last reeve in this pane'
done
for p in 'resume the build' 'resume?' 'please resume' 'hi' "let's continue the build" 'continue?'; do
  OUT=$(prompt new1 "$p" | env $H "$ROUTE" 2>&1)
  ck_eq "4 [$p]: nothing" "$OUT" ''
done
# One word no record carries as a name names nobody: routed. One another
# record carries asks for that reeve: nothing.
for p in 'continue Aldric' 'resume please' 'continue now'; do
  OUT=$(prompt new1 "$p" | env $H "$ROUTE" 2>&1)
  ck_has "4 [$p], no record carries it: routed" "$OUT" 'reeve Bran (session gone-reeve), the last reeve in this pane'
done
reeve other-reeve Aldric $((NOW - 7200))
OUT=$(prompt new1 'continue Aldric' | env $H "$ROUTE" 2>&1)
ck_eq '4 [continue Aldric], a record carries it: nothing' "$OUT" ''
rm -rf "$REEVE_HOME/state/sessions/other-reeve"
OUT=$(prompt new1 resume | REEVE_HAND=1 env $H "$ROUTE" 2>&1)
ck_eq '4 a hand: nothing' "$OUT" ''
OUT=$(REEVE_SESSION=new1 REEVE_HAND=1 env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '4 --check from a hand: nothing, exit 1' "$OUT|$RC" '|1'
OUT=$(REEVE_SESSION=new1 env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '4 --check: the offered reeve, exit 0' "$OUT|$RC" 'gone-reeve Bran pane|0'
OUT=$(prompt new1 resume | HERDR_PANE_ID=wT:p9 HERDR_SOCKET_PATH=$SOCKD/herdr.sock "$ROUTE" 2>&1)
ck_eq '4 a pane no reeve used: nothing' "$OUT" ''
OUT=$(prompt gone-reeve resume | env $H "$ROUTE" 2>&1)
ck_eq '4 the reeve itself: nothing' "$OUT" ''
printf 'new0\n' > "$REEVE_HOME/state/sessions/gone-reeve/successor"
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_eq '4 already carried on: nothing' "$OUT" ''
rm -f "$REEVE_HOME/state/sessions/gone-reeve/successor"
printf 'gone-reeve withheld\n' > "$REEVE_HOME/state/sessions/new1/offer"
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_eq '4 found but withheld at start: nothing' "$OUT" ''

# A trail by directory, outside herdr.
fresh_home home4b
reeve cwd-reeve Aldric "$NOW"
hook SessionEnd cwd-reeve "$SCRATCH/a.jsonl" prompt_input_exit | "$END"
OUT=$(prompt new1 resume | "$ROUTE" 2>&1)
ck_eq '4 a trail here, no offer on record: nothing' "$OUT" ''
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | "$START" 2>&1)
ck_eq '4 a trail here: offered' "$(sys_of "$OUT")" 'Aldric was here, say resume to pick up.'
OUT=$(prompt new1 resume | "$ROUTE" 2>&1)
ck_has '4 a trail in this directory: routed' "$OUT" 'reeve Aldric (session cwd-reeve), the last session to end in this place'
OUT=$(prompt new1 resume "$SCRATCH" | "$ROUTE" 2>&1)
ck_eq '4 another directory: nothing' "$OUT" ''
OUT=$(prompt cwd-reeve resume | "$ROUTE" 2>&1)
ck_eq '4 its own trail: nothing' "$OUT" ''

# Never a reeve: no output, nothing written, wherever.
fresh_home home4c
before=$(find "$REEVE_HOME" | sort)
for p in resume hello; do
  OUT=$(prompt stranger "$p" | env $H "$ROUTE" 2>&1)
  ck_eq "4 never-reeve home [$p]: nothing" "$OUT" ''
  OUT=$(hook SessionStart stranger "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
  ck_eq "4 never-reeve home, start: nothing" "$OUT" ''
done
ck_eq '4 never-reeve home: nothing written' "$(find "$REEVE_HOME" | sort)" "$before"
export REEVE_HOME="$SCRATCH/no-home"
OUT=$(prompt stranger resume | env $H "$ROUTE" 2>&1); RC=$?
ck_eq '4 no home at all: nothing' "$OUT|$RC" '|0'
ck_eq '4 ... and none created' "$([ -e "$REEVE_HOME" ] && echo made || echo none)" none
OUT=$(printf 'not json' | "$ROUTE" 2>&1); RC=$?
ck_eq '4 garbage input: nothing, exit 0' "$OUT|$RC" '|0'

echo '--- 5. registrations ---'
for f in hooks/hooks.json .claude/settings.json; do
  r=$(python3 -c '
import json, sys
h = json.load(open(sys.argv[1]))["hooks"]
for e in h["UserPromptSubmit"]:
    for x in e["hooks"]:
        print(x["timeout"], x["command"])' "$ROOT/$f" 2>&1)
  ck_has "5 $f: UserPromptSubmit runs the route" "$r" '/bin/reeve-resume-route'
done
ck_has '5 the plugin runs from the plugin root' "$(cat "$ROOT/hooks/hooks.json")" '${CLAUDE_PLUGIN_ROOT}\"/bin/reeve-resume-route'
ck_has '5 the clone runs from the project dir' "$(cat "$ROOT/.claude/settings.json")" '${CLAUDE_PROJECT_DIR}\"/bin/reeve-resume-route'

echo '--- 6. the review probes ---'
# mtime_ago <file> <seconds>
mtime_ago() { python3 -c 'import os, sys, time; t = time.time() - int(sys.argv[2]); os.utime(sys.argv[1], (t, t))' "$1" "$2"; }

# C. A trail 61 days old in hall pane w1:p1, the most reused pane id: a
# non-reeve session there typing resume is left to its own resume.
fresh_home home6c
HL="HALL_ENV=1 HALL_PANE_ID=w1:p1 HALL_SOCKET_PATH=$SOCKD/hall.sock"
reeve bran-hall Bran $((NOW - 61 * DAY)) w1:p1@$SOCKD/hall.sock
hook SessionEnd bran-hall "$SCRATCH/b.jsonl" prompt_input_exit | env $HL "$END"
for t in "$REEVE_HOME/state/trails/"*; do sed -i.bak "s/^ended=.*/ended=$((NOW - 61 * DAY))/" "$t"; rm -f "$t.bak"; done
ck_eq '6C the stale trail is there' "$(ls "$REEVE_HOME/state/trails" | wc -l | tr -d ' ')" 1
OUT=$(hook SessionStart plain "$SCRATCH/new.jsonl" startup | env $HL "$START" 2>&1)
ck_eq '6C stale trail: nothing offered' "$OUT" ''
OUT=$(prompt plain resume | env $HL "$ROUTE" 2>&1)
ck_eq '6C stale trail: resume not routed' "$OUT" ''

# B. The pane's last reeve's name held live by a rival on another pane.
fresh_home home6b
reeve gone-reeve Bran $((NOW - 3600)) "$P"
reeve rival Bran "$NOW" wX:p1
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6B live rival: nothing offered' "$OUT" ''
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_eq '6B live rival: resume not routed' "$OUT" ''

# A. A pane reeve last seen 60 days ago, no trail: no offer, no route, and
# --resume refuses like a stale trail, claiming and adopting nothing.
fresh_home home6a
reeve old-pane Bran $((NOW - 60 * DAY)) "$P"
printf 'office=scout\nbackend=stub\ndispatched=2026-10-07T10:00:00\nsession=old-pane\nreeve=Bran\n' > "$REEVE_HOME/state/e1.meta"
mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6A pane reeve past resume-window: nothing offered' "$OUT" ''
OUT=$(prompt new1 resume | env $H "$ROUTE" 2>&1)
ck_eq '6A ... resume not routed' "$OUT" ''
OUT=$(REEVE_SESSION=new1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '6A ... --resume refused' "$RC" 1
ck_has '6A ... said' "$OUT" 'past config/resume-window'
ck_eq '6A ... no name claimed' "$(cat "$REEVE_HOME/state/sessions/new1/name" 2>/dev/null)" ''
ck_eq '6A ... nothing adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" old-pane
ck_eq '6A ... no successor' "$(ls "$REEVE_HOME/state/sessions/old-pane/successor" 2>/dev/null)" ''

# D. Bran crashed in the pane an hour ago, a non-reeve session ran there after
# it, and the next session types resume meaning its own handoff.
fresh_home home6d
reeve gone-reeve Bran $((NOW - 3600)) "$P"
OUT=$(hook SessionStart between "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6D the session straight after the reeve: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
OUT=$(hook SessionStart next "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6D the session after a non-reeve one: nothing offered' "$OUT" ''
ck_eq '6D ... found, recorded withheld' "$(cat "$REEVE_HOME/state/sessions/next/offer" 2>/dev/null)" 'gone-reeve withheld'
OUT=$(prompt next resume | env $H "$ROUTE" 2>&1)
ck_eq '6D ... resume not routed' "$OUT" ''
OUT=$(hook SessionStart next2 "$SCRATCH/new.jsonl" clear | env $H "$START" 2>&1)
ck_eq '6D ... nor after its /clear' "$OUT" ''
OUT=$(prompt between resume | env $H "$ROUTE" 2>&1)
ck_has '6D the offered session still routes' "$OUT" 'reeve Bran (session gone-reeve)'
# A record from before the reeve last ran does not count: Bran came back and
# crashed again since those sessions started.
for s2 in between next next2; do mtime_ago "$REEVE_HOME/state/sessions/$s2/offer" 7200; done
OUT=$(hook SessionStart later "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6D sessions from before its last run: offered again' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'

# E. Bran live in the pane, a nested session started in the same pane. It
# cannot be told from Bran's restart after a crash, and the crash restart is
# favoured (D3): offered and routed, both saying it goes through only once the
# old session is gone. It claims nothing, and --resume refuses.
fresh_home home6e
reeve live-reeve Bran "$NOW" "$P"
printf 'office=scout\nbackend=stub\ndispatched=2026-10-07T10:00:00\nsession=live-reeve\nreeve=Bran\n' > "$REEVE_HOME/state/e1.meta"
mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
OUT=$(hook SessionStart child "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6E pane reeve alive: offered, promising nothing' "$(sys_of "$OUT")" 'Bran was here, say resume in this session to pick up once its old session is gone (it still reads alive); a new session opened here after that will not be offered it.'
OUT=$(prompt child resume | env $H "$ROUTE" 2>&1)
ck_has '6E ... resume routed, saying it is still alive' "$OUT" 'Its old session still reads alive'
OUT=$(REEVE_SESSION=child env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '6E ... --resume refused' "$RC" 1
ck_has '6E ... said' "$OUT" 'still alive'
ck_has '6E ... and to say resume again here' "$OUT" 'say resume again in this session then'
ck_eq '6E ... no name claimed' "$(cat "$REEVE_HOME/state/sessions/child/name" 2>/dev/null)" ''
ck_eq '6E ... nothing adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" live-reeve
ck_eq '6E ... no successor' "$(ls "$REEVE_HOME/state/sessions/live-reeve/successor" 2>/dev/null)" ''
# Crashed: once its heartbeat is past session-stale, it is offered.
fresh_home home6e2
reeve crashed Bran $((NOW - 1000)) "$P"
OUT=$(hook SessionStart new1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '6E crashed, past session-stale: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'

# A pane reeve whose record has no heartbeat: refused, and nothing leaks to
# stderr from reading the missing one.
fresh_home home6f
mkdir -p "$REEVE_HOME/state/sessions/no-seen"
printf 'Bran\n' > "$REEVE_HOME/state/sessions/no-seen/name"; printf '%s\n' "$P" > "$REEVE_HOME/state/sessions/no-seen/pane"
REEVE_SESSION=new1 env $H "$START" --resume "$SCRATCH/work" >/dev/null 2>"$SCRATCH/err"; RC=$?
ck_eq '6 no heartbeat on record: --resume refused' "$RC" 1
ck_not '6 ... no file error on stderr' "$(cat "$SCRATCH/err")" 'No such file'

# Doctor names the named records' window too, as sessions_prune reads it.
fresh_home home6g
OUT=$(REEVE_SESSION=doc "$ROOT/bin/reeve-doctor" 2>&1)
ck_has '6 doctor: both windows' "$OUT" "pruned after 7 day(s) idle and unowned, 90 day(s) for a reeve's named record"
printf '%s\n' $((10 * DAY)) > "$REEVE_HOME/config/session-retain-named"
OUT=$(REEVE_SESSION=doc "$ROOT/bin/reeve-doctor" 2>&1)
ck_has '6 doctor: the configured named window' "$OUT" '10 day(s) for a reeve'"'"'s named record'

echo '--- 7. a crash, and the pane reopened at once ---'
ALIVE_LINE='Bran was here, say resume in this session to pick up once its old session is gone (it still reads alive); a new session opened here after that will not be offered it.'
# F. Bran (no trail) last seen 60s ago: its claude crashed and the liege runs
# claude again in the same pane. s1 is offered and routed now; --resume refuses
# while the heartbeat is fresh and takes it once past session-stale.
fresh_home home7f
reeve crashed Bran $((NOW - 60)) "$P"
printf 'office=scout\nbackend=stub\ndispatched=2026-10-07T10:00:00\nsession=crashed\nreeve=Bran\n' > "$REEVE_HOME/state/e1.meta"
mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7F reopened at 60s: offered' "$(sys_of "$OUT")" "$ALIVE_LINE"
ck_has '7F ... the context says --resume waits' "$(ctx_of "$OUT")" '--resume refuses until it is gone'
ck_has '7F ... and to say resume again here' "$(ctx_of "$OUT")" 'say resume again in this session once it is gone: a new session opened here after that will not be offered it'
ck_eq '7F ... recorded alive-offered' "$(cat "$REEVE_HOME/state/sessions/s1/offer" 2>/dev/null)" 'crashed alive-offered'
OUT=$(prompt s1 resume | env $H "$ROUTE" 2>&1)
ck_has '7F ... bare resume routed' "$OUT" 'reeve Bran (session crashed), the last reeve in this pane'
ck_has '7F ... promising nothing' "$OUT" 'Its old session still reads alive'
OUT=$(REEVE_SESSION=s1 env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '7F ... --check: routable, still alive' "$OUT|$RC" 'crashed Bran pane-alive|0'
OUT=$(REEVE_SESSION=s1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '7F ... --resume while the heartbeat is fresh: refused' "$RC" 1
ck_has '7F ... said, with when' "$OUT" 'resume goes through once it is gone, in about'
ck_has '7F ... and to say resume again here' "$OUT" 'say resume again in this session then, since a new session opened here after that will not be offered it'
ck_eq '7F ... no name claimed' "$(cat "$REEVE_HOME/state/sessions/s1/name" 2>/dev/null)" ''
ck_eq '7F ... nothing adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" crashed
ck_eq '7F ... no successor' "$(ls "$REEVE_HOME/state/sessions/crashed/successor" 2>/dev/null)" ''
# 20 minutes on: the heartbeat is past session-stale.
printf '%s\n' $((NOW - 1260)) > "$REEVE_HOME/state/sessions/crashed/seen"
OUT=$(prompt s1 resume | env $H "$ROUTE" 2>&1)
ck_has '7F 20 minutes on: still routed' "$OUT" 'reeve Bran (session crashed)'
ck_not '7F ... with no caveat now' "$OUT" 'still reads alive'
OUT=$(REEVE_SESSION=s1 env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '7F ... --resume: taken' "$RC" 0
ck_has '7F ... as Bran' "$OUT" 'Name: Bran, claimed'
ck_eq '7F ... its errand adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" s1

# F, s1 quit unused inside the alive window: its `alive-offered` record is not
# a session in between, since it may have been Bran's own restart, so s2 later
# is offered.
fresh_home home7f2
reeve crashed Bran $((NOW - 60)) "$P"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7F s1: offered' "$(sys_of "$OUT")" "$ALIVE_LINE"
printf '%s\n' $((NOW - 1260)) > "$REEVE_HOME/state/sessions/crashed/seen"
printf '%s\n' $((NOW - 1200)) > "$REEVE_HOME/state/sessions/s1/seen"
OUT=$(hook SessionStart s2 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7F s1 quit unused, s2 later: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
ck_eq '7F ... recorded offered' "$(cat "$REEVE_HOME/state/sessions/s2/offer" 2>/dev/null)" 'crashed offered'
OUT=$(prompt s2 resume | env $H "$ROUTE" 2>&1)
ck_has '7F ... s2 bare resume routed' "$OUT" 'reeve Bran (session crashed)'

# F2, the control: reopened after 16 minutes, past session-stale. s1 is
# offered plainly; quit unused, it is the session in between (the existing
# rule for an offered session), so s2 is not.
fresh_home home7f3
reeve crashed Bran $((NOW - 960)) "$P"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7F2 reopened at 16 minutes: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
ck_eq '7F2 ... recorded offered' "$(cat "$REEVE_HOME/state/sessions/s1/offer" 2>/dev/null)" 'crashed offered'
OUT=$(prompt s1 resume | env $H "$ROUTE" 2>&1)
ck_has '7F2 ... routed' "$OUT" 'reeve Bran (session crashed)'
OUT=$(hook SessionStart s2 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7F2 s1 quit unused, s2 later: nothing offered' "$OUT" ''

# E2. A claude nested in Bran's pane after its last heartbeat, then Bran
# crashes with no heartbeat since: later sessions are not withheld for ever.
fresh_home home7e2
reeve nester Bran $((NOW - 30)) "$P"
OUT=$(hook SessionStart child "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7E2 nested after the last heartbeat: recorded alive-offered' "$(cat "$REEVE_HOME/state/sessions/child/offer" 2>/dev/null)" 'nester alive-offered'
printf '%s\n' $((NOW - 1000)) > "$REEVE_HOME/state/sessions/nester/seen"
printf '%s\n' $((NOW - 990)) > "$REEVE_HOME/state/sessions/child/seen"
OUT=$(hook SessionStart later "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '7E2 Bran crashed, the next session: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
OUT=$(prompt later resume | env $H "$ROUTE" 2>&1)
ck_has '7E2 ... routed' "$OUT" 'reeve Bran (session nester)'
OUT=$(REEVE_SESSION=later env $H "$START" --resume "$SCRATCH/work" 2>&1); RC=$?
ck_eq '7E2 ... --resume: taken' "$RC" 0

echo '--- 8. a session offered while the reeve read alive, then used for something else ---'
# PB-alive. Bran crashed; s1 reopened 60s later, offered with the caveat, used
# for an hour on other work, quit. Bran's heartbeat is now two hours old, and
# s1's own runs an hour past it: s1 outlived Bran's alive window with an offer
# it could take, so it is the session in between, and s2 is not offered.
fresh_home home8b
reeve crashed Bran $((NOW - 60)) "$P"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PB-alive s1 reopened at 60s: offered' "$(sys_of "$OUT")" "$ALIVE_LINE"
printf '%s\n' $((NOW - 7200)) > "$REEVE_HOME/state/sessions/crashed/seen"
printf '%s\n' $((NOW - 3600)) > "$REEVE_HOME/state/sessions/s1/seen"
OUT=$(hook SessionStart s2 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PB-alive s2 after s1 outlived it: nothing offered' "$OUT" ''
ck_eq '8 PB-alive ... recorded withheld' "$(cat "$REEVE_HOME/state/sessions/s2/offer" 2>/dev/null)" 'crashed withheld'
OUT=$(prompt s2 resume | env $H "$ROUTE" 2>&1)
ck_eq '8 PB-alive ... resume not routed' "$OUT" ''
OUT=$(REEVE_SESSION=s2 env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '8 PB-alive ... --check: not routable' "$OUT|$RC" '|1'

# PB-offered, the control: the same history with s1 opened past session-stale,
# so offered plainly. s2 is not offered either way now.
fresh_home home8c
reeve crashed Bran $((NOW - 960)) "$P"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PB-offered s1 reopened at 16 minutes: offered' "$(sys_of "$OUT")" 'Bran was here, say resume to pick up.'
printf '%s\n' $((NOW - 7200)) > "$REEVE_HOME/state/sessions/crashed/seen"
printf '%s\n' $((NOW - 3600)) > "$REEVE_HOME/state/sessions/s1/seen"
OUT=$(hook SessionStart s2 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PB-offered s2: nothing offered' "$OUT" ''
OUT=$(prompt s2 resume | env $H "$ROUTE" 2>&1)
ck_eq '8 PB-offered ... resume not routed' "$OUT" ''

# PB-clear. s1 offered while Bran read alive, still in use 30 minutes on, then
# /clear: Bran is stale, s1 outlived it, so the cleared session is withheld as
# after a plain offer (6D).
fresh_home home8d
reeve crashed Bran $((NOW - 60)) "$P"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PB-clear s1: offered' "$(sys_of "$OUT")" "$ALIVE_LINE"
printf '%s\n' $((NOW - 1800)) > "$REEVE_HOME/state/sessions/crashed/seen"
printf '%s\n' "$NOW" > "$REEVE_HOME/state/sessions/s1/seen"
OUT=$(hook SessionStart s1c "$SCRATCH/new.jsonl" clear | env $H "$START" 2>&1)
ck_eq '8 PB-clear its /clear after 30 minutes: nothing offered' "$OUT" ''
OUT=$(prompt s1c resume | env $H "$ROUTE" 2>&1)
ck_eq '8 PB-clear ... resume not routed' "$OUT" ''
# Inside the alive window the same /clear is still offered (D3, as F).
fresh_home home8e
reeve crashed Bran $((NOW - 60)) "$P"
hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" >/dev/null 2>&1
printf '%s\n' "$NOW" > "$REEVE_HOME/state/sessions/s1/seen"
OUT=$(hook SessionStart s1c "$SCRATCH/new.jsonl" clear | env $H "$START" 2>&1)
ck_eq '8 PB-clear ... a /clear inside the alive window: offered' "$(sys_of "$OUT")" "$ALIVE_LINE"

# PA. Bran crashed in p3 60s ago and the liege claimed Bran in p9, a live
# rival holding e1. s1 opened in p3 is offered nothing. 20 minutes on, the p9
# reeve has exited and Bran's heartbeat is stale: s1's start offered nothing,
# so its bare resume is still not routed, and --check refuses.
fresh_home home8a
reeve crashed Bran $((NOW - 60)) "$P"
reeve rival Bran "$NOW" wT:p9@$SOCKD/herdr.sock
printf 'office=scout\nbackend=stub\ndispatched=2026-10-07T10:00:00\nsession=rival\nreeve=Bran\n' > "$REEVE_HOME/state/e1.meta"
mkdir -p "$REEVE_HOME/errands/e1"; printf 'working: started\n' > "$REEVE_HOME/errands/e1/status"
OUT=$(hook SessionStart s1 "$SCRATCH/new.jsonl" startup | env $H "$START" 2>&1)
ck_eq '8 PA live rival: nothing offered' "$OUT" ''
ck_eq '8 PA ... recorded alive, not offered' "$(cat "$REEVE_HOME/state/sessions/s1/offer" 2>/dev/null)" 'crashed alive'
OUT=$(prompt s1 resume | env $H "$ROUTE" 2>&1)
ck_eq '8 PA ... resume not routed' "$OUT" ''
printf '%s\n' $((NOW - 1260)) > "$REEVE_HOME/state/sessions/crashed/seen"
printf '%s\n' $((NOW - 1200)) > "$REEVE_HOME/state/sessions/rival/seen"
OUT=$(REEVE_SESSION=s1 env $H "$START" --check "$SCRATCH/work" 2>&1); RC=$?
ck_eq '8 PA 20 minutes on, rival gone: --check refuses' "$OUT|$RC" '|1'
OUT=$(prompt s1 resume | env $H "$ROUTE" 2>&1)
ck_eq '8 PA ... resume still not routed' "$OUT" ''
ck_eq '8 PA ... nothing adopted' "$(sed -n 's/^session=//p' "$REEVE_HOME/state/e1.meta")" rival
ck_eq '8 PA ... no name claimed' "$(cat "$REEVE_HOME/state/sessions/s1/name" 2>/dev/null)" ''

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
