#!/usr/bin/env bash
# bin/reeve-scrub-env: the one scrub an ad hoc run of a household script goes
# through. Every variable that names a live multiplexer server or reeve session
# is gone in the command it runs, what the caller puts back after it stays, and
# the command's exit status is its own, and it refuses a run with no throwaway
# REEVE_HOME. Nothing here touches a server or the real home: the command run
# is `env`, `sh` or `true`, and the live home is a fake HOME's .reeve.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "did not mention [$3] in: $2"; fi; }

S="$ROOT/bin/reeve-scrub-env"
# A throwaway home for every run that is not about the home, and a fake HOME
# whose .reeve stands for the live one, so nothing here reads the real home.
T=$(mktemp -d) && T=$(cd -P "$T" && pwd) || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/throw" "$T/fakehome/.reeve"
ln -s "$T/fakehome/.reeve" "$T/link"
export REEVE_HOME="$T/throw"

out=$(env HALL_ENV=1 HALL_PANE_ID=w7:p1 HALL_SOCKET_PATH=/live.sock HALL_TAB_ID=w7:t1 HALL_BIN_PATH=/bin/hall \
          HALL_WORKSPACE_ID=w7 HERDR_ENV=1 HERDR_PANE_ID=w1:p1 HERDR_SOCKET_PATH=/h.sock HERDR_BIN_PATH=/bin/herdr \
          REEVE_HALL_SOCKET=/x.sock REEVE_HALL_SESSION=dev REEVE_HERDR_SESSION=dev REEVE_BACKEND=hall \
          REEVE_SESSION=s1 REEVE_NAME=Aldric REEVE_HAND=one REEVE_ROOT=/r CLAUDE_CODE_SESSION_ID=abc \
          "$S" env | sed 's/=.*//' | grep -E '^(HALL_|HERDR_|REEVE_(HALL_|HERDR_|BACKEND$|SESSION$|NAME$|HAND$|ROOT$)|CLAUDE_CODE_SESSION_ID$)')
eq "1 every server and session variable is gone"       "$out" ''
eq "1 one a run needs stays: REEVE_HOME"               "$(REEVE_HOME=/tmp/h "$S" sh -c 'printf %s "$REEVE_HOME"')" /tmp/h
eq "1 and so does PATH"                                "$("$S" sh -c 'printf %s "${PATH:+set}"')" set
eq "1 what the caller puts back after it is kept"      "$(HALL_ENV=1 "$S" env HALL_BIN_PATH=/stub sh -c 'printf %s:%s "${HALL_ENV-}" "$HALL_BIN_PATH"')" ":/stub"
"$S" sh -c 'exit 7'; eq "2 the command's exit status is its own" "$?" 7
"$S" 2>/dev/null; eq "2 no command is a usage error"   "$?" 2
eq "2 --help prints its usage"                         "$("$S" --help | head -n 1 | cut -c1-30)" "Run a command with every varia"

# The live home: unset REEVE_HOME means ~/.reeve to every household script.
out=$(env -u REEVE_HOME HOME="$T/fakehome" "$S" sh -c 'echo ran' 2>"$T/err"); rc=$?
eq  "3 REEVE_HOME unset refuses, rc 2"                 "$rc:$out" "2:"
has "3 saying why, on stderr"                          "$(cat "$T/err")" "REEVE_HOME is not set, so the run would use the live home $T/fakehome/.reeve"
out=$(HOME="$T/fakehome" REEVE_HOME='' "$S" sh -c 'echo ran' 2>/dev/null); rc=$?
eq  "3 so does an empty one"                           "$rc:$out" "2:"
out=$(HOME="$T/fakehome" REEVE_HOME="$T/fakehome/.reeve" "$S" sh -c 'echo ran' 2>"$T/err"); rc=$?
eq  "3 the live home by name refuses"                  "$rc:$out" "2:"
has "3 naming it"                                      "$(cat "$T/err")" "is the live home"
eq  "3 so does it with a trailing slash"               "$(HOME="$T/fakehome" REEVE_HOME="$T/fakehome/.reeve/" "$S" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "3 and through a symlink to it"                    "$(HOME="$T/fakehome" REEVE_HOME="$T/link" "$S" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "3 and by a path with .. in it"                    "$(HOME="$T/fakehome" REEVE_HOME="$T/throw/../fakehome/.reeve" "$S" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "3 a throwaway home runs"                          "$(HOME="$T/fakehome" "$S" sh -c 'echo ran')" ran
# Put back after the scrub, through env, as its usage shows.
eq  "4 one put back through env runs"                  "$(env -u REEVE_HOME HOME="$T/fakehome" "$S" env REEVE_HOME="$T/throw" sh -c 'printf %s "$REEVE_HOME"')" "$T/throw"
eq  "4 the live one put back through env refuses"      "$(HOME="$T/fakehome" "$S" env REEVE_HOME="$T/fakehome/.reeve" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "4 as does env -u REEVE_HOME"                      "$(HOME="$T/fakehome" "$S" env -u REEVE_HOME sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "4 and env -i"                                     "$(HOME="$T/fakehome" "$S" env -i sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "4 the last REEVE_HOME= wins, as env's does"       "$(HOME="$T/fakehome" "$S" env REEVE_HOME="$T/throw" REEVE_HOME="$T/fakehome/.reeve" true 2>/dev/null; echo "rc=$?")" "rc=2"

# env forms it does not read refuse, rather than let the outer throwaway home
# vouch for a command whose env unsets it or points it at the live home.
for form in "-uREEVE_HOME" "-iv" "-vi" "-v REEVE_HOME=$T/fakehome/.reeve" \
            "-P /bin REEVE_HOME=$T/fakehome/.reeve" "-- REEVE_HOME=$T/fakehome/.reeve"; do
  # shellcheck disable=SC2086
  out=$(HOME="$T/fakehome" "$S" env $form sh -c 'echo ran' 2>"$T/err"); rc=$?
  eq  "5 env $form refuses, rc 2"                     "$rc:$out" "2:"
done
has "5 naming the option it did not read"              "$(cat "$T/err")" "env option -- is not one it reads"
eq  "5 the forms it reads still run"                  "$(HOME="$T/fakehome" "$S" env -u BAR FOO=1 sh -c 'echo ran' 2>/dev/null)" ran
eq  "5 a lone - still reads as env -i"                 "$(HOME="$T/fakehome" "$S" env - sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"

# env by path is env, and an env it runs is read too: either can unset the
# throwaway home or put the live one back.
E=$(command -v env)
eq  "6 env by path: -u REEVE_HOME refuses"             "$(HOME="$T/fakehome" "$S" "$E" -u REEVE_HOME sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 env by path: the live home put back refuses"    "$(HOME="$T/fakehome" "$S" "$E" REEVE_HOME="$T/fakehome/.reeve" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 env by path: an option it does not read refuses" "$(HOME="$T/fakehome" "$S" "$E" -uREEVE_HOME sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 env by path: a throwaway put back runs"         "$(env -u REEVE_HOME HOME="$T/fakehome" "$S" "$E" REEVE_HOME="$T/throw" sh -c 'printf %s "$REEVE_HOME"')" "$T/throw"
eq  "6 a nested env -u REEVE_HOME refuses"             "$(HOME="$T/fakehome" "$S" env REEVE_HOME="$T/throw" env -u REEVE_HOME sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 a nested env by path putting the live home back refuses" "$(HOME="$T/fakehome" "$S" env FOO=1 "$E" REEVE_HOME="$T/fakehome/.reeve" sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 a nested env -i refuses"                        "$(HOME="$T/fakehome" "$S" env "$E" -i sh -c 'echo ran' 2>/dev/null; echo "rc=$?")" "rc=2"
eq  "6 a nested env setting a throwaway runs"          "$(env -u REEVE_HOME HOME="$T/fakehome" "$S" env -u FOO env REEVE_HOME="$T/throw" sh -c 'printf %s "$REEVE_HOME"')" "$T/throw"
eq  "6 a variable named env is not a command"          "$(HOME="$T/fakehome" "$S" env -u env sh -c 'echo ran' 2>/dev/null)" ran
eq  "6 a word that only ends in env is not env"        "$(HOME="$T/fakehome" "$S" sh -c 'echo ran' myenv 2>/dev/null)" ran

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
