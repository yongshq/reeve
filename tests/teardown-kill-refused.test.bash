#!/usr/bin/env bash
# A kill the backend refuses frees nothing, and teardown says so.
#
# A hall reeve with no socket named has every kill refused (backends/hall.sh,
# _h_sock_for): the hand's tab stays open on the server. Teardown used to say
# "could not close the endpoint ..., continuing", then "session freed", and
# clear target= in the record, so nothing recorded a tab still running. Now the
# backend's reason is on stderr, the record keeps the endpoint, and
# --dismiss-only exits 1 saying the session was not freed. A full teardown
# still removes a landed copy, and keeps the endpoint in the record.
#
# The backend is a stub whose kill fails with a reason, so nothing here touches
# a real server. Scratch home only.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "did not mention [$3] in: $2"; fi; }
nas() { if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1" "should not have mentioned [$3]"; else ok "$1"; fi; }

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'rm -rf "${SCRATCH:?}"' EXIT
export REEVE_HOME="$SCRATCH/home"
export REEVE_NO_CARETAKER=1
mkdir -p "$REEVE_HOME/state" "$REEVE_HOME/config"
unset CLAUDE_CODE_SESSION_ID REEVE_SESSION REEVE_NAME REEVE_HAND REEVE_BACKEND

STUB="$SCRATCH/root"
mkdir -p "$STUB/backends" "$STUB/harnesses"
cp -R "$ROOT/offices" "$STUB/offices"
# kill fails with hall's socket refusal unless STUB_KILL_OK is set.
cat > "$STUB/backends/stub.sh" <<'ADAPTER'
reeve_backend_stub_available()       { return 0; }
reeve_backend_stub_describe()        { printf 'stub backend\n'; }
reeve_backend_stub_create_endpoint() { printf 'stub:1\n'; }
reeve_backend_stub_launch()          { return 0; }
reeve_backend_stub_agent_state()     { printf 'alive\n'; }
reeve_backend_stub_attention_state() { printf 'settled\n'; }
reeve_backend_stub_wait_change()     { return 2; }
reeve_backend_stub_kill() {
  printf '%s\n' "$1" >> "$STUB_KILLS"
  [ -n "${STUB_KILL_OK:-}" ] && return 0
  echo "hall: tab close refused: it changes the server and no socket is named" >&2
  return 1
}
ADAPTER
export REEVE_ROOT="$STUB" STUB_KILLS="$SCRATCH/kills"

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_EDITOR=:
export GIT_AUTHOR_NAME=reeve-test GIT_AUTHOR_EMAIL=tester@example.invalid
export GIT_COMMITTER_NAME=reeve-test GIT_COMMITTER_EMAIL=tester@example.invalid

# scene <id>   a landed copy on fix/<id>, a finished hand at stub:<id>.
scene() {
  local id=$1
  repo="$SCRATCH/$id"; wt="$SCRATCH/$id.worktrees/w"
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  printf 'one\n' > "$repo/a.txt"; git -C "$repo" add -A >/dev/null; git -C "$repo" commit -qm init
  git -C "$repo" worktree add -q "$wt" -b "fix/$id" main
  mkdir -p "$REEVE_HOME/errands/$id"
  printf 'repo=%s\nworktree=%s\nbranch=fix/%s\nbase=main\nwrites=yes\nbackend=stub\ntarget=stub:%s\n' \
    "$repo" "$wt" "$id" "$id" > "$REEVE_HOME/state/$id.meta"
  printf 'done: finished\n' > "$REEVE_HOME/errands/$id/status"
  : > "$STUB_KILLS"
}
td() { OUT=$("$ROOT/bin/reeve-teardown" "$@" 2>"$SCRATCH/err"); RC=$?; ERR=$(cat "$SCRATCH/err"); }
meta() { sed -n "s/^$2=//p" "$REEVE_HOME/state/$1.meta" | tail -n 1; }

echo "--- 1. --dismiss-only, the kill refused ---"
scene one
td one --dismiss-only
eq  "1 it exits 1"                                         "$RC" 1
eq  "1 the kill was asked"                                 "$(cat "$STUB_KILLS")" "stub:one"
has "1 the backend's reason is said"                       "$ERR" "hall: tab close refused: it changes the server and no socket is named"
has "1 and what it could not close"                        "$ERR" "could not close the endpoint stub:one, so the record keeps it"
has "1 it says the session was not freed"                  "$ERR" "session not freed: could not close stub:one"
nas "1 never that it was"                                  "$OUT$ERR" "session freed"
nas "1 nor that it continued"                              "$ERR" "continuing"
eq  "1 the record keeps the endpoint"                      "$(meta one target)" "stub:one"
eq  "1 and the copy"                                       "$([ -d "$wt" ] && echo kept)" kept

echo "--- 2. --dismiss-only, the kill goes through ---"
STUB_KILL_OK=1 td one --dismiss-only
eq  "2 it exits 0"                                         "$RC" 0
has "2 and says the session was freed"                     "$OUT" "session freed"
eq  "2 the record's endpoint is cleared"                   "$(meta one target)" ""

echo "--- 3. a full teardown, the kill refused ---"
scene two
td two
eq  "3 a landed copy still tears down"                     "$RC" 0
eq  "3 and is removed"                                     "$([ -d "$wt" ] && echo kept || echo removed)" removed
has "3 the endpoint it could not close is said"            "$ERR" "could not close the endpoint stub:two, so the record keeps it"
eq  "3 and kept in the record"                             "$(meta two target)" "stub:two"
nas "3 never that it continued"                            "$ERR" "continuing"

echo "--- 4. a full teardown, the kill goes through ---"
scene three
STUB_KILL_OK=1 td three
eq  "4 it tears down"                                      "$RC" 0
eq  "4 and clears the endpoint"                            "$(meta three target)" ""

echo "--- 5. a sweep, the kill refused ---"
# The sweep reads a teardown's output only to say what it did: a landed copy
# removed with its kill refused is cleaned, and the endpoint it kept is said,
# never dropped behind `cleaned:`.
made() { printf 'branchMade=%s\n' "$(. "$ROOT/bin/reeve-lib.sh"; branch_birth "$repo" "fix/$1")" \
           >> "$REEVE_HOME/state/$1.meta"; }
scene four; made four
OUT=$("$ROOT/bin/reeve-teardown" --sweep "$repo" 2>&1); RC=$?
eq  "5 the sweep exits 0"                                  "$RC" 0
has "5 it cleans the landed copy"                          "$OUT" "cleaned: four"
has "5 and says the endpoint it kept"                      "$OUT" "kept endpoint: four stub:four: could not close its session, so the record keeps it"
eq  "5 once"                                               "$(printf '%s\n' "$OUT" | grep -c '^kept endpoint:')" 1
eq  "5 which the record keeps"                             "$(meta four target)" "stub:four"

echo "--- 6. a sweep, the kill goes through ---"
scene five; made five
OUT=$(STUB_KILL_OK=1 "$ROOT/bin/reeve-teardown" --sweep "$repo" 2>&1); RC=$?
has "6 it cleans the landed copy"                          "$OUT" "cleaned: five"
nas "6 and keeps no endpoint"                              "$OUT" "kept endpoint:"

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
