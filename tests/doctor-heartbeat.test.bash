#!/usr/bin/env bash
# reeve-doctor's `heartbeat` line. A reeve stays live, in reeve-listing and to
# every session_state reader, while its `seen` is inside session-stale. The
# statusline gauge writes it, and Claude Code re-runs a statusline only on
# events unless statusLine.refreshInterval sets a timer, so without one a reeve
# waiting on the liege reads gone after session-stale. The doctor says which:
#   1. a timer inside session-stale: ok, no warning
#   2. no timer: a warning, with the one-line fix
#   3. a timer not inside session-stale (config/session-stale honoured): warning
#   4. no statusline, or no settings file: a warning naming the gauge
#   5. a settings file it cannot parse: says so, never a guess
#   6. no claude on PATH: no line at all
#   7. it reads the settings and writes nothing to them
#
# claude, herdr and hall are fakes first on PATH. CLAUDE_CONFIG_DIR points at a
# scratch directory, so the liege's real settings are never read here.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "did not mention [$3] in: $2"; fi; }
nas() { if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1" "should not have mentioned [$3]"; else ok "$1"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "skip: python3 not on PATH, which the check reads settings with"; echo "passed=0 failed=0"; exit 0; }

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'rm -rf "${SCRATCH:?}"' EXIT
export REEVE_HOME="$SCRATCH/home"
export REEVE_NO_CARETAKER=1
export CLAUDE_CONFIG="$SCRATCH/claude.json"
export CLAUDE_CONFIG_DIR="$SCRATCH/claude"
unset CLAUDE_CODE_SESSION_ID REEVE_NAME REEVE_HAND REEVE_BACKEND REEVE_ROOT \
      HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_BIN_PATH \
      HERDR_SESSION REEVE_HERDR_SESSION \
      HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
      HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION
export REEVE_SESSION=doc-heartbeat
mkdir -p "$REEVE_HOME/state" "$REEVE_HOME/config" "$CLAUDE_CONFIG_DIR"
printf '{"projects": {}}\n' > "$CLAUDE_CONFIG"
SET="$CLAUDE_CONFIG_DIR/settings.json"

FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
printf '#!/usr/bin/env bash\necho "2.1.0 (Claude Code)"\n' > "$FAKE/claude"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/herdr"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/hall"
chmod +x "$FAKE/claude" "$FAKE/herdr" "$FAKE/hall"
export PATH="$FAKE:$PATH"

doctor() { "$ROOT/bin/reeve-doctor" 2>&1; }
# beat <doctor output>   the heartbeat line and its continuation lines
beat() { printf '%s\n' "$1" | awk '/^  heartbeat/ { on = 1; print; next } on && /^             / { print; next } { on = 0 }'; }
# warns <doctor output>   the verdict's count, 0 for ready
warns() { printf '%s\n' "$1" | awk '/^  ready$/ { print 0 } / thing\(s\) above want attention$/ { print $1 }'; }

echo "--- 1. a timer inside session-stale ---"
printf '{"statusLine":{"type":"command","command":"~/.claude/statusline.sh","padding":0,"refreshInterval":60}}\n' > "$SET"
out=$(doctor); b1=$(warns "$out")
has "1 says re-run every 60s while idle"                      "$(beat "$out")" "heartbeat  statusline re-run every 60s while idle, inside session-stale (900s)"
nas "1 no fix line"                                           "$(beat "$out")" "refreshInterval"
printf '1 said: %s\n' "$(beat "$out")"

echo "--- 2. no timer ---"
printf '{"statusLine":{"type":"command","command":"~/.claude/statusline.sh","padding":0}}\n' > "$SET"
out=$(doctor)
has "2 names the missing timer and the file"                  "$(beat "$out")" "statusline has no refreshInterval ($SET)"
has "2 says what it costs"                                    "$(beat "$out")" "reads gone and drops out of reeve-listing"
has "2 with the one-line fix"                                 "$(beat "$out")" 'fix it once: add "refreshInterval": 60 to statusLine there'
eq  "2 and counts it, one more than with the timer"           "$(warns "$out")" "$((b1 + 1))"
printf '2 said: %s\n' "$(beat "$out")"
for v in '"60"' 'true' '0' 'null'; do
  printf '{"statusLine":{"type":"command","command":"x","refreshInterval":%s}}\n' "$v" > "$SET"
  has "2 refreshInterval $v reads as none"                    "$(beat "$(doctor)")" "statusline has no refreshInterval"
done

echo "--- 3. a timer not inside session-stale ---"
printf '{"statusLine":{"type":"command","command":"x","refreshInterval":900}}\n' > "$SET"
out=$(doctor)
has "3 a timer at session-stale warns"                        "$(beat "$out")" "re-run every 900s, not inside session-stale (900s)"
eq  "3 and counts it"                                         "$(warns "$out")" "$((b1 + 1))"
printf '2000\n' > "$REEVE_HOME/config/session-stale"
has "3 config/session-stale honoured"                         "$(beat "$(doctor)")" "re-run every 900s while idle, inside session-stale (2000s)"
rm -f "$REEVE_HOME/config/session-stale"

echo "--- 4. no statusline, no settings file ---"
printf '{"model":"x"}\n' > "$SET"
out=$(doctor)
has "4 no statusline: names the gauge"                        "$(beat "$out")" "no statusline in $SET, so no gauge"
eq  "4 and counts it"                                         "$(warns "$out")" "$((b1 + 1))"
printf '{"statusLine":{"type":"command"}}\n' > "$SET"
has "4 a statusline with no command is none"                  "$(beat "$(doctor)")" "no statusline in $SET"
rm -f "$SET"
has "4 no settings file is none"                              "$(beat "$(doctor)")" "no statusline in $SET"

echo "--- 5. settings it cannot parse ---"
printf '{"statusLine": \n' > "$SET"
out=$(doctor)
has "5 says it could not read them"                           "$(beat "$out")" "could not read $SET, so whether a quiet reeve stays live is unknown"
eq  "5 and counts it"                                         "$(warns "$out")" "$((b1 + 1))"

echo "--- 6. no claude on PATH ---"
printf '{"statusLine":{"type":"command","command":"x"}}\n' > "$SET"
rm -f "$FAKE/claude"
# PATH without any real claude either: only the fakes and the system tools.
out=$(PATH="$FAKE:/usr/bin:/bin" "$ROOT/bin/reeve-doctor" 2>&1)
if PATH="$FAKE:/usr/bin:/bin" command -v claude >/dev/null 2>&1; then
  ok "6 (a claude sits in /usr/bin here: no-claude case not applicable)"
else
  nas "6 no heartbeat line"                                   "$out" "  heartbeat  "
fi
printf '#!/usr/bin/env bash\necho "2.1.0 (Claude Code)"\n' > "$FAKE/claude"; chmod +x "$FAKE/claude"

echo "--- 7. reads, never writes ---"
printf '{"statusLine":{"type":"command","command":"x"}}\n' > "$SET"
before=$(cksum < "$SET")
doctor >/dev/null
eq  "7 the settings are untouched"                            "$(cksum < "$SET")" "$before"
eq  "7 nothing else appears beside them"                      "$(ls "$CLAUDE_CONFIG_DIR")" "settings.json"

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
