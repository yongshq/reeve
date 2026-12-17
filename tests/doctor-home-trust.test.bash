#!/usr/bin/env bash
# reeve-doctor's `home trust` line. Every claude hand is given its errand
# directory, inside the home, and claude asks about an added directory's
# repository at startup, so a home kept under git needs claude's trust. The
# doctor says which of three states it is in: NOT TRUSTED with the one-line fix,
# outside every trusted root; not trusted yet but under a root, so dispatch
# grants it; trusted. A plain home, in no repository, gets no line at all.
#
# claude, herdr and hall are fakes first on PATH, so nothing here runs a real
# one. CLAUDE_CONFIG points every check and grant at a scratch file, and
# REEVE_HOME at a scratch home, so nothing here reads or writes the liege's
# real trust.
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
export CLAUDE_CONFIG="$SCRATCH/claude.json"
unset CLAUDE_CODE_SESSION_ID REEVE_NAME REEVE_HAND REEVE_BACKEND REEVE_ROOT \
      HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_BIN_PATH \
      HERDR_SESSION REEVE_HERDR_SESSION \
      HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
      HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION
export REEVE_SESSION=doc-home-trust
mkdir -p "$REEVE_HOME/state" "$REEVE_HOME/config"
printf '{"projects": {}}\n' > "$CLAUDE_CONFIG"
ROOTS="$REEVE_HOME/config/trusted-roots"

FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
printf '#!/usr/bin/env bash\necho "2.1.0 (Claude Code)"\n' > "$FAKE/claude"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/herdr"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/hall"
chmod +x "$FAKE/claude" "$FAKE/herdr" "$FAKE/hall"
export PATH="$FAKE:$PATH"

trusted() { # trusted <repo> -> the config's hasTrustDialogAccepted for it
  python3 - "$CLAUDE_CONFIG" "$1" <<'PY'
import json,sys
print(json.load(open(sys.argv[1])).get('projects',{}).get(sys.argv[2],{}).get('hasTrustDialogAccepted'))
PY
}
doctor() { "$ROOT/bin/reeve-doctor" 2>&1; }

echo "--- 1. a plain home, in no repository: no trust line ---"
if git -C "$REEVE_HOME" rev-parse --git-dir >/dev/null 2>&1; then
  ok "1 (scratch sits inside a git repository here: plain-home case not applicable)"
else
  out=$(doctor)
  nas "1 no home trust line"                                  "$out" "home trust"
fi

git -C "$REEVE_HOME" init -q
git -C "$REEVE_HOME" -c user.email=reeve@example.invalid -c user.name=reeve \
    -c commit.gpgsign=false commit -q --allow-empty -m home
HOME_REAL=$(cd -P "$REEVE_HOME" && pwd)

echo "--- 2. a home under git, untrusted, outside every root ---"
cfg_before=$(cksum < "$CLAUDE_CONFIG")
out=$(doctor)
has "2 says NOT TRUSTED, naming the repository"             "$out" "home trust  NOT TRUSTED by claude ($HOME_REAL): every claude hand stops at a startup dialog"
has "2 with the one-line fix"                               "$out" "fix it once: reeve-trust --grant $HOME_REAL"
nas "2 and never claims dispatch grants it"                 "$out" "dispatch grants it"
eq  "2 the doctor grants nothing"                           "$(cksum < "$CLAUDE_CONFIG")" "$cfg_before"
printf '2 said: %s\n' "$(printf '%s\n' "$out" | grep 'home trust')"

echo "--- 3. the same home under a trusted root ---"
printf '%s\n' "$HOME_REAL" > "$ROOTS"
out=$(doctor)
has "3 says dispatch grants it, naming the root"            "$out" "home trust  not trusted yet, dispatch grants it (under $HOME_REAL)"
nas "3 and no NOT TRUSTED for the home"                     "$out" "NOT TRUSTED by claude ($HOME_REAL)"
nas "3 and no fix line for it"                              "$out" "fix it once: reeve-trust --grant $HOME_REAL"
eq  "3 the doctor still grants nothing"                     "$(trusted "$HOME_REAL")" None
eq  "3 the config is untouched"                             "$(cksum < "$CLAUDE_CONFIG")" "$cfg_before"
printf '3 said: %s\n' "$(printf '%s\n' "$out" | grep 'home trust')"

echo "--- 4. the home trusted ---"
rm -f "$ROOTS"
"$ROOT/bin/reeve-trust" --grant "$HOME_REAL" >/dev/null 2>&1
eq  "4 the scratch config now trusts the home"              "$(trusted "$HOME_REAL")" True
out=$(doctor)
has "4 says trusted by claude"                              "$out" "home trust  trusted by claude ($HOME_REAL)"
nas "4 and no NOT TRUSTED for the home"                     "$out" "NOT TRUSTED by claude ($HOME_REAL)"
printf '4 said: %s\n' "$(printf '%s\n' "$out" | grep 'home trust')"

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
