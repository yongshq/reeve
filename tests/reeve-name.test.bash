#!/usr/bin/env bash
# A reeve has a short name, and every hand it sends out carries it:
# `Scout of Aldric` on a hand's tab is which office and whose hand, and
# the reeve's own tab reads its name. The session id stays the identity; the name is what the liege reads.
#
# What is pinned here is what makes a name worth having. Two live reeves never
# share one, including two that start in the same instant. A /clear keeps it,
# through the pane the session ran in. A handoff gives it back through claim,
# which refuses only a live rival on another pane. The pool and the label shape
# both yield to the liege's config. And a session with no id degrades to an
# unnamed label rather than failing.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0; FAIL=0
eq() { # eq <name> <want> <got>
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      want: %s\n      got:  %s\n' "$1" "$2" "$3"; fi
}
ne() { # ne <name> <unwanted> <got>
  if [ "$2" != "$3" ]; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      should differ from: %s\n' "$1" "$2"; fi
}
has() { # has <name> <haystack> <needle>
  if printf '%s' "$2" | grep -qF -- "$3"; then PASS=$((PASS+1)); printf 'ok    %s\n' "$1"
  else FAIL=$((FAIL+1)); printf 'FAIL  %s\n      missing: %s\n      in:      %s\n' "$1" "$3" "$2"; fi
}

# --- scratch everything ------------------------------------------------------
# Session records and errand metadata are written below, so this refuses rather
# than trusts that mktemp put it nowhere near a real home.
SCRATCH=$(mktemp -d) && SCRATCH=$(cd -P "$SCRATCH" && pwd) \
  || { printf 'FAIL  could not make a scratch directory\n'; exit 1; }
trap 'rm -rf "$SCRATCH"' EXIT
refuse_if_inside() { # refuse_if_inside <home that may hold live records>
  local h=$1 p
  [ -n "$h" ] || return 0
  p=$(cd -P "$h" 2>/dev/null && pwd) && h=$p
  case $REEVE_HOME in
    "$h"|"$h"/*)
      printf 'FAIL  refusing to run: REEVE_HOME %s is inside the real reeve home %s\n' \
        "$REEVE_HOME" "$h"
      exit 1 ;;
  esac
}
inherited=${REEVE_HOME:-}
home_p=$(cd -P "${HOME:-/nonexistent}" 2>/dev/null && pwd) \
  || { printf 'FAIL  refusing to run: HOME is unset or unreadable\n'; exit 1; }
REEVE_HOME="$SCRATCH/home"
refuse_if_inside "$inherited"
refuse_if_inside "$home_p/.reeve"
export REEVE_HOME

# Nothing from the caller's own session may leak in: every reeve below is named
# by the test that runs it.
unset CLAUDE_CODE_SESSION_ID REEVE_SESSION REEVE_NAME HERDR_PANE_ID HERDR_SOCKET_PATH \
      HERDR_TAB_ID REEVE_HAND
# A bare reeve-name also labels the reeve's workspace through the backend. Run
# from inside a real herdr or hall, that would rename the caller's own, so each
# is a stub here that refuses everything, and the label is simply not made.
unset HERDR_WORKSPACE_ID HERDR_ENV REEVE_BACKEND \
      HALL_ENV HALL_PANE_ID HALL_SOCKET_PATH HALL_TAB_ID HALL_WORKSPACE_ID HALL_BIN_PATH \
      HALL_SESSION HALL_CLIENT_SOCKET_PATH REEVE_HALL_BIN REEVE_HALL_SOCKET REEVE_HALL_SESSION
mkdir -p "$SCRATCH/fakebin"
# herdr refuses everything too, unless STUB_SOCK is set: then it is one server
# on that socket, with STUB_PANES the panes that exist and STUB_FG the
# foreground process of each, so a holder's pane can be asked.
cat > "$SCRATCH/fakebin/herdr" <<'HERDR'
#!/usr/bin/env bash
[ -n "${STUB_SOCK:-}" ] || exit 1
case "$1 $2" in
  'session list')
    printf '{"sessions":[{"default":true,"name":"stub","socket_path":"%s"}]}\n' "$STUB_SOCK" ;;
  'pane get')
    for p in ${STUB_PANES:-}; do
      [ "$p" = "$3" ] && { printf '{"result":{"pane":{"pane_id":"%s"}}}\n' "$3"; exit 0; }
    done
    printf '{"error":{"code":"pane_not_found"}}\n' >&2; exit 1 ;;
  'pane process-info')
    printf '{"result":{"process_info":{"foreground_processes":[{"name":"%s"}]}}}\n' "${STUB_FG:-zsh}" ;;
  *) exit 1 ;;
esac
HERDR
chmod +x "$SCRATCH/fakebin/herdr"
printf '#!/bin/sh\nexit 1\n' > "$SCRATCH/fakebin/hall"; chmod +x "$SCRATCH/fakebin/hall"
PATH="$SCRATCH/fakebin:$PATH"; export PATH

N="$ROOT/bin/reeve-name"
SESS="$REEVE_HOME/state/sessions"
NOW=$(date +%s)

fresh() { rm -rf "$REEVE_HOME"; mkdir -p "$REEVE_HOME/state/sessions" "$REEVE_HOME/config"; }
# record <sid> <name> <alive|dead> [<pane>]   a session another reeve left.
# Stamped from the clock now, not from $NOW: a run that outlasts session-stale
# (a slow machine, one that slept) must not turn a live holder dead.
record() {
  local now; now=$(date +%s)
  mkdir -p "$SESS/$1"
  printf '%s\n' "$2" > "$SESS/$1/name"
  if [ "$3" = alive ]; then printf '%s\n' "$now" > "$SESS/$1/seen"
  else printf '%s\n' "$(( now - 100000 ))" > "$SESS/$1/seen"; fi
  [ -n "${4:-}" ] && printf '%s\n' "$4" > "$SESS/$1/pane"
  return 0
}
name() { REEVE_SESSION=$1 "$N" 2>/dev/null; }

printf '\n--- the pool ---\n'
fresh
eq "1 the first reeve takes the first name in the pool" "Aldric" "$(name s1)"
eq "1 and keeps it when asked again" "Aldric" "$(name s1)"
eq "1 the second takes the next" "Bran" "$(name s2)"

fresh
record old Aldric alive
eq "2 a name a live reeve holds is skipped" "Bran" "$(name s1)"

# A gone reeve's record still holds its name, and a name nobody holds at all is
# preferred over it, so the liege does not see one name go to two reeves in a
# row. Only when every name has some record does a gone one's come back.
fresh
printf 'Hild\nOdo\n' > "$REEVE_HOME/config/reeve-names"
record gone Hild dead
eq "3 a name no record holds is preferred to a gone reeve's" "Odo" "$(name s1)"
eq "3 then the gone reeve's name is free again" "Hild" "$(name s2)"
eq "3 a pool of live names runs on with a suffix, never failing" "Hild-II" "$(name s3)"

printf '\n--- two reeves at once ---\n'
fresh
REEVE_SESSION=c1 "$N" > "$SCRATCH/c1" 2>/dev/null &
REEVE_SESSION=c2 "$N" > "$SCRATCH/c2" 2>/dev/null &
REEVE_SESSION=c3 "$N" > "$SCRATCH/c3" 2>/dev/null &
wait
a=$(cat "$SCRATCH/c1"); b=$(cat "$SCRATCH/c2"); c=$(cat "$SCRATCH/c3")
ne "4 two reeves starting together never share a name (1, 2)" "$a" "$b"
ne "4 (1, 3)" "$a" "$c"
ne "4 (2, 3)" "$b" "$c"
eq "4 and none came back empty" "3" "$(printf '%s\n%s\n%s\n' "$a" "$b" "$c" | grep -c .)"

printf '\n--- a /clear keeps the name ---\n'
# A pane runs one harness at a time, so the record that ran in this pane before
# is the session /clear replaced, alive or not by the clock.
fresh
record before Merek alive w9:p1
eq "5 a new session in the same herdr pane inherits its name" "Merek" \
   "$(HERDR_PANE_ID=w9:p1 REEVE_SESSION=after "$N" 2>/dev/null)"
eq "5 the pane is recorded with it" "w9:p1" "$(cat "$SESS/after/pane" 2>/dev/null)"
eq "5 a session in another pane does not" "Aldric" \
   "$(HERDR_PANE_ID=w9:p2 REEVE_SESSION=other "$N" 2>/dev/null)"
fresh
record before Rowan dead w7:p1
eq "5 a gone predecessor in the same pane still counts" "Rowan" \
   "$(HERDR_PANE_ID=w7:p1 REEVE_SESSION=after "$N" 2>/dev/null)"

# A pane is its id on its server. Each server counts its own panes, so the same
# id on another socket is another pane and another reeve.
fresh
record a Aldric alive "w1:p1@/tmp/h1.sock"
eq "5 the pane is recorded with its server's socket" "w1:p1@/tmp/h1.sock" \
   "$(HERDR_SOCKET_PATH=/tmp/h1.sock HERDR_PANE_ID=w1:p1 REEVE_SESSION=a "$N" >/dev/null 2>&1; cat "$SESS/a/pane")"
eq "5 the same pane on the same server is" "Aldric" \
   "$(HERDR_SOCKET_PATH=/tmp/h1.sock HERDR_PANE_ID=w1:p1 REEVE_SESSION=c "$N" 2>/dev/null)"
fresh
record a Merek alive "w1:p1@/tmp/h1.sock"
eq "5 the same pane id on another herdr server is not this pane" "Aldric" \
   "$(HERDR_SOCKET_PATH=/tmp/h2.sock HERDR_PANE_ID=w1:p1 REEVE_SESSION=b "$N" 2>/dev/null)"
eq "5 and on its own socket is inherited" "Merek" \
   "$(HERDR_SOCKET_PATH=/tmp/h1.sock HERDR_PANE_ID=w1:p1 REEVE_SESSION=c "$N" 2>/dev/null)"

# Not when a live reeve elsewhere has since claimed that name.
fresh
record before Merek dead w9:p1
record rival Merek alive w8:p1
ne "5 a name a live reeve on another pane holds is not inherited" "Merek" \
   "$(HERDR_PANE_ID=w9:p1 REEVE_SESSION=after "$N" 2>/dev/null)"

printf '\n--- claim and set ---\n'
fresh
record rival Wulf alive w1:p1
out=$(HERDR_PANE_ID=w2:p1 REEVE_SESSION=me "$N" claim Wulf 2>&1); rc=$?
eq "6 claim refuses a name a live reeve on another pane holds" "1" "$rc"
has "6 and says who holds it" "$out" "rival"
eq "6 and takes nothing" "" "$(cat "$SESS/me/name" 2>/dev/null)"
out=$(HERDR_PANE_ID=w2:p1 REEVE_SESSION=me "$N" set Wulf 2>&1); rc=$?
eq "6 set refuses it the same way" "1" "$rc"
eq "6 claim allows it from the same pane, which /clear replaced" "Wulf" \
   "$(HERDR_PANE_ID=w1:p1 REEVE_SESSION=me "$N" claim Wulf 2>/dev/null)"
fresh
record gone Wulf dead
eq "6 claim allows a name only a gone reeve held" "Wulf" \
   "$(HERDR_PANE_ID=w2:p1 REEVE_SESSION=me "$N" claim Wulf 2>/dev/null)"
REEVE_SESSION=me "$N" set Galen >/dev/null 2>&1
eq "6 set renames, and the name sticks" "Galen" "$(REEVE_SESSION=me "$N" 2>/dev/null)"

printf '\n--- what is a name ---\n'
fresh
for bad in 9lives 'Two words' Abcdefghijklm "Odo's" '-Odo' ''; do
  REEVE_SESSION=me "$N" claim "$bad" >/dev/null 2>&1
  eq "7 claim rejects '$bad'" "1" "$?"
done
eq "7 nothing was stored by any of them" "" "$(cat "$SESS/me/name" 2>/dev/null)"
eq "7 a hyphen is a letter here" "Anne-Marie" "$(REEVE_SESSION=me "$N" claim Anne-Marie 2>/dev/null)"

printf '\n--- the liege overrides ---\n'
fresh
eq "8 REEVE_NAME names a reeve" "Hildegard" "$(REEVE_NAME=Hildegard REEVE_SESSION=s1 "$N" 2>/dev/null)"
eq "8 an invalid REEVE_NAME is ignored for the pool" "Aldric" "$(REEVE_NAME='no good' REEVE_SESSION=s2 "$N" 2>/dev/null)"
# The override names a reeve, but never as a second live holder of one name.
out=$(REEVE_NAME=Hildegard REEVE_SESSION=s3 "$N" 2>"$SCRATCH/err")
eq "8 a REEVE_NAME a live reeve holds is refused for the pool" "Bran" "$out"
has "8 with a warning naming the holder" "$(cat "$SCRATCH/err")" "held by reeve s1"
record s1 Hildegard dead
eq "8 once its holder is gone, REEVE_NAME takes it" "Hildegard" \
   "$(REEVE_NAME=Hildegard REEVE_SESSION=s4 "$N" 2>/dev/null)"
fresh
printf 'Brother Cadfael\nOswin\n  \n9bad\nEadric\n' > "$REEVE_HOME/config/reeve-names"
eq "8 config/reeve-names replaces the pool, its bad lines skipped" "Oswin" "$(name s1)"
eq "8 in its own order" "Eadric" "$(name s2)"

printf '\n--- no session id ---\n'
fresh
out=$("$N" 2>&1); rc=$?
eq "9 no id, no name: it refuses" "1" "$rc"
has "9 and says why" "$out" "no id"

printf '\n--- where the name shows ---\n'
fresh
REPO="$SCRATCH/holding"
rm -rf "$REPO"; mkdir -p "$REPO"
git init -q "$REPO"
git -C "$REPO" symbolic-ref HEAD refs/heads/main
git -C "$REPO" -c user.email=reeve@example.invalid -c user.name=reeve \
    -c commit.gpgsign=false commit -q --allow-empty -m init

STUB="$SCRATCH/root"
mkdir -p "$STUB/backends" "$STUB/harnesses"
ln -s "$ROOT/offices" "$STUB/offices"
cat > "$STUB/backends/stub.sh" <<'ADAPTER'
reeve_backend_stub_available()       { return 0; }
reeve_backend_stub_describe()        { printf 'stub backend\n'; }
reeve_backend_stub_create_endpoint() { printf 'stub:1\n'; }
reeve_backend_stub_agent_state()     { printf 'missing\n'; }
reeve_backend_stub_relabel()         { printf '%s|%s\n' "$1" "$2" >> "$REEVE_HOME/relabels"; }
ADAPTER
# A backend with no relabel at all, which the contract allows.
sed '/relabel/d; s/stub/bare/g' "$STUB/backends/stub.sh" > "$STUB/backends/bare.sh"
cat > "$STUB/harnesses/stub.toml" <<'HARNESS'
bin = "true"
verified = true
launch = "{bin} {prompt}"
prompt_mode = "argv"
HARNESS

brief() { # brief <sid> <id> <office>
  REEVE_SESSION=$1 "$ROOT/bin/reeve-brief" "$2" "$REPO" --office "$3" >/dev/null 2>&1 \
    || { FAIL=$((FAIL+1)); printf 'FAIL  reeve-brief refused %s\n' "$2"; }
  local b="$REEVE_HOME/errands/$2/brief.md"
  sed -e 's/{INTENT}/the liege said so/' -e 's/{SPEC}/build the thing/' "$b" > "$b.f" && mv "$b.f" "$b"
}
dry_label() { # dry_label <sid> <id>
  REEVE_SESSION=$1 REEVE_ROOT="$STUB" "$ROOT/bin/reeve-dispatch" "$2" \
      --backend stub --harness stub --dry-run 2>/dev/null \
    | sed -n 's/^ *would run: reeve-backend call create_endpoint [^ ]* "\([^"]*\)".*/\1/p'
}

REEVE_SESSION=lead "$N" claim Escanor >/dev/null 2>&1
brief lead fix-auth mason
eq "10 the brief names the reeve that sent it" "| reeve | Escanor |" \
   "$(grep '^| reeve |' "$REEVE_HOME/errands/fix-auth/brief.md")"
eq "10 and the record keeps it" "reeve=Escanor" "$(grep '^reeve=' "$REEVE_HOME/state/fix-auth.meta")"
eq "10 a dry run labels the hand <Office> of <Name>" "Mason of Escanor" \
   "$(dry_label lead fix-auth)"
eq "10 the dry run wrote no name for a session that had none" "" \
   "$(dry_label nameless fix-auth >/dev/null; cat "$SESS/nameless/name" 2>/dev/null)"

printf '%s\n' '{office} {id} for {reeve}' > "$REEVE_HOME/config/hand-label"
eq "11 config/hand-label reshapes it, spaces and all" "mason fix-auth for Escanor" \
   "$(dry_label lead fix-auth)"
printf '%s\n' '"{reeve}" \{office}' > "$REEVE_HOME/config/hand-label"
eq "11 quotes and backslashes are kept out, so the dry run still parses" "Escanor mason" \
   "$(dry_label lead fix-auth)"
printf '%s\n' '{Office}/{office} {reeve}: {id}' > "$REEVE_HOME/config/hand-label"
eq "11 {Office} is capitalised, {office} as written, {id} still offered" \
   "Mason/mason Escanor: fix-auth" "$(dry_label lead fix-auth)"
rm -f "$REEVE_HOME/config/hand-label"

# Briefed with no session id: no name to give, so the label says what it can.
brief '' loose scout
eq "12 no name: the brief says so" "| reeve | - |" \
   "$(grep '^| reeve |' "$REEVE_HOME/errands/loose/brief.md")"
eq "12 and the label falls back to <Office>: <id>" "Scout: loose" "$(dry_label '' loose)"

st=$(REEVE_SESSION=lead "$ROOT/bin/reeve-status" --all --no-wake 2>/dev/null)
eq "13 a whole-home listing ends its header with REEVE" "REEVE" "$(printf '%s\n' "$st" | head -1 | awk '{ print $NF }')"
eq "13 each row ends with its reeve's name" "Escanor" "$(printf '%s\n' "$st" | grep '^fix-auth ' | awk '{ print $NF }')"
eq "13 or ? when none is known" "?" "$(printf '%s\n' "$st" | grep '^loose ' | awk '{ print $NF }')"
eq "13 a bare listing is unchanged" "OPEN" \
   "$(REEVE_SESSION=lead "$ROOT/bin/reeve-status" --no-wake 2>/dev/null | head -1 | awk '{ print $NF }')"
eq "13 the single errand view names the reeve" "reeve     Escanor" \
   "$(REEVE_SESSION=lead "$ROOT/bin/reeve-status" fix-auth 2>/dev/null | grep '^reeve ')"

hf=$(REEVE_SESSION=lead "$ROOT/bin/reeve-handoff" new reeve 2>/dev/null | sed -n 's/^handoff scaffolded: //p')
eq "14 a handoff records the reeve's name for the next session to claim" "- **Reeve:** Escanor" \
   "$(grep -F -- '**Reeve:**' "$hf" 2>/dev/null)"

printf '\n--- adoption renames ---\n'
# The errand's owner is gone, so a new reeve may take it, and the hand's label
# follows: the record, then the backend, by the target it returned.
brief lead other mason
record lead Escanor dead
REEVE_SESSION=heir "$N" claim Percy >/dev/null 2>&1
printf 'target=stub:1\nbackend=stub\n' >> "$REEVE_HOME/state/fix-auth.meta"
out=$(REEVE_SESSION=heir REEVE_ROOT="$STUB" "$ROOT/bin/reeve-adopt" fix-auth 2>&1); rc=$?
eq "15 adopted" "0" "$rc"
eq "15 the record names the new reeve" "reeve=Percy" "$(grep '^reeve=' "$REEVE_HOME/state/fix-auth.meta")"
eq "15 and the hand is relabelled by its target" "stub:1|Mason of Percy" \
   "$(cat "$REEVE_HOME/relabels" 2>/dev/null)"
has "15 which it says" "$out" "relabelled"

printf 'target=bare:1\nbackend=bare\n' >> "$REEVE_HOME/state/other.meta"
out=$(REEVE_SESSION=heir REEVE_ROOT="$STUB" "$ROOT/bin/reeve-adopt" other 2>&1); rc=$?
eq "16 a backend with no relabel still adopts" "0" "$rc"
eq "16 and the record still names the new reeve" "reeve=Percy" "$(grep '^reeve=' "$REEVE_HOME/state/other.meta")"

printf '\n--- how long a name is held ---\n'
# A holder with a pane holds its name while that pane is not provably vacant,
# whatever its heartbeat says: a reeve quiet past session-stale is still there.
SOCK="$SCRATCH/herdr.sock"
# The server's socket file is there: whether it answers is the stub's say.
: > "$SOCK"
P="w3:p1@$SOCK"
claim() { # claim <sid> <name> [<env>...]   rc of a claim from a pane of its own
  local sid=$1 want=$2; shift 2
  env STUB_SOCK="$SOCK" REEVE_SESSION="$sid" HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOCK" "$@" \
    "$N" claim "$want" >/dev/null 2>&1
  printf '%s\n' "$?"
}
fresh
record idle Aldric dead "$P"
eq "17 an idle holder whose pane still runs the harness keeps its name" "1" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"
eq "17 a pane that cannot be asked keeps it too" "1" "$(claim me Aldric STUB_SOCK=)"
eq "17 a pane back at a shell lets it go" "0" "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=zsh)"
fresh
record idle Aldric dead "$P"
eq "17 so does a pane that is gone" "0" "$(claim me Aldric STUB_PANES=)"
fresh
record idle Aldric dead
eq "17 a holder with no pane holds only while its heartbeat is fresh" "0" "$(claim me Aldric)"

# Ended: a trail its SessionEnd left, or a successor record, lets go at once,
# heartbeat fresh and pane still running a harness (what /clear leaves).
trail() { # trail <sid> <name> <ended>
  mkdir -p "$REEVE_HOME/state/trails"
  printf 'key=pane %s\nsession=%s\nname=%s\nreason=clear\nended=%s\n' "$P" "$1" "$2" "$3" \
    > "$REEVE_HOME/state/trails/t-$1"
}
fresh
record ended Aldric alive "$P"
trail ended Aldric "$(date +%s)"
eq "18 a holder that left a trail lets go at once" "0" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"
fresh
record ended Aldric alive "$P"
trail ended Aldric "$(( $(date +%s) - 600 ))"
eq "18 not once it was seen after its trail: it came back" "1" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"
fresh
record ended Aldric alive "$P"
printf 'next\n' > "$SESS/ended/successor"
t=$(date +%s)
touch -t "$(date -r "$t" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$t" +%Y%m%d%H%M.%S)" "$SESS/ended/successor"
eq "18 a holder with a successor record lets go at once" "0" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"

# Superseded: a later session recorded on the holder's pane is what runs there
# now. Only once the holder's own heartbeat is stale, never a live reeve's.
fresh
record idle Aldric dead "$P"
mkdir -p "$SESS/later"; date +%s > "$SESS/later/seen"; printf '%s\n' "$P" > "$SESS/later/pane"
eq "19 an idle holder whose pane a later session took lets go" "0" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"
fresh
record live Aldric alive "$P"
mkdir -p "$SESS/nested"; printf '%s\n' "$(( $(date +%s) + 5 ))" > "$SESS/nested/seen"; printf '%s\n' "$P" > "$SESS/nested/pane"
eq "19 a live holder keeps it, whatever else runs nested in its pane" "1" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"
# The liege frees a name a reused pane still holds by running set in it.
fresh
record idle Aldric dead "$P"
STUB_SOCK="$SOCK" REEVE_SESSION=liege HERDR_PANE_ID=w3:p1 HERDR_SOCKET_PATH="$SOCK" \
  "$N" set Hugh >/dev/null 2>&1
eq "19 set run in that pane frees it for a reeve elsewhere" "0" \
   "$(claim me Aldric STUB_PANES=w3:p1 STUB_FG=claude)"

printf '\n--- the pool hands no stranger a name that owns something ---\n'
pool() { printf 'Aldric\nBran\n' > "$REEVE_HOME/config/reeve-names"; }
meta() { # meta <id> <reeve> <session> [<extra line>]
  printf 'reeve=%s\nsession=%s\noffice=scout\ndispatched=2026-12-01T00:00:00\n%s' "$2" "$3" "${4:+$4
}" > "$REEVE_HOME/state/$1.meta"
}
fresh; pool
meta e1 Aldric gone
eq "20 a name with an errand in flight is skipped, though no record holds it" "Bran" "$(name s1)"
fresh; pool
meta e1 Aldric gone tornDown=2026-12-02T00:00:00
eq "20 a torn down one owns nothing" "Aldric" "$(name s1)"
fresh; pool
printf 'reeve=Aldric\nsession=gone\noffice=scout\n' > "$REEVE_HOME/state/e1.meta"
eq "20 nor one only briefed, never sent" "Aldric" "$(name s1)"
fresh; pool
record a Aldric dead; record b Bran dead
meta e1 '' a
eq "20 a record with no reeve is its owning session's name's" "Bran" "$(name s1)"
fresh; pool
record a Aldric dead; record b Bran dead
mkdir -p "$SESS/a/wake"; printf 'say=x\n' > "$SESS/a/wake/1.1.00000"
eq "20 a name with a wake not yet delivered is skipped" "Bran" "$(name s1)"
fresh; pool
record a Aldric dead; record b Bran dead
mkdir -p "$SESS/a/wake"; printf 'x\n' > "$SESS/a/wake/.new.1.1"
eq "20 a spool with only a half written entry owns nothing" "Aldric" "$(name s1)"
fresh; pool
record a Aldric dead; record b Bran dead
trail a Aldric "$(( NOW - 3600 ))"
eq "20 a name with a trail inside resume-window is skipped" "Bran" "$(name s1)"
fresh; pool
record a Aldric dead; record b Bran dead
trail a Aldric "$(( NOW - 300000 ))"
eq "20 one past it owns nothing" "Aldric" "$(name s1)"
fresh; printf 'Aldric\n' > "$REEVE_HOME/config/reeve-names"
meta e1 Aldric gone
eq "20 a pool owned whole runs on with a suffix" "Aldric-II" "$(name s1)"
# Pass 2, every name recorded: the same hold test as a claim.
fresh; pool
record a Aldric dead "$P"; record b Bran dead
eq "20 pass two skips an idle holder whose pane runs the harness" "Bran" \
   "$(STUB_SOCK="$SOCK" STUB_PANES=w3:p1 STUB_FG=claude name s1)"
fresh; pool
record a Aldric dead "$P"; record b Bran dead
eq "20 and takes it once that pane is back at a shell" "Aldric" \
   "$(STUB_SOCK="$SOCK" STUB_PANES=w3:p1 STUB_FG=zsh name s1)"

printf '\n--- an old record of a name never outranks the reeve carrying it ---\n'
# oldbran crashed days ago and left nothing behind; bran1 has carried Bran
# since, on another pane, and /clear replaces it with bran2 on that pane. The
# old record is no rival: the name passed on from it under the names lock.
GONE="$SCRATCH/gone/herdr.sock"
# seen_at <sid> <ago>   last seen <ago>s ago, and named then too, as a record
# whose name was granted under the lock at that heartbeat.
seen_at() {
  printf '%s\n' "$(( $(date +%s) - $2 ))" > "$SESS/$1/seen"
  named_at "$1" "$2"
}
# named_at <sid> <ago>   the name granted <ago>s ago: name_store's stamp.
named_at() { printf '%s %s\n' "$(( $(date +%s) - $2 ))" "$(cat "$SESS/$1/name")" > "$SESS/$1/named"; }
fresh
record oldbran Bran dead "wT:p3@$GONE"; seen_at oldbran 259000
record bran1 Bran alive "w9:p1@$SOCK"; seen_at bran1 60
eq "21 /clear on the live reeve's pane keeps its name past an old one on a gone server" "Bran" \
   "$(STUB_SOCK="$SOCK" STUB_PANES='w9:p1' STUB_FG=claude HERDR_PANE_ID=w9:p1 HERDR_SOCKET_PATH="$SOCK" name bran2)"
fresh
record oldbran Bran dead "wT:p3@$SOCK"; seen_at oldbran 259000
record bran1 Bran alive "w9:p1@$SOCK"; seen_at bran1 60
eq "21 and past one on a server that cannot be asked" "Bran" \
   "$(HERDR_PANE_ID=w9:p1 HERDR_SOCKET_PATH="$SOCK" name bran2)"
eq "21 the name still held against anyone else, by the reeve carrying it" "1" \
   "$(claim me Bran STUB_SOCK=)"
fresh
record oldbran Bran dead "wT:p3@$SOCK"; seen_at oldbran 60
record bran1 Bran dead "w9:p1@$SOCK"; seen_at bran1 259000
eq "21 an older record never outranks a newer one the other way round" "1" \
   "$(claim me Bran STUB_SOCK=)"
out=$(STUB_SOCK='' REEVE_SESSION=me HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOCK" "$N" claim Bran 2>&1)
has "21 and the refusal names the newer" "$out" "held by reeve oldbran"

# A heartbeat is not a grant. A, the old Bran, let go long ago and B took the
# name under the lock; then A was resumed (`claude --resume`, any session_touch),
# which refreshes its `seen` but grants nothing. B, idle, its gauge not yet
# refreshed, is still the reeve carrying Bran: the newer heartbeat must never
# order it behind A. Both servers' socket files are there, neither answers.
OTHER="$SCRATCH/other.sock"; : > "$OTHER"
resumed_a() {
  fresh
  record B Bran alive "w2:p1@$SOCK"; seen_at B 300; named_at B 5000
  record A Bran alive "w5:p1@$OTHER"; seen_at A 10; named_at A 90000
}
resumed_a
mkdir -p "$REEVE_HOME/state/trails"
printf 'key=pane w5:p1@%s\nsession=A\nname=Bran\nreason=exit\nended=%s\n' "$OTHER" "$(( $(date +%s) - 10 ))" \
  > "$REEVE_HOME/state/trails/t-A"
eq "23 a resumed then ended old record never frees the name from its carrier" "1" \
   "$(env STUB_SOCK='' REEVE_SESSION=me HERDR_PANE_ID=w9:p9 HERDR_SOCKET_PATH="$SOCK" "$N" claim Bran >/dev/null 2>&1; echo $?)"
out=$(STUB_SOCK='' REEVE_SESSION=me HERDR_PANE_ID=w9:p9 HERDR_SOCKET_PATH="$SOCK" "$N" claim Bran 2>&1)
has "23 and the refusal names the carrier" "$out" "held by reeve B"
resumed_a
eq "23 nor hands a new session in the old one's pane its name, with no hooks" "Aldric" \
   "$(STUB_SOCK='' HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$OTHER" name n5)"
# The grant decides, whatever the heartbeats say: B, resumed, seen last, was
# granted Bran before A took it, so a /clear in B's pane does not take it back.
fresh
record B Bran alive "w2:p1@$SOCK"; seen_at B 10; named_at B 90000
record A Bran alive "w5:p1@$OTHER"; seen_at A 300; named_at A 5000
eq "23 the record granted the name later carries it, not the one seen later" "Aldric" \
   "$(STUB_SOCK='' HERDR_PANE_ID=w2:p1 HERDR_SOCKET_PATH="$SOCK" name n2)"
# A record with no grant stamp, from a home older than the stamp, proves
# nothing: its holder holds, fail closed, whatever the heartbeats say.
fresh
record oldbran Bran dead "wT:p3@$SOCK"; seen_at oldbran 259000
record bran1 Bran alive "w9:p1@$SOCK"; seen_at bran1 60
rm -f "$SESS/oldbran/named" "$SESS/bran1/named"
eq "23 with no stamps the old record still holds" "Aldric" \
   "$(HERDR_PANE_ID=w9:p1 HERDR_SOCKET_PATH="$SOCK" name bran2)"
fresh
record oldbran Bran dead "wT:p3@$SOCK"; seen_at oldbran 259000
record bran1 Bran alive "w9:p1@$SOCK"; seen_at bran1 60
rm -f "$SESS/oldbran/named"
eq "23 nor when only the later one has a stamp" "Aldric" \
   "$(HERDR_PANE_ID=w9:p1 HERDR_SOCKET_PATH="$SOCK" name bran2)"
fresh
record oldbran Bran dead "wT:p3@$SOCK"; seen_at oldbran 259000
record bran1 Bran alive "w9:p1@$SOCK"; seen_at bran1 60
printf '%s Merek\n' "$(date +%s)" > "$SESS/bran1/named"
eq "23 nor a stamp granted for another name" "Aldric" \
   "$(HERDR_PANE_ID=w9:p1 HERDR_SOCKET_PATH="$SOCK" name bran2)"
fresh
eq "23 a grant writes its stamp" "Aldric" "$(name s1)"
has "23 the stamp names the name granted" "$(cat "$SESS/s1/named" 2>/dev/null)" " Aldric"

printf '\n--- a holder whose server is gone holds nothing ---\n'
# Only a socket file that is gone proves it: one that is there but does not
# answer still holds, fail closed.
fresh
record oldbran Bran dead "wT:p3@$GONE"
eq "22 a holder on a gone server frees its name for a claim" "0" "$(claim me Bran)"
fresh; printf 'Bran\nOdo\n' > "$REEVE_HOME/config/reeve-names"
record oldbran Bran dead "wT:p3@$GONE"; record odo Odo dead
eq "22 and for the pool" "Bran" "$(STUB_SOCK="$SOCK" name s1)"
fresh
record oldbran Bran dead "wT:p3@$SOCK"
eq "22 a server whose socket is there but does not answer still holds" "1" "$(claim me Bran STUB_SOCK=)"
out=$(STUB_SOCK='' REEVE_SESSION=me HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOCK" "$N" claim Bran 2>&1)
has "22 the refusal says held by reeve, not live" "$out" "'Bran' is held by reeve oldbran (last seen 100"
has "22 and that its pane cannot be asked" "$out" "its pane cannot be asked now"
case $out in *'live reeve'*) eq "22 never 'live reeve'" "" "$out" ;; *) eq "22 never 'live reeve'" "" "" ;; esac
out=$(STUB_SOCK="$SOCK" STUB_PANES='wT:p3' STUB_FG=claude REEVE_SESSION=me HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOCK" "$N" claim Bran 2>&1)
has "22 a pane that answers with a harness running says so" "$out" "once its pane (wT:p3@$SOCK) is closed or no longer runs a harness"
case $out in *'cannot be asked'*) eq "22 and not that it cannot be asked" "" "$out" ;; *) eq "22 and not that it cannot be asked" "" "" ;; esac

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
