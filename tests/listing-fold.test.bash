#!/usr/bin/env bash
# A listing shows what is still open and folds the finished, cleaned errands
# into one line. On a home of five hundred finished errands `reeve-status
# --all` took over a minute, because every row was reconciled and read cell by
# cell although nothing about a finished, cleaned errand can change. Each case
# below is one half of that promise: what folds, what never does, that a fold
# asks no backend, that the cache behind it gives way the moment a log grows,
# and that the notifications a listing delivers are still delivered.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
ck() { # ck <name> <want> <got>
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      want: %s\n      got:  %s\n' "$1" "$2" "$3"; fi
}
has() { # has <name> <needle> <haystack>
  case $3 in *"$2"*) PASS=$((PASS+1)); printf 'ok    %s\n' "$1" ;;
  *) FAIL=$((FAIL+1)); printf 'FAIL  %s\n      want to find: %s\n      in: %s\n' "$1" "$2" "$3" ;; esac
}
hasnt() { # hasnt <name> <needle> <haystack>
  case $3 in *"$2"*) FAIL=$((FAIL+1)); printf 'FAIL  %s\n      did not want: %s\n      in: %s\n' "$1" "$2" "$3" ;;
  *) PASS=$((PASS+1)); printf 'ok    %s\n' "$1" ;; esac
}

SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
trap 'rm -rf "$SCRATCH"' EXIT
export REEVE_HOME="$SCRATCH/home"
mkdir -p "$REEVE_HOME/state"
export REEVE_SESSION=me REEVE_ROOT="$ROOT"
CALLS="$SCRATCH/calls"

# A backend stub that writes down every call, beside a copy of the script, since
# reeve-status calls its siblings by its own directory.
STUB="$SCRATCH/bin"
mkdir -p "$STUB"
cp "$ROOT/bin/reeve-status" "$ROOT/bin/reeve-lib.sh" "$ROOT/bin/reeve-harness" "$STUB/"
cat > "$STUB/reeve-backend" <<X
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
case \${2:-} in
  agent_state)     printf 'alive\n' ;;
  attention_state) printf 'working\n' ;;
esac
X
chmod +x "$STUB/reeve-backend"
st() { bash "$STUB/reeve-status" "$@"; }
calls() { if [ -f "$CALLS" ]; then grep -c . "$CALLS" | tr -d ' '; else printf '0\n'; fi; }

seed() { # seed <id> <status log> [key=value ...]
  local id=$1 log=$2; shift 2
  mkdir -p "$REEVE_HOME/errands/$id"
  printf '%b' "$log" > "$REEVE_HOME/errands/$id/status"
  printf 'office=mason\nrepo=/nowhere\nsession=me\nreeve=Aldric\n' > "$REEVE_HOME/state/$id.meta"
  for kv in "$@"; do printf '%s\n' "$kv" >> "$REEVE_HOME/state/$id.meta"; done
}
CLEANED='dispatched=2026-10-01T10:00:00 target= tornDown=2026-10-01T12:00:00'

printf '\n--- what folds and what stays ---\n'

# shellcheck disable=SC2086 # CLEANED: three key=value words on purpose
seed fin-done 'working: started\ndone: built\n' $CLEANED
# shellcheck disable=SC2086
seed fin-failed 'working: started\nfailed: broke\n' $CLEANED
# shellcheck disable=SC2086
seed asked 'working: started\nneeds-decision [key=q]: which base?\ndone: built\n' $CLEANED
# shellcheck disable=SC2086
seed cleaned-working 'working: started\n' $CLEANED
seed kept-copy 'done: built\n' dispatched=2026-10-01T10:00:00 target=
seed live 'working: started\n' dispatched=2026-10-01T10:00:00 target=%1 backend=herdr
seed never 'working: started\n'
# A record with no lines at all still has a row, as it always had.
: > "$REEVE_HOME/state/blank.meta"

out=$(st --all --no-wake 2>&1)
for id in asked cleaned-working kept-copy live never blank; do
  has "$id stays in the listing" "$id " "$out"
done
for id in fin-done fin-failed; do
  hasnt "$id is folded away" "$id " "$out"
done
has "the folded ones are counted on one line" \
  "+ 2 finished, cleaned (--history to list)" "$out"
has "a done with a question still open is a divergence, never folded" \
  "asked                    mason       needs-decision" "$out"
row=$(printf '%s\n' "$out" | grep '^kept-copy ')
has "a session freed with its copy kept says why it stays" "gone, copy kept" "$row"

bare=$(st --no-wake 2>&1)
has "a bare listing folds the same way" "+ 2 finished, cleaned (--history to list)" "$bare"
hasnt "and lists no finished row" "fin-done " "$bare"

printf '\n--- --history lists them, from the records alone ---\n'

hist=$(st --all --history --no-wake 2>&1)
has "--history keeps the open rows" "live " "$hist"
has "--history labels the finished block" "finished, cleaned: 2" "$hist"
row=$(printf '%s\n' "$hist" | grep '^fin-done ')
has "a finished row shows its verdict" "done" "$row"
has "a finished row says it was cleaned" "torn-down" "$row"
has "a finished row keeps the reeve column" "Aldric" "$row"
row=$(printf '%s\n' "$hist" | grep '^fin-failed ')
has "a failed one is listed as failed" "failed" "$row"
hasnt "--history prints no fold line" "--history to list" "$hist"
ck "--finished is the same flag" "$hist" "$(st --all --finished --no-wake 2>&1)"
# Column alignment: the finished rows start their cells where the header does.
head=$(printf '%s\n' "$hist" | head -1)
want=$(awk '{ print index($0, "PROCESS") }' <<<"$head")
row=$(printf '%s\n' "$hist" | grep '^fin-done ')
ck "a finished row's PROCESS cell lines up" "torn-down" "$(printf '%s\n' "$row" | cut -c"$want"- | cut -d' ' -f1)"

printf '\n--- a settled row asks no backend ---\n'

rm -f "$CALLS"
st --all --no-wake >/dev/null 2>&1
ck "only the live hand is asked, twice" "2" "$(calls)"
rm -f "$CALLS"
st --all --history --no-wake >/dev/null 2>&1
ck "--history asks nothing more for its finished rows" "2" "$(calls)"
ck "the verdict is remembered" "done" "$(cut -d' ' -f1 "$REEVE_HOME/state/settled/fin-done")"
ck "a log that is not finished is never remembered" "no" \
  "$([ -e "$REEVE_HOME/state/settled/cleaned-working" ] && echo yes || echo no)"
ck "nor a divergence" "no" "$([ -e "$REEVE_HOME/state/settled/asked" ] && echo yes || echo no)"

# A remembered verdict is read, not reconciled again: a marker that says
# `failed` for a log that is plainly done is believed while the length matches.
# Planted here only to prove the read path; nothing writes one like it.
len=$(cut -d' ' -f2 "$REEVE_HOME/state/settled/fin-done")
printf 'failed %s\n' "$len" > "$REEVE_HOME/state/settled/fin-done"
row=$(st --all --history --no-wake 2>&1 | grep '^fin-done ')
has "a matching marker is the verdict" "failed" "$row"

printf '\n--- the marker gives way when the log grows ---\n'

# Grown is not reopened by itself: status_reconcile still decides, and a
# `working:` after a `done:` reads as done. A `blocked:` reopens it.
printf 'working: one more look\n' >> "$REEVE_HOME/errands/fin-done/status"
out=$(st --all --no-wake 2>&1)
hasnt "a log that grew but still reconciles done stays folded" "fin-done " "$out"
ck "and its verdict is reconciled afresh, not the planted one" "done" \
  "$(cut -d' ' -f1 "$REEVE_HOME/state/settled/fin-done")"
printf 'blocked: stuck after all\n' >> "$REEVE_HOME/errands/fin-done/status"
out=$(st --all --no-wake 2>&1)
has "a finished errand whose log reopened it is listed again" "fin-done " "$out"
row=$(printf '%s\n' "$out" | grep '^fin-done ')
has "and shows its new state, not the remembered one" "blocked" "$row"
has "one fewer is folded" "+ 1 finished, cleaned" "$out"

printf 'needs-decision [key=late]: one more thing?\n' >> "$REEVE_HOME/errands/fin-failed/status"
out=$(st --all --no-wake 2>&1)
has "a question asked after the finish unfolds it" "fin-failed " "$out"
hasnt "and nothing is folded now" "finished, cleaned" "$out"

printf 'resolved [key=late]: answered\n' >> "$REEVE_HOME/errands/fin-failed/status"
out=$(st --all --no-wake 2>&1)
hasnt "once answered it folds again" "fin-failed " "$out"
has "counted once more" "+ 1 finished, cleaned" "$out"

# A NUL in the log, which only a raw write can put there, once stopped the
# length at that byte, so nothing appended after it ever counted.
# shellcheck disable=SC2086
seed nul 'working: a\n' $CLEANED
printf 'done: c\0junk\n' >> "$REEVE_HOME/errands/nul/status"
out=$(st --all --no-wake 2>&1)
hasnt "a finished log holding a NUL folds" "nul " "$out"
printf 'blocked: reopened\n' >> "$REEVE_HOME/errands/nul/status"
out=$(st --all --no-wake 2>&1)
has "a line appended past the NUL still unfolds it" "nul " "$out"
row=$(printf '%s\n' "$out" | grep '^nul ')
has "and shows its new state" "blocked" "$row"

printf '\n--- one errand by id is unchanged ---\n'

one=$(st fin-failed 2>&1)
has "a folded errand still answers by id" "errand    fin-failed" "$one"
has "with its process as the full form says it" "process   torn-down" "$one"
one=$(st kept-copy 2>&1)
has "the full form keeps the plain word" "process   session-gone" "$one"

printf '\n--- nothing open at all ---\n'

H2="$SCRATCH/home2"
mkdir -p "$H2/state"
REEVE_HOME=$H2 seed only 'done: built\n' $CLEANED
out=$(REEVE_HOME=$H2 st --all --no-wake 2>&1)
has "an all-finished home says nothing is open" "no open errands in" "$out"
has "and still counts what it folded" "+ 1 finished, cleaned (--history to list)" "$out"
hasnt "and prints no header for an empty table" "ERRAND" "$out"
out=$(REEVE_HOME=$H2 st --all --history --no-wake 2>&1)
has "--history on such a home lists it" "only " "$out"

printf '\n--- a pending notification is still delivered, on stderr ---\n'

( REEVE_HOME=$H2; . "$ROOT/bin/reeve-lib.sh"; wake_leave me 'done: only finished while nobody watched' only )
err=$(REEVE_HOME=$H2 st --all 2>&1 >/dev/null)
has "the notification goes out with a folded listing" "only finished while nobody watched" "$err"
out=$(REEVE_HOME=$H2 st --all 2>/dev/null)
hasnt "it is not in the table" "nobody watched" "$out"
err=$(REEVE_HOME=$H2 st --all 2>&1 >/dev/null)
hasnt "and goes out once" "nobody watched" "$err"

printf '\n--- orphans fold the same way ---\n'

H3="$SCRATCH/home3"
mkdir -p "$H3/state/sessions/gone"
printf '1000\n' > "$H3/state/sessions/gone/seen"
REEVE_HOME=$H3 seed o-fin 'done: built\n' $CLEANED session=gone
REEVE_HOME=$H3 seed o-open 'working: started\n' dispatched=2026-10-01T10:00:00 target=
# seed writes session=me first, and meta_get reads the first, so reset it.
for id in o-fin o-open; do
  sed 's/^session=me$/session=gone/' "$H3/state/$id.meta" > "$H3/state/$id.tmp"
  mv "$H3/state/$id.tmp" "$H3/state/$id.meta"
done
out=$(REEVE_HOME=$H3 st --orphans --no-wake 2>&1)
has "an open orphan is listed" "o-open " "$out"
hasnt "a finished, cleaned orphan is folded" "o-fin " "$out"
has "and counted" "+ 1 finished, cleaned" "$out"
has "the name hint still sees every orphan" "every orphan is Aldric's" "$out"
out=$(REEVE_HOME=$H3 st --orphans --history --no-wake 2>&1)
has "--orphans --history lists it" "o-fin " "$out"

printf '\npassed=%s failed=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
