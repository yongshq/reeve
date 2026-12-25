#!/usr/bin/env bash
# bin/reeve-deny, against a stub backend so no terminal is involved, then the
# herdr op it rests on, against a fake herdr. Covered:
#   1. a dialog that goes: the key is sent once, it says so, and says steer next
#   2. a dialog that persists, a session that cannot be read after, or a hand
#      working after (raced with an answer in the session) is said as such, and
#      exits 2
#   3. a session not at a dialog, or one it cannot tell is not, gets no key
#   4. an unknown, cleaned up or sessionless errand, or a gone session, is
#      refused and gets no key
#   5. a backend that cannot deny, a send that fails, or a dialog gone by the
#      backend's last look before the key, records nothing
#   6. the denial is one line in the errand's record, never the status file
#   7. herdr: Escape to the target's own pane, and nothing to a pane that is not,
#      or to one that no longer reads waiting just before the key
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'ok    %s\n' "$1"; }
bad() {
  FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'
}
ck_eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got [$2] want [$3]"; fi; }
ck_has() { case $2 in *"$3"*) ok "$1" ;; *) bad "$1" "output did not mention [$3]: $2" ;; esac; }
ck_not() { case $2 in *"$3"*) bad "$1" "output should not have said [$3]: $2" ;; *) ok "$1" ;; esac; }

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/reeve-deny-test.XXXXXX") || exit 1
trap 'chmod -R u+w "$SCRATCH" 2>/dev/null; rm -rf "$SCRATCH"' EXIT

unset CLAUDE_CODE_SESSION_ID
export REEVE_SESSION=''
export REEVE_ROOT="$SCRATCH/root"
export REEVE_HOME="$SCRATCH/home"
export REEVE_DENY_TRIES=2
mkdir -p "$REEVE_ROOT/backends" "$REEVE_HOME/state" "$REEVE_HOME/errands/hung"

# STUB_ATTN is what attention_state reads now. STUB_AFTER, when there, is what
# it reads once the key has been sent, one line per reading, the last one
# holding: so a test says what the dialog does. Each reading after the key is
# logged in STUB_ACTS.
export STUB_ATTN="$SCRATCH/attn" STUB_AFTER="$SCRATCH/after" STUB_SEQ="$SCRATCH/seq" \
       STUB_ACTS="$SCRATCH/acts" STUB_LIVE="$SCRATCH/live" STUB_SENDFAIL="$SCRATCH/sendfail" \
       STUB_GONE="$SCRATCH/gone"
cat > "$REEVE_ROOT/backends/stub.sh" <<'STUB'
reeve_backend_stub_available()        { return 0; }
reeve_backend_stub_describe()         { echo stub; }
reeve_backend_stub_agent_state()      { cat "$STUB_LIVE" 2>/dev/null || echo alive; }
reeve_backend_stub_attention_state()  {
  [ -f "$STUB_SEQ" ] || { cat "$STUB_ATTN"; return; }
  head -1 "$STUB_SEQ"; echo read >> "$STUB_ACTS"
  [ "$(wc -l < "$STUB_SEQ")" -gt 1 ] && sed -i.bak 1d "$STUB_SEQ" && rm -f "$STUB_SEQ.bak"
  return 0
}
reeve_backend_stub_send_text_submit() { printf 'send %s\n' "$*" >> "$STUB_ACTS"; }
reeve_backend_stub_dismiss_dialog()   {
  [ -f "$STUB_SENDFAIL" ] && return 1
  [ -f "$STUB_GONE" ] && return 3
  printf 'deny %s\n' "$*" >> "$STUB_ACTS"
  [ -f "$STUB_AFTER" ] && cp "$STUB_AFTER" "$STUB_SEQ"
  return 0
}
STUB
# The same backend, without the optional op.
sed -e '/dismiss_dialog/,/^}/d' -e 's/_stub_/_bare_/' "$REEVE_ROOT/backends/stub.sh" > "$REEVE_ROOT/backends/bare.sh"

META="$REEVE_HOME/state/hung.meta"
STATUS="$REEVE_HOME/errands/hung/status"
fresh() { # fresh <attention now> [<each attention after the key>...]
  printf 'target=s|s:p1\nbackend=stub\noffice=mason\nrepo=\nworktree=\nbranch=\nbase=main\nwrites=yes\ndispatched=2026-10-01T21:30:00\n' > "$META"
  printf 'working: rewriting the parser\n' > "$STATUS"
  printf '%s\n' "$1" > "$STUB_ATTN"
  shift
  if [ $# -gt 0 ]; then printf '%s\n' "$@" > "$STUB_AFTER"; else rm -f "$STUB_AFTER"; fi
  rm -f "$STUB_SEQ" "$STUB_LIVE" "$STUB_SENDFAIL" "$STUB_GONE"; : > "$STUB_ACTS"
}
deny() { OUT=$("$ROOT/bin/reeve-deny" "$@" 2>&1); RC=$?; }
sent()   { grep -v '^read$' "$STUB_ACTS"; }
reads()  { grep -c '^read$' "$STUB_ACTS"; }
denied() { grep '^denied=' "$META" 2>/dev/null; }

# --- 1. a dialog that goes --------------------------------------------------
fresh waiting settled
deny hung
ck_eq  "1 a dialog that goes is a success"                 "$RC" 0
ck_eq  "1 the key is sent once, to the hand's target"      "$(sent)" "deny s|s:p1"
ck_eq  "1 and the session read once after it"              "$(reads)" 1
ck_has "1 it says the dialog is gone"                      "$OUT" "it is gone, the hand is settled"
ck_has "1 and says to steer next"                          "$OUT" "steer it next: bin/reeve-steer hung <text>"
ck_eq  "1 one fact per line, two lines"                    "$(printf '%s\n' "$OUT" | grep -c .)" 2
ck_not "1 nothing is typed, only the key"                  "$(sent)" "send "

# --- 2. a dialog that stays --------------------------------------------------
fresh waiting waiting
deny hung
ck_eq  "2 a dialog still standing exits 2"                 "$RC" 2
ck_eq  "2 read as often as REEVE_DENY_TRIES, no more"      "$(reads)" 2
ck_eq  "2 the key was sent once, not once per reading"     "$(sent | grep -c .)" 1
ck_has "2 it says a dialog still stands"                   "$OUT" "a dialog still stands"
ck_has "2 and what to do"                                  "$OUT" "bring it to the liege"
ck_not "2 and never says to steer"                         "$OUT" "steer it next"
# A hand working after the key: a real deny ends the turn at the composer, so
# the dialog was likely answered in the session first, and the key may have
# interrupted the turn that answer started.
fresh waiting working
deny hung
ck_eq  "2 a hand working after the key exits 2"            "$RC" 2
ck_eq  "2 read once, a working hand is no repaint"         "$(reads)" 1
ck_has "2 it says the hand is working"                     "$OUT" "but the hand is working"
ck_has "2 that the dialog may have been answered first"    "$OUT" "may have been answered in its session before the key landed"
ck_has "2 that the key may have interrupted the turn"      "$OUT" "Escape may have interrupted that turn"
ck_has "2 and to look before steering"                     "$OUT" "look at the session before steering it"
ck_not "2 and never says it is gone"                       "$OUT" "it is gone"
ck_not "2 nor to steer next"                               "$OUT" "steer it next"
for a in unknown ''; do
  fresh waiting "$a"
  deny hung
  ck_eq  "2 after the key, attention '${a}' exits 2"        "$RC" 2
  ck_has "2 and says it cannot tell"                       "$OUT" "cannot tell whether it is gone"
  ck_not "2 and never says to steer"                       "$OUT" "steer it next"
done
# A screen read before it repaints: the dialog reads once more, then goes.
fresh waiting waiting settled
deny hung
ck_eq  "2 a dialog read again before it counts"            "$RC" 0
ck_eq  "2 twice"                                           "$(reads)" 2
ck_eq  "2 still one key"                                   "$(sent | grep -c .)" 1

# --- 3. no dialog, or no telling ------------------------------------------------
for a in settled working unknown ''; do
  fresh "$a"
  deny hung
  ck_eq  "3 attention '${a}' is refused"                    "$RC" 1
  ck_eq  "3 and gets no key"                               "$(sent)" ""
  ck_eq  "3 and nothing is recorded"                       "$(denied)" ""
  case $a in
    settled|working) ck_has "3 and says it is not at a dialog" "$OUT" "is $a, not at a dialog" ;;
    *)               ck_has "3 and says it cannot tell"       "$OUT" "cannot tell whether the hand at s|s:p1 is at a dialog" ;;
  esac
done

# --- 4. nothing to deny -------------------------------------------------------
fresh waiting settled
deny nosuch
ck_eq  "4 an unknown errand is refused"                    "$RC" 1
ck_has "4 by name"                                         "$OUT" "no errand 'nosuch'"
deny 'Bad_Id'
ck_eq  "4 a malformed id is refused"                       "$RC" 1
deny
ck_eq  "4 no id is refused"                                "$RC" 1
printf 'tornDown=2026-10-02T10:00:00\n' >> "$META"
deny hung
ck_eq  "4 a cleaned up errand is refused"                  "$RC" 1
ck_has "4 and says so"                                     "$OUT" "was cleaned up"
fresh waiting settled
sed -i.bak 's/^target=.*/target=/' "$META"; rm -f "$META.bak"
deny hung
ck_eq  "4 a freed session is refused"                      "$RC" 1
ck_has "4 and says there is no session"                    "$OUT" "has no session"
for s in dead missing unreadable; do
  fresh waiting settled
  printf '%s\n' "$s" > "$STUB_LIVE"
  deny hung
  ck_eq  "4 a $s session is refused"                       "$RC" 1
  ck_has "4 and the refusal names it"                      "$OUT" "the hand is $s"
done
ck_eq  "4 none of them got a key"                          "$(sent)" ""

# --- 5. a key that cannot be sent ------------------------------------------------
fresh waiting settled
touch "$STUB_SENDFAIL"
deny hung
ck_eq  "5 a failed send fails"                             "$RC" 1
ck_has "5 and says so"                                     "$OUT" "could not deny the dialog"
ck_eq  "5 and records nothing"                             "$(denied)" ""
fresh waiting settled
touch "$STUB_GONE"
deny hung
ck_eq  "5 a dialog gone by the backend's last look fails"  "$RC" 1
ck_has "5 and says it no longer reads waiting"             "$OUT" "no longer reads waiting"
ck_has "5 that it may have been answered there"            "$OUT" "may have been answered in its session"
ck_has "5 that nothing was sent"                           "$OUT" "Nothing was sent"
ck_not "5 and is not taken for a failed send"              "$OUT" "could not deny"
ck_eq  "5 and records nothing"                             "$(denied)" ""
ck_eq  "5 nor reads the session after"                     "$(reads)" 0
fresh waiting settled
sed -i.bak 's/^backend=.*/backend=bare/' "$META"; rm -f "$META.bak"
deny hung
ck_eq  "5 a backend that cannot deny is refused"           "$RC" 1
ck_has "5 by the backend's own word"                       "$OUT" "does not implement 'dismiss_dialog'"
ck_eq  "5 and records nothing"                             "$(denied)" ""

# --- 6. on disk, in the record ------------------------------------------------------
fresh waiting settled
before=$(cat "$STATUS")
mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null; }
touch -t 200001010000 "$STATUS"; mbefore=$(mtime "$STATUS")
deny hung
ck_eq  "6 one line in the errand's record"                 "$(denied | grep -c .)" 1
ck_has "6 with its outcome"                                "$(denied)" " cleared"
ck_has "6 and its time"                                    "$(denied)" "denied=20"
fresh waiting waiting; deny hung
ck_has "6 a dialog that stayed is recorded as such"        "$(denied)" " still-standing"
fresh waiting working; deny hung
ck_has "6 a hand that raced is recorded as such"           "$(denied)" " raced"
fresh waiting waiting; printf 'denied=old\n' >> "$META"; deny hung
ck_eq  "6 a second denial replaces the line, not adds one" "$(denied | grep -c .)" 1
fresh waiting settled
before=$(cat "$STATUS"); touch -t 200001010000 "$STATUS"; mbefore=$(mtime "$STATUS")
deny hung
ck_eq  "6 the status file is unchanged"                    "$(cat "$STATUS")" "$before"
ck_eq  "6 not even its mtime"                              "$(mtime "$STATUS")" "$mbefore"
fresh waiting settled
chmod a-w "$REEVE_HOME/state"
deny hung
chmod u+w "$REEVE_HOME/state"
ck_eq  "6 a record that cannot be written still denies"    "$RC" 0
ck_has "6 and says it is not on disk"                      "$OUT" "this denial is not on disk"

# --- 7. herdr ---------------------------------------------------------------------
# A fake herdr: STUB_CWD is the directory every pane reports, STUB_KEYFAIL makes
# send-keys fail, STUB_EXPLAIN is the `agent explain` document (a dialog by
# default), and argv is logged.
if ! command -v jq >/dev/null 2>&1; then
  printf 'skip  the herdr op needs jq, which this backend requires anyway\n'
else
  FAKE="$SCRATCH/fakebin"; mkdir -p "$FAKE"
  export STUB_LOG="$SCRATCH/argv"
  cat > "$FAKE/herdr" <<'HERDR'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
case "$1 $2" in
  'pane get')       printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s"}}}\n' "$3" "${STUB_CWD:-}" ;;
  'tab get')        printf '{"result":{"tab":{"tab_id":"%s","label":"someone else"}}}\n' "$3" ;;
  'pane send-keys') [ -n "${STUB_KEYFAIL:-}" ] && exit 1; printf '{"result":{"type":"ok"}}\n' ;;
  'agent explain')  printf '%s\n' "${STUB_EXPLAIN-{\"state\":\"blocked\"}}" ;;
  'session list')   printf '{"sessions":[{"name":"stub","default":true,"socket_path":"/fake/herdr.sock"}]}\n' ;;
  *) exit 1 ;;
esac
HERDR
  chmod +x "$FAKE/herdr"
  # Inside a herdr pane, as a reeve runs: its socket named. Section 7b is the
  # repro that strips it.
  hd() { : > "$STUB_LOG"; ( PATH="$FAKE:$PATH" REEVE_HERDR_SESSION=stub REEVE_IDENT_TRIES=1 \
         HERDR_SOCKET_PATH=/fake/herdr.sock; \
         . "$ROOT/backends/herdr.sh"; reeve_backend_herdr_dismiss_dialog "$@" ) 2>/dev/null; }
  copy="$SCRATCH/copy"; mkdir -p "$copy"; copy=$(cd -P "$copy" && pwd -P)
  sum=$(printf '%s' "$copy" | cksum | cut -d' ' -f1)
  hd 'w7|w7:p9|w7:t9'; rc=$?
  ck_eq  "7 herdr sends Escape"                            "$rc" 0
  ck_has "7 to the target's own pane, on its session"      "$(cat "$STUB_LOG")" "pane send-keys w7:p9 esc --session stub"
  ck_not "7 and nothing that could answer yes"             "$(cat "$STUB_LOG")" "enter"
  ck_not "7 nor any text"                                  "$(cat "$STUB_LOG")" "pane run"
  for doc in '{"state":"working"}' '{"state":"idle","evaluated_rules":[{"id":"live_prompt_box","matched":true}]}' '' 'nonsense'; do
    STUB_EXPLAIN=$doc hd 'w7|w7:p9|w7:t9'; rc=$?
    ck_eq  "7 a pane no longer at a dialog, explain '${doc}', is rc 3" "$rc" 3
    ck_not "7 and gets no key"                             "$(cat "$STUB_LOG")" "send-keys"
  done
  STUB_EXPLAIN='{"state":"idle","evaluated_rules":[{"id":"live_prompt_box","matched":false}]}' hd 'w7|w7:p9|w7:t9'; rc=$?
  ck_eq  "7 a covered composer still reads as a dialog"    "$rc" 0
  ck_has "7 so it gets the key"                            "$(cat "$STUB_LOG")" "pane send-keys w7:p9 esc"
  STUB_KEYFAIL=1 hd 'w7|w7:p9|w7:t9'; rc=$?
  ck_eq  "7 a key herdr did not take is a failure"         "$rc" 1
  STUB_CWD=$copy hd "w7|w7:p9|w7:t9#c${sum}l1"; rc=$?
  ck_eq  "7 a pane that is still its own gets the key"     "$rc" 0
  ck_has "7 so"                                            "$(cat "$STUB_LOG")" "pane send-keys w7:p9 esc"
  ck_eq  "7 the screen is read again, after the identity, just before the key" \
         "$(cut -d' ' -f1,2 "$STUB_LOG" | tr '\n' ,)" "session list,pane get,agent explain,pane send-keys,"
  : > "$STUB_LOG"; ( PATH="$FAKE:$PATH" REEVE_IDENT_TRIES=1 HERDR_SOCKET_PATH=/fake/herdr.sock; \
    unset REEVE_HERDR_SESSION; \
    . "$ROOT/backends/herdr.sh"; reeve_backend_herdr_dismiss_dialog 'w7|w7:p9|w7:t9' ) 2>/dev/null; rc=$?
  ck_eq  "7 with no session set, the deny still goes"      "$rc" 0
  ck_eq  "7 the session is resolved once, up front, so nothing spawns between the read and the key" \
         "$(cut -d' ' -f1,2 "$STUB_LOG" | tr '\n' ,)" "session list,agent explain,pane send-keys,"
  STUB_CWD=/elsewhere hd "w7|w7:p9|w7:t9#c${sum}l1"; rc=$?
  ck_eq  "7 a pane that is someone else's now is refused"  "$rc" 1
  ck_not "7 and gets no key"                               "$(cat "$STUB_LOG")" "send-keys"
  ck_not "7 nor is its screen read"                        "$(cat "$STUB_LOG")" "agent explain"
  # 7b. A repro run in a herdr pane with its socket stripped, HERDR_ENV kept:
  # the default session is the liege's live one, so the key is never sent
  # there, and nothing is asked of it first either.
  : > "$STUB_LOG"
  err=$( ( PATH="$FAKE:$PATH" REEVE_IDENT_TRIES=1 HERDR_ENV=1 HERDR_PANE_ID=w7:p1 HERDR_TAB_ID=w7:t1; \
           unset REEVE_HERDR_SESSION REEVE_HERDR_SOCKET HERDR_SOCKET_PATH; \
           . "$ROOT/backends/herdr.sh"; reeve_backend_herdr_dismiss_dialog 'w7|w7:p9|w7:t9' ) 2>&1 >/dev/null ); rc=$?
  ck_eq  "7b no socket named: the deny refuses"            "$rc" 1
  ck_has "7b saying why"                                   "$err" "herdr: pane send-keys refused: it changes the server and no socket is named, so it is not sent to the default session. set REEVE_HERDR_SOCKET, or run inside a herdr pane"
  ck_eq  "7b and herdr is never run"                       "$(cat "$STUB_LOG")" ""
  : > "$STUB_LOG"; ( PATH="$FAKE:$PATH" REEVE_IDENT_TRIES=1 REEVE_HERDR_SOCKET=/fake/herdr.sock; \
    unset REEVE_HERDR_SESSION HERDR_SOCKET_PATH; \
    . "$ROOT/backends/herdr.sh"; reeve_backend_herdr_dismiss_dialog 'w7|w7:p9|w7:t9' ) 2>/dev/null; rc=$?
  ck_eq  "7b REEVE_HERDR_SOCKET names one: the deny goes"  "$rc" 0
  ck_has "7b with its key"                                 "$(cat "$STUB_LOG")" "pane send-keys w7:p9 esc"
  # A socket named that no running session listens on: a repro that named a
  # throwaway one to isolate itself. The key never goes to the default session.
  : > "$STUB_LOG"
  err=$( ( PATH="$FAKE:$PATH" REEVE_IDENT_TRIES=1 HERDR_SOCKET_PATH="$SCRATCH/throwaway.sock"; \
           unset REEVE_HERDR_SESSION REEVE_HERDR_SOCKET; \
           . "$ROOT/backends/herdr.sh"; reeve_backend_herdr_dismiss_dialog 'w7|w7:p9|w7:t9' ) 2>&1 >/dev/null ); rc=$?
  ck_eq  "7b a socket no session listens on: the deny refuses" "$rc" 1
  ck_has "7b saying which"                                 "$err" "herdr: pane send-keys refused: socket $SCRATCH/throwaway.sock is not a running herdr session"
  ck_eq  "7b asking only which session listens there"      "$(cut -d' ' -f1,2 "$STUB_LOG" | tr '\n' ,)" "session list,"
fi

echo
echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
