#!/usr/bin/env bash
# Run every test. Colocated with the code they cover, as the repo convention.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
# The scrub refuses the live home, so a run with no throwaway REEVE_HOME gets
# one made here, and says where, rather than every suite refusing.
if ! "$ROOT/bin/reeve-scrub-env" true 2>/dev/null; then
  REEVE_HOME=$(mktemp -d) || { printf 'could not make a throwaway REEVE_HOME\n' >&2; exit 1; }
  export REEVE_HOME
  printf 'REEVE_HOME was unset or the live home, so this run uses %s\n' "$REEVE_HOME"
fi
# Each suite through the scrub, so none inherits the pane it was started from:
# a hall or herdr pane's server, or a reeve's session. A suite that needs one
# sets its own.
for t in "$ROOT"/tests/*.test.bash; do
  printf '\n=== %s ===\n' "$(basename "$t")"
  "$ROOT/bin/reeve-scrub-env" bash "$t" || fail=$((fail+1))
done
printf '\n=== shell syntax ===\n'
for f in "$ROOT"/bin/* "$ROOT"/backends/*.sh "$ROOT"/install.sh; do
  [ -f "$f" ] || continue
  if bash -n "$f" 2>/dev/null; then printf 'ok    %s\n' "$(basename "$f")"
  else printf 'FAIL  %s\n' "$(basename "$f")"; fail=$((fail+1)); fi
done
printf '\n=== adapter drift ===\n'
if out=$("$ROOT/bin/reeve-adapters" --check 2>&1) && [ -z "$out" ]; then
  printf 'ok    adapters match their method files\n'
else
  printf '%s\n' "$out"; fail=$((fail+1))
fi
printf '\n'
[ "$fail" -eq 0 ] && printf 'ALL GREEN\n' || printf '%s suite(s) failed\n' "$fail"
[ "$fail" -eq 0 ]
