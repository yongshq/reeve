#!/usr/bin/env bash
# bin/reeve-scrub-env: the one scrub an ad hoc run of a household script goes
# through. Every variable that names a live multiplexer server or reeve session
# is gone in the command it runs, what the caller puts back after it stays, and
# the command's exit status is its own. Nothing here touches a server: the
# command run is `env` or `sh`.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }

S="$ROOT/bin/reeve-scrub-env"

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

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
