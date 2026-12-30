#!/usr/bin/env bash
# Which browser the household uses, and the liege's one pick of it:
#   1. browser_check's fallback order with no pick: Microsoft Edge Dev,
#      Microsoft Edge, Google Chrome, each in /Applications then
#      ~/Applications on macOS, the vendors' /opt paths on Linux; a pick in
#      config/browser-chrome wins; the refusal lists what it tried
#   2. reeve-browser choose: a name, a short name, a path, a .app path,
#      default; Safari and
#      Firefox refused; nothing written outside config/browser-chrome (no
#      viewing tool's settings); default with nothing detected records none
#      (config/browser-choice), never a non-path in browser-chrome, and a later
#      pick replaces it
#   3. setup_pending: browser until a pick or none is recorded, then nothing
#   4. reeve-doctor's browser section says setup is incomplete, and stops once
#      it is not; none by choice is reported as such, not as a warning
#   5. the first reeve session on a new machine: the session-start hook says
#      nothing to a startup with no trail, and the reeve-status listing
#      section 10 has every reeve run carries the setup line on stderr
#   6. choose while the shared browser runs: restarted on the pick when no
#      errand uses it, left running when one does; a start on another browser
#      than the last resets the profile
#
# Nothing here launches a browser: every app is an empty executable under a
# scratch system root (REEVE_BROWSER_ROOT) and a scratch HOME, so the machine's
# own browsers are never read, and section 6's browser is a small python server
# standing in for Chrome.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() {
  FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'
}
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got  [$2]
want [$3]"; fi; }
has() {
  if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1" "no [$3] in: $2"; fi
}
nas() {
  if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1" "has [$3] in: $2"; else ok "$1"; fi
}

real_home=$(cd "${HOME:-/nonexistent-home}" 2>/dev/null && pwd -P) || real_home=/nonexistent-home
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
case $SCRATCH in "$real_home"|"$real_home"/*) printf 'FAIL  refusing: scratch is inside the real home\n'; exit 1 ;; esac
trap 'rm -rf "${SCRATCH:?}"' EXIT
export REEVE_HOME="$SCRATCH/reeve"
export HOME="$SCRATCH/user"
export REEVE_BROWSER_ROOT="$SCRATCH/sys"
unset HERALD_HOME
mkdir -p "$REEVE_HOME/config" "$HOME" "$REEVE_BROWSER_ROOT"

# node, npx and uname as stubs first on PATH: a usable node on any machine, and
# the platform under test whatever this one is.
STUBS="$SCRATCH/stubs"; mkdir -p "$STUBS"
printf '#!/bin/sh\necho v22.12.0\n' > "$STUBS/node"
printf '#!/bin/sh\nexit 0\n' > "$STUBS/npx"
printf '#!/bin/sh\ncat "%s/os"\n' "$SCRATCH" > "$STUBS/uname"
chmod +x "$STUBS/node" "$STUBS/npx" "$STUBS/uname"
export PATH="$STUBS:$PATH"
os() { printf '%s\n' "$1" > "$SCRATCH/os"; }

lib() { "$BASH" -c '. "$1/bin/reeve-lib.sh"; shift; "$@"' _ "$ROOT" "$@"; }
check() { OUT=$(lib browser_check 2>&1); RC=$?; }
choose() { OUT=$("$ROOT/bin/reeve-browser" choose "$@" 2>&1); RC=$?; }
picked() { cat "$REEVE_HOME/config/browser-chrome" 2>/dev/null; }
exe() { mkdir -p "$(dirname "$1")" && printf '#!/bin/sh\n' > "$1" && chmod +x "$1"; }
app() { # app <dir> <name>   a macOS app bundle with its executable
  exe "$1/$2.app/Contents/MacOS/$2"; printf '%s\n' "$1/$2.app/Contents/MacOS/$2"
}
clean() { rm -rf "$REEVE_BROWSER_ROOT" "$HOME" "$REEVE_HOME/config/browser-chrome"; mkdir -p "$REEVE_BROWSER_ROOT" "$HOME"; }
SYSA="$REEVE_BROWSER_ROOT/Applications"
USRA="$HOME/Applications"

# --- 1. the fallback order ----------------------------------------------------
os Darwin; clean
check
eq  "1 macOS, nothing present: refuses" "$RC" 1
has "1 and names Edge Dev first, in /Applications" "$OUT" "tried $SYSA/Microsoft Edge Dev.app/Contents/MacOS/Microsoft Edge Dev,"
has "1 and ~/Applications too" "$OUT" "$USRA/Google Chrome.app/Contents/MacOS/Google Chrome"
has "1 and how to pick one" "$OUT" "reeve-browser choose <name|path>"
want=$(printf '%s\n' "Microsoft Edge Dev|$SYSA" "Microsoft Edge Dev|$USRA" "Microsoft Edge|$SYSA" \
  "Microsoft Edge|$USRA" "Google Chrome|$SYSA" "Google Chrome|$USRA" \
  | while IFS='|' read -r n d; do printf '%s/%s.app/Contents/MacOS/%s\n' "$d" "$n" "$n"; done)
eq  "1 macOS: the whole order" "$(lib browser_candidates)" "$want"

chrome_u=$(app "$USRA" "Google Chrome")
check; eq "1 Chrome in ~/Applications alone is found" "$OUT" "$chrome_u"
chrome_s=$(app "$SYSA" "Google Chrome")
check; eq "1 /Applications ahead of ~/Applications" "$OUT" "$chrome_s"
edge_u=$(app "$USRA" "Microsoft Edge")
check; eq "1 Edge ahead of Chrome, wherever each is" "$OUT" "$edge_u"
dev_s=$(app "$SYSA" "Microsoft Edge Dev")
check; eq "1 Edge Dev ahead of Edge" "$OUT" "$dev_s"
custom="$SCRATCH/custom/Some Chromium"; exe "$custom"
printf '%s\n' "$custom" > "$REEVE_HOME/config/browser-chrome"
check; eq "1 a pick in config/browser-chrome wins" "$OUT" "$custom"
printf '%s\n' "$SCRATCH/gone" > "$REEVE_HOME/config/browser-chrome"
check
eq  "1 a pick that is gone still refuses, never falls back" "$RC" 1
has "1 and names it" "$OUT" "config/browser-chrome names $SCRATCH/gone"

os Linux; clean
check
eq  "1 Linux, nothing present: refuses" "$RC" 1
has "1 Linux: the tried list, Edge Dev first" "$OUT" \
    "tried $REEVE_BROWSER_ROOT/opt/microsoft/msedge-dev/msedge, $REEVE_BROWSER_ROOT/opt/microsoft/msedge/msedge, $REEVE_BROWSER_ROOT/opt/google/chrome/chrome."
exe "$REEVE_BROWSER_ROOT/opt/google/chrome/chrome"
check; eq "1 Linux: Chrome alone" "$OUT" "$REEVE_BROWSER_ROOT/opt/google/chrome/chrome"
exe "$REEVE_BROWSER_ROOT/opt/microsoft/msedge/msedge"
check; eq "1 Linux: Edge ahead of Chrome" "$OUT" "$REEVE_BROWSER_ROOT/opt/microsoft/msedge/msedge"
exe "$REEVE_BROWSER_ROOT/opt/microsoft/msedge-dev/msedge"
check; eq "1 Linux: Edge Dev ahead of Edge" "$OUT" "$REEVE_BROWSER_ROOT/opt/microsoft/msedge-dev/msedge"

os Plan9; clean
check
eq  "1 an unknown platform: refuses" "$RC" 1
has "1 and says to pick by path" "$OUT" "reeve-browser choose <path>"

# --- 2. choose ------------------------------------------------------------------
os Darwin; clean
edge=$(app "$SYSA" "Microsoft Edge")
chrome=$(app "$USRA" "Google Chrome")
choose "Microsoft Edge"
eq  "2 by name: exit 0" "$RC" 0
eq  "2 by name: the executable recorded" "$(picked)" "$edge"
has "2 by name: says what it wrote" "$OUT" "workers   $edge (config/browser-chrome)"

choose chrome
eq  "2 a short name: Google Chrome, from ~/Applications" "$(picked)" "$chrome"
choose "Google Chrome.app"
eq  "2 a .app name" "$(picked)" "$chrome"
choose "$SYSA/Microsoft Edge.app"
eq  "2 a .app path: exit 0" "$RC" 0
eq  "2 a .app path: its executable recorded" "$(picked)" "$edge"
choose "$USRA/Google Chrome.app/"
eq  "2 a .app path with a trailing slash" "$(picked)" "$chrome"
choose "$SYSA/Microsoft Edge.app"
(cd "$USRA" && choose "Google Chrome.app/")
eq  "2 a relative .app path with a trailing slash" "$(picked)" "$chrome"
mkdir -p "$SCRATCH/Empty.app"
choose "$SCRATCH/Empty.app"
eq  "2 a .app with no executable: refused" "$RC" 1
has "2 and says where it looked" "$OUT" "has no executable at Contents/MacOS/Empty"
eq  "2 and the pick before it kept" "$(picked)" "$chrome"
custom="$SCRATCH/builds/chromium dev"; exe "$custom"
choose "$custom"
eq  "2 a path: taken as is" "$(picked)" "$custom"
choose "$SCRATCH/no-such"
eq  "2 a path that is not there: refused" "$RC" 1
eq  "2 and the pick before it kept" "$(picked)" "$custom"
choose Vivaldi
eq  "2 a name with no app: refused" "$RC" 1
has "2 and says where it looked" "$OUT" "no Vivaldi.app"

dev=$(app "$USRA" "Microsoft Edge Dev")
choose default
eq  "2 default: exit 0" "$RC" 0
eq  "2 default: the detected one recorded, Edge Dev first" "$(picked)" "$dev"
choose default --workers chrome
eq  "2 default takes nothing more" "$RC" 1

rm -f "$REEVE_HOME/config/browser-chrome"
for b in Safari Firefox "Firefox Developer Edition" "$SYSA/Firefox.app/Contents/MacOS/firefox"; do
  choose "$b"
  eq  "2 $b: refused" "$RC" 1
  has "2 $b: workers need a Chromium browser" "$OUT" "is not a Chromium browser, so the hands cannot drive it: workers need a Chromium browser"
  has "2 $b: viewing belongs to the viewing tool" "$OUT" "A browser for viewing pages only belongs in the viewing tool's own setting"
done
eq  "2 refusals wrote nothing" "$(picked)" ""
choose chrome --workers edge
eq  "2 --workers is gone: refused" "$RC" 1
has "2 --workers is gone: said" "$OUT" "unknown option '--workers'"
choose chrome edge
eq  "2 two browsers: refused" "$RC" 1
choose
eq  "2 nothing named: refused" "$RC" 1
eq  "2 and nothing written" "$(picked)" ""

# Nothing outside config/: no viewing tool's settings are written.
mkdir -p "$HOME/.herald" "$HOME/.claude/skills/herald"
printf '{"browser": "Safari"}\n' > "$HOME/.herald/config.json"
cp "$HOME/.herald/config.json" "$SCRATCH/before.json"
choose edge
eq  "2 a viewing tool's config left byte for byte" "$(cmp -s "$SCRATCH/before.json" "$HOME/.herald/config.json" && echo same)" same
nas "2 and not mentioned" "$OUT" "herald"
eq  "2 only the pick written" "$(ls "$REEVE_HOME/config")" "browser-chrome"
rm -rf "$HOME/.herald" "$HOME/.claude"

# default with nothing detected: no household browser, by choice.
saved=$(picked)
rm -rf "$SYSA" "$USRA"
rm -f "$REEVE_HOME/config/browser-chrome"
OUT=$("$ROOT/bin/reeve-browser" status 2>&1)
has "2 nothing detected: setup offers default as no browser" "$OUT" "or choose default for no browser for workers (none detected"
nas "2 nothing detected: never offers to keep a default it lacks" "$OUT" "to keep"
choose default
eq  "2 default, nothing detected: exit 0" "$RC" 0
eq  "2 default, nothing detected: no path recorded" "$(picked)" ""
eq  "2 default, nothing detected: browser-chrome absent" "$([ -e "$REEVE_HOME/config/browser-chrome" ] && echo there)" ""
eq  "2 default, nothing detected: none recorded" "$(cat "$REEVE_HOME/config/browser-choice" 2>/dev/null)" none
has "2 and says so" "$OUT" "workers   none, by choice (config/browser-choice)"
eq  "2 none: setup settled" "$(lib setup_pending)" ""
check
eq  "2 none: browser_check refuses" "$RC" 1
has "2 none: by choice" "$OUT" "by choice, config/browser-choice says none"
OUT=$("$ROOT/bin/reeve-browser" status 2>&1)
has "2 none: status choice line" "$OUT" "choice    none, by choice (config/browser-choice)"
has "2 none: status browser line" "$OUT" "browser   none: by choice"
# A browser installed later is not taken without a pick.
edge=$(app "$SYSA" "Microsoft Edge")
check
eq  "2 none stands with a browser installed later" "$RC" 1
choose edge
eq  "2 a later pick: recorded" "$(picked)" "$edge"
eq  "2 a later pick: none marker gone" "$([ -e "$REEVE_HOME/config/browser-choice" ] && echo there)" ""
# And default with one detected replaces none too.
printf 'none\n' > "$REEVE_HOME/config/browser-choice"; rm -f "$REEVE_HOME/config/browser-chrome"
choose default
eq  "2 default with one detected: recorded" "$(picked)" "$edge"
eq  "2 default with one detected: none marker gone" "$([ -e "$REEVE_HOME/config/browser-choice" ] && echo there)" ""
rm -rf "$SYSA"
dev=$(app "$USRA" "Microsoft Edge Dev")
edge=$(app "$SYSA" "Microsoft Edge")
chrome=$(app "$USRA" "Google Chrome")
printf '%s\n' "$saved" > "$REEVE_HOME/config/browser-chrome"

OUT=$("$ROOT/bin/reeve-browser" status 2>&1)
has "2 status: a pick recorded" "$OUT" "choice    recorded in config/browser-chrome"
has "2 status: the browser it resolves to" "$OUT" "browser   $edge"
rm -f "$REEVE_HOME/config/browser-chrome"
OUT=$("$ROOT/bin/reeve-browser" status 2>&1)
has "2 status: none recorded" "$OUT" "choice    none recorded: setup incomplete"
has "2 status: and the default it would keep" "$OUT" "or choose default to keep Microsoft Edge Dev"

# --- 3. setup_pending -----------------------------------------------------------
eq "3 no pick: browser pending" "$(lib setup_pending)" browser
printf '%s\n' "$edge" > "$REEVE_HOME/config/browser-chrome"
eq "3 a pick: nothing pending" "$(lib setup_pending)" ""

# --- 4. reeve-doctor ------------------------------------------------------------
FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
printf '#!/usr/bin/env bash\necho "2.1.0 (Claude Code)"\n' > "$FAKE/claude"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/herdr"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/hall"
chmod +x "$FAKE/claude" "$FAKE/herdr" "$FAKE/hall"
export CLAUDE_CONFIG="$SCRATCH/claude.json" CLAUDE_CONFIG_DIR="$SCRATCH/claude"
mkdir -p "$CLAUDE_CONFIG_DIR"; printf '{"projects": {}}\n' > "$CLAUDE_CONFIG"
doctor() { PATH="$FAKE:$PATH" "$ROOT/bin/reeve-doctor" 2>&1 | sed -n '/household browser/,/^backends/p'; }
rm -f "$REEVE_HOME/config/browser-chrome"
OUT=$(doctor)
has "4 doctor: setup incomplete in the browser section" "$OUT" "SETUP       setup incomplete: browser; ask the liege which browser to use"
has "4 doctor: the browser it would use meanwhile" "$OUT" "chrome      $dev"
printf '%s\n' "$edge" > "$REEVE_HOME/config/browser-chrome"
OUT=$(doctor)
nas "4 doctor: a pick recorded, no setup line" "$OUT" "setup incomplete"
has "4 doctor: the pick used" "$OUT" "chrome      $edge"
rm -f "$REEVE_HOME/config/browser-chrome"; printf 'none\n' > "$REEVE_HOME/config/browser-choice"
OUT=$(doctor)
nas "4 doctor: none by choice, no setup line" "$OUT" "setup incomplete"
has "4 doctor: none by choice, said" "$OUT" "none        by choice (config/browser-choice)"
nas "4 doctor: none by choice is no warning" "$OUT" "UNAVAILABLE"
rm -f "$REEVE_HOME/config/browser-choice"

# --- 5. the first reeve session on a new machine --------------------------------
# A fresh home, no trail, the hook's startup: the hook says nothing (it cannot
# tell a reeve's first session from any other), and the listing section 10 has
# every reeve run at start says what setup is owed.
unset CLAUDE_CODE_SESSION_ID REEVE_HAND REEVE_NAME \
  HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID \
  REEVE_BACKEND HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
  HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION
NEWHOME="$SCRATCH/newhome"; mkdir -p "$NEWHOME"
hookin=$(printf '{"session_id": "first-sid", "transcript_path": "%s/t.jsonl", "cwd": "%s", "hook_event_name": "SessionStart", "source": "startup"}' "$SCRATCH" "$ROOT")
OUT=$(printf '%s' "$hookin" | REEVE_HOME="$NEWHOME" "$ROOT/bin/reeve-session-start" 2>&1)
eq  "5 startup, no trail: the hook says nothing" "$OUT" ""
eq  "5 fresh home: setup pending" "$(REEVE_HOME="$NEWHOME" lib setup_pending)" browser
for l in --all "" --orphans; do
  ERR=$(REEVE_HOME="$NEWHOME" REEVE_SESSION=first-sid "$ROOT/bin/reeve-status" $l 2>&1 >/dev/null)
  has "5 reeve-status ${l:-bare}: the setup line on stderr" "$ERR" "reeve: Setup incomplete: browser. Every reply carries a Complete setup item in Waiting on you, under General:"
  has "5 reeve-status ${l:-bare}: and how to settle it" "$ERR" "reeve-browser choose <name|path>, or choose default"
done
STD=$(REEVE_HOME="$NEWHOME" REEVE_SESSION=first-sid "$ROOT/bin/reeve-status" --all 2>/dev/null)
nas "5 never on stdout, where a filter would eat it" "$STD" "Setup incomplete"
ERR=$(REEVE_HOME="$NEWHOME" REEVE_SESSION=first-sid "$ROOT/bin/reeve-status" --all --no-wake 2>&1 >/dev/null)
nas "5 --no-wake: a script's listing says nothing of it" "$ERR" "Setup incomplete"
mkdir -p "$NEWHOME/config"; printf 'none\n' > "$NEWHOME/config/browser-choice"
ERR=$(REEVE_HOME="$NEWHOME" REEVE_SESSION=first-sid "$ROOT/bin/reeve-status" --all 2>&1 >/dev/null)
nas "5 settled: the listing stops saying it" "$ERR" "Setup incomplete"

# --- 6. choose while the shared browser runs ------------------------------------
if ! command -v python3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1 \
   || { ! command -v lsof >/dev/null 2>&1 && ! command -v ss >/dev/null 2>&1; }; then
  ok "6 restart on choose (skipped: needs python3, curl, and lsof or ss)"
else
  # Two stand-in browsers: a python server answering /json/version, exec'd so it
  # keeps the pid it was started with, as Chrome does.
  cat > "$SCRATCH/devtools.py" <<'PY'
import http.server, json, sys
port = next(int(a.split("=", 1)[1]) for a in sys.argv if a.startswith("--remote-debugging-port="))
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"Browser": "Fake/1",
                           "webSocketDebuggerUrl": "ws://127.0.0.1:%d/devtools/browser/x" % port}).encode()
        self.send_response(200); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
  fake_a="$SCRATCH/fakes/a/chrome"; fake_b="$SCRATCH/fakes/b/chrome"
  for f in "$fake_a" "$fake_b"; do
    mkdir -p "$(dirname "$f")"
    printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$SCRATCH/devtools.py" > "$f"; chmod +x "$f"
  done
  SB="$SCRATCH/sb"; mkdir -p "$SB/config" "$SB/state"
  port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  printf '%s\n' "$port" > "$SB/config/browser-port"
  bpid() { cat "$SB/state/browser/pid" 2>/dev/null; }
  trap 'REEVE_HOME="$SB" "$ROOT/bin/reeve-browser" stop >/dev/null 2>&1; rm -rf "${SCRATCH:?}"' EXIT
  REEVE_HOME="$SB" lib browser_shared_ensure "$fake_a" >/dev/null
  pa=$(bpid)
  [ -n "$pa" ] && ok "6 the shared browser runs on the first" || bad "6 the shared browser runs on the first"
  mkdir -p "$SB/state/browser/profile/Kept"
  OUT=$(REEVE_HOME="$SB" "$ROOT/bin/reeve-browser" choose "$fake_a" 2>&1)
  has "6 the same browser picked: left alone" "$OUT" "shared    already running it"
  eq  "6 and not restarted" "$(bpid)" "$pa"

  # Used by an errand: left running, the switch at its next start.
  printf 'browserMode=shared\nbrowserHeld=%s\n' "$$" > "$SB/state/user1.meta"
  OUT=$(REEVE_HOME="$SB" "$ROOT/bin/reeve-browser" choose "$fake_b" 2>&1); RC=$?
  eq  "6 in use: exit 0" "$RC" 0
  has "6 in use: said, naming the errand" "$OUT" "shared    still running $fake_a for user1: the switch takes effect at its next start"
  eq  "6 in use: not restarted" "$(bpid)" "$pa"
  eq  "6 in use: the pick recorded all the same" "$(cat "$SB/config/browser-chrome")" "$fake_b"

  # None picked while an errand uses it: left running, and said not to restart.
  OUT=$(REEVE_HOME="$SB" REEVE_BROWSER_ROOT="$SCRATCH/empty" HOME="$SCRATCH/empty" "$ROOT/bin/reeve-browser" choose default 2>&1); RC=$?
  eq  "6 none in use: exit 0" "$RC" 0
  has "6 none in use: left running, not restarted" "$OUT" "shared    left running for user1; stops once no errand uses it and is not restarted"
  nas "6 none in use: no next start promised" "$OUT" "next start"
  eq  "6 none in use: not restarted" "$(bpid)" "$pa"

  # No errand on it: restarted on the pick, on a fresh profile.
  rm -f "$SB/state/user1.meta"
  printf '%s\n' "$fake_a" > "$SB/config/browser-chrome"
  OUT=$(REEVE_HOME="$SB" "$ROOT/bin/reeve-browser" choose "$fake_b" 2>&1); RC=$?
  eq  "6 unused: exit 0" "$RC" 0
  has "6 unused: restarted on the pick" "$OUT" "shared    restarted on the pick at http://127.0.0.1:$port"
  pb=$(bpid)
  [ -n "$pb" ] && [ "$pb" != "$pa" ] && ok "6 as a new process" || bad "6 as a new process" "$pa $pb"
  if kill -0 "$pa" 2>/dev/null; then bad "6 the old one stopped"; else ok "6 the old one stopped"; fi
  has "6 running the pick" "$(ps -ww -o command= -p "$pb")" "--user-data-dir=$SB/state/browser/profile"
  eq  "6 recorded as the last start" "$(cat "$SB/state/browser/chrome")" "$fake_b"
  eq  "6 another browser: the profile reset" "$([ -e "$SB/state/browser/profile/Kept" ] && echo kept)" ""

  # The same browser again after it stopped: its profile kept, only Default/ emptied.
  mkdir -p "$SB/state/browser/profile/Kept"
  REEVE_HOME="$SB" "$ROOT/bin/reeve-browser" stop >/dev/null 2>&1
  REEVE_HOME="$SB" lib browser_shared_ensure "$fake_b" >/dev/null
  eq  "6 the same browser: the profile kept" "$([ -e "$SB/state/browser/profile/Kept" ] && echo kept)" kept

  # None picked with nobody on it: stopped.
  pc=$(bpid)
  OUT=$(REEVE_HOME="$SB" REEVE_BROWSER_ROOT="$SCRATCH/empty" HOME="$SCRATCH/empty" "$ROOT/bin/reeve-browser" choose default 2>&1)
  has "6 none: the running one stopped" "$OUT" "shared    stopped: no household browser now"
  if kill -0 "$pc" 2>/dev/null; then bad "6 none: no process left"; else ok "6 none: no process left"; fi
fi

printf '\npassed=%s failed=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
