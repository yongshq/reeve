#!/usr/bin/env bash
# reeve-doctor's `heartbeat` line. A reeve stays live, in reeve-listing and to
# every session_state reader, while its `seen` is inside session-stale. The
# statusline gauge writes it, and Claude Code re-runs a statusline only on
# events unless statusLine.refreshInterval sets a timer, so without one a reeve
# waiting on the liege reads gone after session-stale. The doctor says which:
#   1. a timer at most half of session-stale: ok, no warning, names the file
#   2. no timer: a warning, with the one-line fix, its value derived from
#      session-stale (half of it, capped at 60, at least 1)
#   3. a timer more than half of session-stale (config/session-stale
#      honoured): warning, with that exact value
#   4. no statusline, or no settings file: a warning naming the gauge
#   5. a settings file it cannot parse: says so, never a guess
#   6. no claude on PATH: no line at all
#   7. it reads the settings and writes nothing to them
#   8. a refreshInterval no timer can use (Infinity, NaN): says so with the
#      fix, never a shell error, never "could not read"; a huge finite one is
#      still a number, judged against session-stale like any other
#   9. project settings in this directory outrank the user's, project local
#      first, found at the repository root (the main checkout's for a worktree)
#  10. a session-stale under 2s, inside whose half no refreshInterval fits:
#      names config/session-stale as the fix, never a value that still warns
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

# The doctor reads this directory's project settings, so it runs from one the
# test owns, never the clone's own, and git looks no higher than the scratch.
export GIT_CEILING_DIRECTORIES="$SCRATCH"
PROJ="$SCRATCH/proj"; mkdir -p "$PROJ"
doctor() { (cd "${1:-$PROJ}" && "$ROOT/bin/reeve-doctor" 2>&1); }
stale() { printf '%s\n' "$1" > "$REEVE_HOME/config/session-stale"; }
# beat <doctor output>   the heartbeat line and its continuation lines
beat() { printf '%s\n' "$1" | awk '/^  heartbeat/ { on = 1; print; next } on && /^             / { print; next } { on = 0 }'; }
# warns <doctor output>   the verdict's count, 0 for ready
warns() { printf '%s\n' "$1" | awk '/^  ready$/ { print 0 } / thing\(s\) above want attention$/ { print $1 }'; }

sl() { printf '{"statusLine":{"type":"command","command":"x","refreshInterval":%s}}\n' "$1" > "${2:-$SET}"; }

echo "--- 1. a timer at most half of session-stale ---"
printf '{"statusLine":{"type":"command","command":"~/.claude/statusline.sh","padding":0,"refreshInterval":60}}\n' > "$SET"
out=$(doctor); b1=$(warns "$out")
has "1 says re-run every 60s while idle"                      "$(beat "$out")" "heartbeat  statusline re-run every 60s while idle, inside half of session-stale (900s)"
has "1 names the file it read"                                "$(beat "$out")" "read from $SET"
nas "1 no fix line"                                           "$(beat "$out")" "refreshInterval"
sl 450; has "1 exactly half is ok"                            "$(beat "$(doctor)")" "re-run every 450s while idle"
# No cap but half of session-stale: a long one takes a long timer.
stale 200000; sl 90000
has "1 90000 inside half of session-stale 200000 is ok"       "$(beat "$(doctor)")" "re-run every 90000s while idle, inside half of session-stale (200000s)"
rm -f "$REEVE_HOME/config/session-stale"
printf '1 said: %s\n' "$(beat "$out")"

echo "--- 2. no timer ---"
printf '{"statusLine":{"type":"command","command":"~/.claude/statusline.sh","padding":0}}\n' > "$SET"
out=$(doctor)
has "2 names the missing timer and the file"                  "$(beat "$out")" "statusline has no refreshInterval ($SET)"
has "2 says what it costs"                                    "$(beat "$out")" "reads gone and drops out of reeve-listing"
has "2 with the one-line fix"                                 "$(beat "$out")" 'fix it once: add "refreshInterval": 60 to statusLine there'
for p in '60 30' '61 30' '3 1' '2 1' '119 59' '1000 60'; do
  stale "${p% *}"
  has "2 session-stale ${p% *}: the fix says ${p#* }"           "$(beat "$(doctor)")" "add \"refreshInterval\": ${p#* } to statusLine"
done
# The advice, taken, is ok: the review's case of session-stale 60, where a
# fixed 60 was advised and then warned about.
stale 60; sl 30
has "2 the advised value, set, is ok"                         "$(beat "$(doctor)")" "re-run every 30s while idle, inside half of session-stale (60s)"
rm -f "$REEVE_HOME/config/session-stale"
eq  "2 and counts it, one more than with the timer"           "$(warns "$out")" "$((b1 + 1))"
printf '2 said: %s\n' "$(beat "$out")"
for v in '"60"' 'true' '0' 'null'; do
  printf '{"statusLine":{"type":"command","command":"x","refreshInterval":%s}}\n' "$v" > "$SET"
  has "2 refreshInterval $v reads as none"                    "$(beat "$(doctor)")" "statusline has no refreshInterval"
done

echo "--- 3. a timer more than half of session-stale ---"
sl 900
out=$(doctor)
has "3 a timer at session-stale warns"                        "$(beat "$out")" "re-run every 900s, more than half of session-stale (900s)"
has "3 with the exact value"                                  "$(beat "$out")" 'Set "refreshInterval": 60'
has "3 and the file"                                          "$(beat "$out")" "in statusLine in $SET"
eq  "3 and counts it"                                         "$(warns "$out")" "$((b1 + 1))"
for v in 451 450.5 899 899.9; do
  sl "$v"; has "3 $v with session-stale 900 warns"            "$(beat "$(doctor)")" "re-run every ${v}s, more than half"
done
stale 2000; sl 900
has "3 config/session-stale honoured"                         "$(beat "$(doctor)")" "re-run every 900s while idle, inside half of session-stale (2000s)"
stale 1000; sl 900
has "3 its fix capped at 60"                                  "$(beat "$(doctor)")" 'Set "refreshInterval": 60'
stale 100; sl 90
has "3 its fix half of a short session-stale"                 "$(beat "$(doctor)")" 'Set "refreshInterval": 50'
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

echo "--- 8. a refreshInterval no timer can use ---"
for v in 1e400 Infinity -Infinity NaN; do
  sl "$v"; out=$(doctor)
  has "8 $v: not a usable number"                             "$(beat "$out")" "is not a usable"
  has "8 $v: with the fix"                                    "$(beat "$out")" 'Set "refreshInterval": 60 in statusLine there'
  nas "8 $v: no shell error"                                  "$out" "integer expression"
  nas "8 $v: not called unreadable"                           "$out" "could not read"
  eq  "8 $v: counted once"                                    "$(warns "$out")" "$((b1 + 1))"
done
sl 86400; has "8 a day is still a number"                     "$(beat "$(doctor)")" "re-run every 86400s, more than half"
# Huge but finite is still a number of seconds: no cap but half of
# session-stale, so these are slow against 900, never unusable.
for p in '86401 86401' '100000000000000000000 100000000000000000000' '1e20 100000000000000000000'; do
  sl "${p% *}"; out=$(doctor)
  has "8 ${p% *} is a number, more than half"                 "$(beat "$out")" "re-run every ${p#* }s, more than half"
  nas "8 ${p% *}: not called unusable"                        "$(beat "$out")" "is not a usable"
  nas "8 ${p% *}: no shell error"                             "$out" "integer expression"
done

echo "--- 9. project settings outrank the user's ---"
sl 900
mkdir -p "$PROJ/.claude"
printf '{"model":"x"}\n' > "$PROJ/.claude/settings.json"
has "9 a project file without statusLine leaves the user's"  "$(beat "$(doctor)")" "re-run every 900s, more than half"
sl 60 "$PROJ/.claude/settings.json"
out=$(beat "$(doctor)")
has "9 shared project statusLine wins"                        "$out" "re-run every 60s while idle"
has "9 and is named"                                          "$out" "read from $PROJ/.claude/settings.json"
sl 900 "$PROJ/.claude/settings.local.json"
has "9 project local outranks shared"                         "$(beat "$(doctor)")" "in statusLine in $PROJ/.claude/settings.local.json"
rm -rf "$PROJ/.claude"
if command -v git >/dev/null 2>&1; then
  R="$SCRATCH/repo"; mkdir -p "$R/sub/.claude" "$R/.claude"
  git -C "$R" init -q && git -C "$R" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  sl 900 "$R/sub/.claude/settings.json"
  sl 30  "$R/.claude/settings.local.json"
  out=$(beat "$(doctor "$R/sub")")
  has "9 in a subdirectory, local at the repository root wins" "$out" "read from $R/.claude/settings.local.json"
  rm -f "$R/.claude/settings.local.json"
  has "9 without it, the shared file of this directory"       "$(beat "$(doctor "$R/sub")")" "in statusLine in $R/sub/.claude/settings.json"
  sl 30 "$R/.claude/settings.local.json"
  git -C "$R" worktree add -q "$SCRATCH/wt" -b wt 2>/dev/null
  has "9 a worktree reads local from the main checkout"       "$(beat "$(doctor "$SCRATCH/wt")")" "read from $R/.claude/settings.local.json"
else
  ok "9 (no git: repository cases not applicable)"
fi
rm -f "$CLAUDE_CONFIG_DIR/settings.json"

echo "--- 10. a session-stale too short for any refreshInterval ---"
# The least refreshInterval is 1s, and 2*1 > session-stale under 2, so any
# value advised would warn again: the fix is session-stale itself.
for st in 1 0; do
  stale "$st"
  for setup in 'sl 1' 'sl 900' 'sl Infinity' 'unset' 'none'; do
    case $setup in
      unset) printf '{"statusLine":{"type":"command","command":"x"}}\n' > "$SET" ;;
      none)  printf '{"model":"x"}\n' > "$SET" ;;
      *)     $setup ;;
    esac
    out=$(doctor); b=$(beat "$out")
    has "10 stale $st, $setup: too short for any refreshInterval" "$b" "session-stale (${st}s) is too short for any refreshInterval"
    has "10 stale $st, $setup: names config/session-stale"     "$b" "$REEVE_HOME/config/session-stale"
    nas "10 stale $st, $setup: advises no refreshInterval value" "$b" '"refreshInterval": '
    eq  "10 stale $st, $setup: counted once"                   "$(warns "$out")" "$((b1 + 1))"
  done
done
printf '10 said: %s\n' "$b"
stale 2; sl 1
has "10 session-stale 2 takes a 1s timer"                     "$(beat "$(doctor)")" "re-run every 1s while idle, inside half of session-stale (2s)"
rm -f "$REEVE_HOME/config/session-stale" "$SET"

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
