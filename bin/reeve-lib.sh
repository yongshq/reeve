#!/usr/bin/env bash
# Shared library for every reeve script. Sourced, never executed.
#
# Single owner of: path resolution, errand id validation, errand metadata,
# status-file reconciliation, and locking. Nothing else may reimplement these.
#
# Deliberately bash 3.2 compatible: macOS ships bash 3.2 and a fresh machine may
# have no newer bash on PATH. No associative arrays, no ${var,,}, no mapfile.

set -uo pipefail

# Pin collation for pattern matching. Under many UTF-8 locales (en_PH.UTF-8 is
# one) a glob `[a-z]` also matches UPPERCASE letters, because the collation order
# interleaves case. Without this, an id like "Bad_ID" passes validation and
# becomes a real branch name and a real directory. LC_COLLATE only, not LC_ALL,
# so UTF-8 output is unaffected.
LC_COLLATE=C
export LC_COLLATE

# --- paths ------------------------------------------------------------------
# REEVE_ROOT is this repo (code). REEVE_HOME is the operational home (state).
# Separating them is what lets one checkout serve several homes.

reeve_root() {
  if [ -n "${REEVE_ROOT:-}" ]; then printf '%s\n' "$REEVE_ROOT"; return; fi
  # resolve from this file's location, following symlinks
  local src="${BASH_SOURCE[0]}" dir
  while [ -L "$src" ]; do
    dir=$(cd -P "$(dirname "$src")" && pwd)
    src=$(readlink "$src")
    case $src in /*) ;; *) src="$dir/$src" ;; esac
  done
  cd -P "$(dirname "$src")/.." && pwd
}

reeve_home() { printf '%s\n' "${REEVE_HOME:-$HOME/.reeve}"; }

REEVE_ROOT_D=$(reeve_root)
REEVE_HOME_D=$(reeve_home)

errand_dir()  { printf '%s/errands/%s\n' "$REEVE_HOME_D" "$1"; }
brief_file()  { printf '%s/errands/%s/brief.md\n' "$REEVE_HOME_D" "$1"; }
report_file() { printf '%s/errands/%s/report.md\n' "$REEVE_HOME_D" "$1"; }
# The status file lives in the errand directory, NOT in state/, and that is a
# deliberate security boundary rather than tidiness. A hand runs with tool
# access to its working copy plus exactly one extra directory. Keeping the
# brief it reads, the status it appends to, and the report it writes all inside
# that one directory means the grant is a single path, and the reeve's own
# records in state/ stay outside everything a hand can reach.
status_file() { printf '%s/errands/%s/status\n' "$REEVE_HOME_D" "$1"; }
meta_file()   { printf '%s/state/%s.meta\n' "$REEVE_HOME_D" "$1"; }
config_file() { printf '%s/config/%s\n' "$REEVE_HOME_D" "$1"; }


# --- process markers --------------------------------------------------------
# Two files in state/, one shape, one line: `<pid> <epoch seconds> <poll>`.
#
#   .sentry.lock      a caretaker saying it is the cleaner for this home
#   .sentry.watch-*   a foreground watch saying a reeve is watching this home
#
# Both exist to answer the same question from the other side, "is the process
# that wrote this still there", so both answer it the same way. A pid alone
# cannot: a process killed with -9 leaves its pid behind, pids are reused, and
# an unrelated process of the same user inheriting that number reads as alive
# under `kill -0` forever.
#
# So the writer refreshes its own timestamp every poll and a reader believes a
# marker only while BOTH hold: the pid is alive, AND it was refreshed recently
# enough that the process really is still polling. The poll interval travels
# inside the marker because the reader has no other way to know the writer's.
# The allowance is three intervals and five seconds: one iteration costs about
# one interval, whether it spends it in the backend's native wait or in the
# sleep that replaces it, so three is slack for a loaded machine rather than a
# guess.
#
# These live here rather than in bin/reeve-sentry because the sentry is no
# longer the only reader. bin/reeve-dispatch asks the same question to find out
# whether anything at all will report the hand it just sent out, and a dispatch
# that answered it with its own second copy of the staleness rule would drift
# from the one the sentry enforces.
lock_marker()  { printf '%s/state/.sentry.lock\n' "$REEVE_HOME_D"; }
watch_marker() { printf '%s/state/.sentry.watch-%s\n' "$REEVE_HOME_D" "$1"; }

marker_stamp() { # marker_stamp <file> <poll>   write or refresh, whole, atomic
  local f=$1 p=${2:-15} tmp="$1.new.$$"
  # `2>/dev/null` BEFORE the redirection it is there to silence, for the reason
  # marker_read gives below: they are applied left to right, so a failing
  # `> "$tmp"` on an unwritable home is reported by the shell on whatever stderr
  # is at that moment, and written the other way round that is the real one.
  printf '%s %s %s\n' "$$" "$(date +%s)" "$p" 2>/dev/null > "$tmp" \
    || { rm -f "$tmp"; return 1; }
  mv "$tmp" "$f" 2>/dev/null || { rm -f "$tmp"; return 1; }
  return 0
}

# The path is an argument, never `< "$f" 2>/dev/null`: redirections are applied
# left to right, so the shell reports a missing file itself, on its own stderr,
# before the redirection that was meant to hide it is in effect. A caretaker
# that has to be silent cannot afford to say that, and it did.
marker_read() { cat "$1" 2>/dev/null; }

marker_mine() { case $(marker_read "$1") in "$$ "*) return 0 ;; esac; return 1; }

marker_alive() { # marker_alive <marker contents>
  local fields=${1:-} pid ts p now
  set -- $fields
  pid=${1:-}; ts=${2:-}; p=${3:-}
  case $pid in ''|*[!0-9]*) return 1 ;; esac
  case $ts  in ''|*[!0-9]*) return 1 ;; esac
  case $p   in ''|*[!0-9]*) p=15 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  now=$(date +%s)
  [ $(( now - ts )) -le $(( p * 3 + 5 )) ]
}

# Is a caretaker holding this home right now.
caretaker_live() { marker_alive "$(marker_read "$(lock_marker)")"; }

# Is ANY session watching this home right now. Used for one question by the
# sentry: an errand with no recorded owner cannot be judged by its owner's
# liveness, so the blanket answer is the only safe one for those.
watch_live() {
  local f
  for f in "$REEVE_HOME_D/state"/.sentry.watch-*; do
    [ -f "$f" ] || continue
    marker_alive "$(marker_read "$f")" && return 0
  done
  return 1
}

# Is THIS session watching this home right now: its own marker, under the same
# staleness rule. The question a caretaker asks about an errand's owner, because
# an owner that is merely alive is a reeve between watches, and only one that is
# watching will report the errand and clean it up itself.
watch_live_for() { # watch_live_for <session>
  [ -n "${1:-}" ] || return 1
  marker_alive "$(marker_read "$(watch_marker "$1")")"
}

# Is a /clear's carry (reeve-session-start --carry) still under way for this
# session record: carry.pending present and carry absent, with the carry's pid
# alive, or with no pid yet inside <budget> seconds of the mark (the launch not
# yet started, never one that never will). A carry killed outright leaves its
# mark behind with a dead pid, and that is not under way. Shared by
# bin/reeve-sentry, which waits on it, and reeve-session-start --resume.
carry_running() { # carry_running <session dir> <budget>
  local d=$1 pid m
  [ -f "$d/carry.pending" ] && [ ! -f "$d/carry" ] || return 1
  pid=$(head -n 1 "$d/carry.pending" 2>/dev/null | tr -cd '0-9')
  [ -z "$pid" ] || { kill -0 "$pid" 2>/dev/null; return; }
  m=$(file_mtime "$d/carry.pending") || return 1
  case $m in ''|*[!0-9]*) return 1 ;; esac
  [ $(( $(date +%s) - m )) -lt "${2:-20}" ]
}

# --- pending wakes ----------------------------------------------------------
# A reeve is woken by bin/reeve-sentry and by nothing else, so a reeve that
# dispatches and then sits idle has nothing watching on its behalf at all. What
# a dispatch leaves running is a caretaker, and a caretaker is silent by
# contract. It used to clean up after a finished hand and tell nobody, because
# it had no reeve to tell. That was the whole of the missed wake. The one
# `done:` line the household exists to deliver was seen only by the process that
# then freed the hand's session and blanked its target, which put the errand out
# of reach of every watch that might have started afterwards.
#
# So a caretaker hands the line over instead of consuming it. One file per
# OWNING session, because the home is shared and a wake belongs to the reeve
# that briefed the errand. Appended to by whoever cleans up, drained a line at a
# time by the owner, and durable, because the whole point is a reeve that is not
# looking yet.
#
# A reeve that resets does not need these: a new session has a new id, and the
# contract already has it rebuild every errand from the status files at
# startup, which is the stronger recovery path and the reason nothing here has
# to survive a change of owner.
#
# A SPOOL, one file per wake, not one file per session holding a line each.
# The file-per-session shape this replaces was read with head, rewritten with
# tail and moved into place, and every one of those three steps is a window:
# measured on the shape it replaces, 200 appends against one draining reader
# lost 54, and two readers over 60 queued lines delivered one line each, twice,
# and destroyed the other 59. A reader that never rewrites a file a writer may
# be appending to has no such window, and two readers cannot collide over a
# file that only one of them can rename.
#
# The whole channel therefore holds to two rules, and the second is the one
# that was missing:
#
#   a writer only ever CREATES a file, under a name nobody else can take
#   a reader only ever REMOVES one, and only after its line reached stdout
#
# Delivery that has not happened yet is a file still on disk, so a reader that
# dies mid-delivery, at a closed pipe or under a kill, costs one poll of latency
# rather than the line.
#
# Inside the owning session's directory rather than beside it, so the one rule
# that collects a session's records (sessions_prune, which never touches a
# session that still owns a live errand) covers the spool with no second rule to
# keep in step with the first.
wake_dir() { # wake_dir <session>
  printf '%s/state/sessions/%s/wake\n' "$REEVE_HOME_D" "$1"
}

# One spool entry: three key=value lines, `say` last and never more than one
# line, because the reeve reads exactly one line per wake.
#
#   errand=<id>     which errand this is about, so delivery can mark it reported
#   lines=<count>   how much of that errand's log the line accounts for
#   say=<the line>  the wake itself, verbatim
#
# Names are `<epoch seconds>.<pid>.<sequence>`, zero padded so a plain glob
# sorts them, and the sequence is found by trying the next one until `ln`
# succeeds. `ln` is the atomic primitive for the same reason the caretaker's
# lock uses it: it fails if the name is taken, so two writers can never agree on
# one name, and macOS ships no flock. Within one second two writers are ordered
# by pid rather than by arrival, which is a known and harmless imprecision:
# order is a courtesy here, delivery is not.
wake_leave() { # wake_leave <session> <line> [<errand>] [<log lines>]
  local d tmp n name
  [ -n "${1:-}" ] || return 1
  d=$(wake_dir "$1")
  mkdir -p "$d" 2>/dev/null || return 1
  tmp="$d/.new.$$.${RANDOM:-0}"
  # The redirections are in this order for the reason marker_read gives: the
  # shell applies them left to right and reports a failing `> "$tmp"` itself,
  # on the stderr in force at that point. Written `> "$tmp" 2>/dev/null` this
  # leaked `Permission denied` out of a caretaker, into state/sentry.log, and out
  # of reeve-adopt onto the liege's terminal, which is the exact defect the note
  # a hundred lines above documents as fixed.
  { printf 'errand=%s\n' "${3:-}"
    printf 'lines=%s\n'  "${4:-}"
    printf 'say=%s\n'    "$2"
  } 2>/dev/null > "$tmp" || { rm -f "$tmp"; return 1; }
  # WAKE_SEQ carries the last name this process took, so a caretaker leaving
  # several lines in one second walks forward instead of rescanning from zero
  # each time. Only ever a hint: the loop is what guarantees the name.
  n=${WAKE_SEQ:-0}
  while :; do
    name=$(printf '%s.%s.%05d' "$(date +%s)" "$$" "$n")
    ln "$tmp" "$d/$name" 2>/dev/null && break
    n=$((n + 1))
    [ "$n" -lt 100000 ] || { rm -f "$tmp"; return 1; }
  done
  WAKE_SEQ=$((n + 1))
  rm -f "$tmp"
  return 0
}

# Everything in this session's spool that is free to be delivered, oldest first.
#
# A reader claims an entry by renaming it to `<name>.claimed.<its pid>.<epoch>`,
# which is what stops two readers delivering one line twice: the rename succeeds
# for exactly one of them. A claim is not a lock, though, and must never outlive
# the process holding it, so a claim whose holder is gone is free again.
#
# Gone is decided by marker_alive, the function, not by a second copy of its
# rule: the pid alive AND the claim young enough that the process really can
# still be delivering. `kill -0` alone said the first half only, and pids are
# reused, so an unrelated process inheriting the number hid the line for its
# whole life. Orphaned claims are not rare enough to wave away either: a listing
# trimmed with `head` leaves exactly one every time, because the reader dies at
# the closed pipe between the rename and the `rm`.
#
# Hence the timestamp in the name. A claim with none, which is every claim a
# reeve of an earlier version left behind, reads as expired and is retried: a
# duplicate is noise where silence is the defect this channel exists to remove.
wake_pending() { # wake_pending [<session>]
  local s d f b claim pid ts
  s=${1:-$(reeve_session)}; [ -n "$s" ] || return 1
  d=$(wake_dir "$s"); [ -d "$d" ] || return 1
  for f in "$d"/*; do
    [ -f "$f" ] || continue
    b=${f##*/}
    case $b in
      *.claimed.*)
        claim=${b##*.claimed.}
        pid=${claim%%.*}; ts=${claim#*.}
        [ "$ts" = "$claim" ] && ts=''
        # Somebody is delivering it right now. Leave it to them.
        marker_alive "$pid $ts" && continue
        ;;
    esac
    printf '%s\n' "$f"
  done
}

wake_field() { # wake_field <spool file> <key>
  local line key=$2
  [ -f "$1" ] || return 1
  while IFS= read -r line; do
    case $line in "$key="*) printf '%s\n' "${line#"$key="}"; return 0 ;; esac
  done < "$1"
  return 1
}

wake_claim() { # wake_claim <spool file>   prints the claimed path
  local f=$1 c
  c="${f%%.claimed.*}.claimed.$$.$(date +%s)"
  if [ "$f" != "$c" ]; then mv "$f" "$c" 2>/dev/null || return 1; fi
  printf '%s\n' "$c"
}

wake_release() { # wake_release <claimed path>   hand it back undelivered
  local c=$1 f
  f=${c%%.claimed.*}
  [ "$c" = "$f" ] && return 0
  mv "$c" "$f" 2>/dev/null || return 1
}

# Deliver the oldest pending wake for this session: one line, on stdout, then
# the file goes.
#
# In that order, and the order is the fix. The shape this replaces cleared the
# line and then handed it back, so `reeve-status --all | head -1` printed one
# signal, destroyed the next on the write that failed, and left the third:
# measured, three in, one delivered, one gone. Writing first means a write that
# fails leaves the entry exactly where it was, and a reader killed mid-line
# leaves a claim its own death frees.
#
# Delivering also marks the ERRAND reported, so the wake IS the report rather
# than a second copy of one. Without that the reeve wakes twice for one finished
# hand: once for the line the caretaker left and again on the next watch, off the
# errand still standing in live_errands with nothing recorded against it.
#
# Through wake_reported, and never by writing the errand's cursor. A cursor is
# how far a watch has READ that errand's log, and a delivery reads none of it:
# advancing it here marked every earlier line reported too, and, worse, made the
# errand invisible to every later watch on the strength of a `printf` that
# succeeded. A `printf` into a pipe succeeds whatever the far end does with it,
# so `reeve-status --all | grep something-else` swallowed the line and silenced
# the errand permanently. What stops that is above this function, in the reader:
# see bin/reeve-status, which delivers a listing's lines on stderr so a filter on
# the listing cannot eat them.
#
# Three results, because two of them used to be one: 0 a line was delivered, 1
# the spool held nothing, 2 it held something that could not be delivered. An
# unwritable spool used to report as an empty one, and a reeve was told nothing
# is in flight while its own records said otherwise.
wake_deliver() { # wake_deliver [<session>]
  local s f c say saw=no
  s=${1:-$(reeve_session)}; [ -n "$s" ] || return 1
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    saw=yes
    c=$(wake_claim "$f") || continue
    # No `say=` at all is not a wake, it is a corrupt or foreign file. Delivered,
    # it printed an empty line and consumed the entry, which reaches the reeve as
    # an actionable wake with no reason in it. Set aside under a dot name instead,
    # where the glob cannot see it and a human still can.
    if ! say=$(wake_field "$c" say); then
      mv "$c" "${c%/*}/.unreadable.${c##*/}" 2>/dev/null || rm -f "$c"
      continue
    fi
    printf '%s\n' "$say" || { wake_release "$c"; return 2; }
    wake_reported "$(wake_field "$c" errand)" "$(wake_field "$c" lines)"
    rm -f "$c"
    return 0
  done <<WAKE_DELIVER_EOF
$(wake_pending "$s")
WAKE_DELIVER_EOF
  [ "$saw" = no ] || return 2
  return 1
}

# One event is one report: record that this errand's log has been reported, as a
# count of status lines, in the errand's delivered file.
#
# Beside the cursor and not in it, because they are two different facts about the
# same question. The cursor says a watch read this much of the log and said so;
# the delivered count says the caretaker's line about it was handed over and
# taken. bin/reeve-sentry's reported_done asks both, and either alone is enough.
#
# Never backwards, for the same reason the cursor is never moved backwards: a
# stamp already further along accounted for more of the log than this line does,
# and letting a stale wake drop it puts the errand back in live_errands to be
# reported a second time, which is the duplicate this stamp exists to prevent.
#
# Only ever onto a record that exists. A wake naming an errand this home has no
# record of, which is what a foreign or long-superseded spool entry looks like,
# is delivered and then forgotten rather than given a record of its own.
#
# A failure to record is said out loud, once, in the household's own voice. The
# line itself is already out, so what is lost is the memory of having said it,
# which costs a duplicate report later and never the report: see delivered_set
# for why that is the only outcome, and docs/supervision.md for the promise it qualifies.
wake_reported() { # wake_reported <errand> <lines>
  local id=${1:-} n=${2:-} cur
  case $id in ''|*[!a-z0-9-]*) return 0 ;; esac
  case $n  in ''|*[!0-9]*)     return 0 ;; esac
  [ -f "$(meta_file "$id")" ] || return 0
  cur=$(delivered_get "$id") || cur=0
  [ "$n" -gt "$cur" ] || return 0
  delivered_set "$id" "$n" && return 0
  warn "delivered the wake for $id but could not record it in $(delivered_file "$id"), so it may be reported again"
  return 1
}

# The pending lines without taking any of them, for a caller that is answering
# some other question. Anything that reads the errands programmatically goes
# through this or through `reeve-status --no-wake`: a wake consumed by a command
# run to ask something else is a wake nobody ever sees.
wake_peek() { # wake_peek [<session>]
  local s f
  s=${1:-$(reeve_session)}; [ -n "$s" ] || return 1
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    wake_field "$f" say
  done <<WAKE_PEEK_EOF
$(wake_pending "$s")
WAKE_PEEK_EOF
}

# Carry one errand's pending wakes to a new owner, and print how many moved.
#
# Adoption rewrites `session=` and the wake is addressed to a session, so
# without this the line stays in a mailbox belonging to a reeve that is, by the
# rule adoption is allowed under, provably gone. Copy first and remove second,
# deliberately: interrupted between the two the line is delivered twice, and a
# duplicate is noise where a loss is the whole defect.
wake_move() { # wake_move <from session> <to session> <errand>
  local from=${1:-} to=${2:-} id=${3:-} f moved=0
  [ -n "$from" ] && [ -n "$to" ] && [ -n "$id" ] || { printf '0\n'; return 1; }
  [ "$from" = "$to" ] && { printf '0\n'; return 0; }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ "$(wake_field "$f" errand)" = "$id" ] || continue
    wake_leave "$to" "$(wake_field "$f" say)" "$id" "$(wake_field "$f" lines)" || continue
    rm -f "$f"
    moved=$((moved + 1))
  done <<WAKE_MOVE_EOF
$(wake_pending "$from")
WAKE_MOVE_EOF
  printf '%s\n' "$moved"
}

# How much of an errand's status log a WATCH has read and reported, as a count of
# lines. bin/reeve-sentry is its only writer. Here rather than there because
# wake_reported above records the other half of the same question, a report that
# came through the spool instead, and the two answers belong next to each other.
# With a second argument, the cursor one `--all` watch keeps over an errand not
# its own, `<id>@<its session>`, empty for a watch that cannot name its session,
# so it never stands for the owner's: the same split as stale_file's gone latch.
cursor_file() { # cursor_file <id> [<watching session>]
  if [ $# -ge 2 ]; then printf '%s/state/.cursor-%s@%s\n' "$REEVE_HOME_D" "$1" "$2"
  else printf '%s/state/.cursor-%s\n' "$REEVE_HOME_D" "$1"; fi
}

# That other half, as a file of its own beside the cursor: how much of the log
# was handed over as a caretaker's line and taken, as a count of lines.
#
# Its own file because it has its own writer, and that is the whole point. It
# lived in the errand's record for one commit, and meta_set is read modify write:
# it reads the record, drops one key, appends the new value and renames the
# result over the top. Every other field's writer does the same, so a reader
# stamping a delivery inside a caretaker's `woke=` or a teardown's `tornDown=`
# loses its update to whichever rename lands last. Measured over 200 fully
# overlapped pairs, on the commit this replaces: against `woke=` the stamp went
# 97 times and `woke=` itself 103, against `tornDown=` 102 against 98. Every
# single pair lost one or the other, and a lost stamp is an errand back in
# live_errands and reported to the reeve a second time. One file, one writer, and
# there is no update to lose: the same rig reads 0 lost on either side here.
#
# Absent means absent, never delivered. Every errand briefed before this file
# existed has none, and reads exactly as it always did: nothing reported, so the
# next watch reports it.
delivered_file() { printf '%s/state/.delivered-%s\n' "$REEVE_HOME_D" "$1"; }

# Prints the count, or nothing and rc 1 when there is none to read. A file that
# is missing, unreadable, empty or not a number is all one answer, the same
# answer an errand from before this file gives: not delivered.
delivered_get() { # delivered_get <errand>
  local v
  v=$(cat "$(delivered_file "$1")" 2>/dev/null | tr -d '[:space:]')
  case $v in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$v"
}

# Written whole, through a temp file and a rename, the way wake_leave writes a
# spool entry: a reader arriving mid-write sees the old count or the new one and
# never half of either.
#
# Both redirections guarded, and `2>/dev/null` FIRST, because the shell applies
# them left to right and reports a failing `> "$tmp"` itself on whatever stderr
# is in force at that point. Unguarded here, an unwritable home put three shell
# error lines into the stream a listing delivers its notifications on: two from
# the redirections and one from the mv that then had nothing to move. That stream
# is the channel, and contaminating it is not how a home reports being read only.
# meta_set's own unguarded message is left exactly as it is, deliberately: it is
# the only sign some homes give, and it is not written into this channel.
delivered_set() { # delivered_set <errand> <count>
  local f tmp
  f=$(delivered_file "$1"); tmp="$f.$$"
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  printf '%s\n' "$2" 2>/dev/null > "$tmp" || { rm -f "$tmp" 2>/dev/null; return 1; }
  mv "$tmp" "$f" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
}

# Here rather than in bin/reeve-sentry, its first reader, because the sweep in
# bin/reeve-teardown asks the same question before it cleans up another
# session's errand.
#
# A terminal errand whose whole log has already been reported is no longer work
# in flight for a WATCH, whatever is still on disk: a mason keeps its copy and
# branch until the liege lands them, and that wait is the liege's, not something
# to keep polling over.
#
# Two records answer that, and they are two different facts:
#
#   its cursor covers the log      a watch read it and said so, in
#                                  bin/reeve-sentry's check_one
#   its delivered file covers it   the caretaker's line about it was handed to
#                                  this session's spool and taken from there
#
# Either alone is enough, and a delivery writes only the second. The first is a
# READ position and a delivery reads no log: written from there it marked every
# earlier line reported too, and it silenced the errand for good on a `printf`
# whose far end may have been a `grep` that threw the line away.
#
# A caretaker still makes no reports, and WRITES neither record. It reads them,
# for the single question below: whether a report is still owed. It did not, and
# so it re-announced an errand the reeve had reported long ago, once per
# caretaker process, for as long as the branch went unlanded.
#
# This is the lifetime that keying in-flight off `target=` used to give a watch
# by accident, restored deliberately: it ends the watch once it has said its
# piece, instead of ending it the moment a cleanup blanked a field.
#
# With a watching session, the `--all` watch's own cursor over an errand not its
# own counts as a third, for that watch alone. Only bin/reeve-sentry's
# live_errands passes one: the caretaker never does, so whether a wake is still
# owed stays the owner's question.
reported_done() { # reported_done <id> [<watching session>]
  local i=$1 total seen
  case $(status_field "$i" state) in done|failed) ;; *) return 1 ;; esac
  total=$(status_lines "$(status_file "$i")")
  seen=$(cat "$(cursor_file "$i")" 2>/dev/null | tr -d '[:space:]')
  case $seen in ''|*[!0-9]*) ;; *) [ "$seen" = "$total" ] && return 0 ;; esac
  if [ $# -ge 2 ]; then
    seen=$(cat "$(cursor_file "$i" "$2")" 2>/dev/null | tr -d '[:space:]')
    case $seen in ''|*[!0-9]*) ;; *) [ "$seen" = "$total" ] && return 0 ;; esac
  fi
  # delivered_get is the one reader of that file, and it answers absent,
  # unreadable and malformed the same way: nothing reported here.
  seen=$(delivered_get "$i") || return 1
  [ "$seen" = "$total" ]
}

# Does this errand still owe its owner a wake. Two ways it does not, and they
# are two different facts:
#
#   a wake was already left for it   `woke=` in its record, written by whichever
#                                    caretaker left it, durable and home wide
#   the owner already reported it    its cursor covers the whole log, so the
#                                    reeve has said this out loud already
#
# Either one alone is enough, and without them a false wake is the result. Both
# were measured: three successive caretakers left three identical lines about
# one errand the watch had already reported, and every dispatch starts a
# caretaker. A false alarm is worse than no guard at all, which is what the
# errand that built this channel was told in the first place.
wake_owed() { # wake_owed <id>
  [ -z "$(meta_get "$1" woke '')" ] || return 1
  ! reported_done "$1"
}

# --- session identity -------------------------------------------------------
# One home is shared by every reeve on this machine, so an errand id alone
# cannot say who is watching it. A session owns the errands it briefed, and a
# sentry reports and reaps only its own. Without this, one reeve absorbs
# another's wake and tears down a scout that was never its business: a scout
# commits nothing, so the landed-work guard has nothing to refuse over and the
# copy goes.
#
# The id costs nothing to obtain. Claude Code exports CLAUDE_CODE_SESSION_ID
# into every tool call, so a script invoked by a reeve inherits it already.
# REEVE_SESSION overrides it, for another harness and for the tests.
#
# An unresolved session is EMPTY, never a fallback value. Two sessions that
# both guessed the same name would own each other's errands, which is the exact
# failure this exists to prevent. Callers fail closed on empty: read and
# dispatch are fine, reaping is not.
reeve_session() {
  local s=${REEVE_SESSION:-${CLAUDE_CODE_SESSION_ID:-}}
  # A session id becomes a directory name, so it is validated the way an errand
  # id is, with negated classes under LC_COLLATE=C. Anything else is unusable
  # rather than sanitised: a silently rewritten id is a wrong owner.
  case $s in
    '') printf '' ;;
    *[!A-Za-z0-9._-]*) printf '' ;;
    .|..) printf '' ;;
    *) printf '%s' "$s" ;;
  esac
}

session_dir() { printf '%s/state/sessions/%s\n' "$REEVE_HOME_D" "$1"; }

# The heartbeat. A session that dies leaves errands nobody watches, and
# reeve-adopt and `reeve-status --orphans` must not take them from an owner that
# is still there, so something has to say "still here" without a daemon and
# without a pid: a pid is reused, and a reused pid would hand one session's
# errands to a stranger. The caretaker no longer reads it: it asks whether an
# owner is WATCHING, by that session's watch marker, not whether it is alive.
#
# Called from the commands that mean a reeve is actually working (brief, status,
# adopt, doctor) and from the sentry's poll loop, plus the statusline gauge,
# which is the one writer that keeps saying so while a session sits idle: only
# given statusLine.refreshInterval inside session-stale, since Claude Code
# otherwise re-runs a statusline on events alone. reeve-doctor checks it.
# NOT called on sourcing this file: reeve-dispatch promises a --dry-run changes
# nothing, and a heartbeat written by merely loading the library would break
# that promise from underneath it.
session_touch() {
  local s d; s=$(reeve_session); [ -n "$s" ] || return 0
  # Only ever inside a home that already exists. Creating one here would make
  # `reeve-doctor` stop saying "run install.sh" on a machine that never has.
  [ -d "$REEVE_HOME_D/state" ] || return 0
  d=$(session_dir "$s"); mkdir -p "$d" 2>/dev/null || return 0
  printf '%s\n' "$(date +%s)" 2>/dev/null > "$d/seen.$$" || return 0
  mv -f "$d/seen.$$" "$d/seen" 2>/dev/null || rm -f "$d/seen.$$"
  # And from where: a session resumed in another pane (`claude --resume`) would
  # otherwise keep the old pane on record until something asked its name, and a
  # new reeve in that old pane would read as this one replaced. Never from a
  # hand: its tab is not a reeve's pane, and a hand that shares its reeve's
  # session id would otherwise move the reeve's record into the hand's tab.
  [ -n "${REEVE_HAND:-}" ] || pane_store "$s"
  # Which harness, where it says so, so a resume hint names its own command.
  [ -n "${REEVE_HAND:-}" ] || [ -f "$d/harness" ] || [ "$s" != "${CLAUDE_CODE_SESSION_ID:-}" ] \
    || printf 'claude\n' > "$d/harness" 2>/dev/null || :
  # Saying "still here" is also the moment to clear out those who are not.
  sessions_prune_maybe
}

# Three answers, not two, and the third is the one that matters.
#
#   alive    refreshed inside the window, so its reeve is still there
#   dead     it heartbeat once and stopped, so its reeve is provably gone
#   unknown  it never heartbeat at all
#
# `dead` is a proof and `unknown` is an absence, and only a proof may authorise
# tearing somebody's errand down. Collapsing the two would make every session
# that has not yet watched anything look gone, and its live errands would be
# reaped out from under it. So an unknown session fails closed: never reaped,
# reported instead, which is the same rule reeve-context follows for a figure
# it cannot measure.
#
# Deliberately not a pid check. A pid is reused, and an unrelated process of
# this user inheriting that number would read as alive forever.
# Every claude session on this machine writes a record here, not only reeve
# ones, because the statusline gauge that feeds it renders for all of them. Left
# alone that grows without bound: one directory per session, forever.
#
# Two rules decide what may go, and the first is the one that matters.
#
# **Never prune a session that still owns a live errand.** `reeve-status
# --orphans` finds abandoned work by asking whether its OWNER is gone, and only
# a `dead` answer counts. A session with no record left answers `unknown`, which
# --orphans excludes on purpose, so pruning one would not tidy its errands away:
# it would make them invisible, still in flight, with nothing left to say who
# was supposed to be watching them.
#
# **Keep the recent past.** A record is evidence about a session that has just
# gone, and reeve-adopt refuses without it. The retention window is far longer
# than the staleness one for that reason: stale means "not watching now", while
# prunable means "long enough ago that nobody is going to ask".
#
# **Keep a reeve's name longer.** A record holding a name is a reeve's, and a
# reeve may sit quiet for weeks with its session still open: nothing touches the
# heartbeat while no turn runs. Pruned under it, the name went too, so its
# SessionEnd found no reeve and left no trail, and the next session in its pane
# could not resume it. Named records wait config/session-retain-named instead
# (default 90 days, never shorter than session-retain). There are few of them,
# one per reeve session, so the longer window costs little.
#
# Set session-retain to 0 to keep every record forever.
sessions_prune() {
  local retain named d sid owners keep now seen pruned=0
  retain=$(config_get session-retain 604800)
  case $retain in ''|*[!0-9]*) return 0 ;; esac
  [ "$retain" -gt 0 ] || return 0
  named=$(config_get session-retain-named 7776000)
  case $named in ''|*[!0-9]*) named=7776000 ;; esac
  [ "$named" -ge "$retain" ] || named=$retain
  [ -d "$REEVE_HOME_D/state/sessions" ] || return 0
  now=${REEVE_NOW:-$(date +%s)}

  # Owners of every errand still in flight, read once rather than per session.
  owners=$(ls "$REEVE_HOME_D/state"/*.meta 2>/dev/null | while read -r f; do
    i=$(basename "$f" .meta)
    [ -z "$(meta_get "$i" tornDown '')" ] || continue
    meta_get "$i" session ''
  done)

  keep=$(reeve_session)
  for d in "$REEVE_HOME_D"/state/sessions/*; do
    [ -d "$d" ] || continue
    sid=$(basename "$d")
    # Never this session, whatever its record looks like.
    [ "$sid" = "$keep" ] && continue
    lines_has "$sid" "$owners" && continue
    # An unreadable or absent mark falls back to the directory's own age, so a
    # record that was created and never written is not immortal.
    seen=''
    [ -f "$d/seen" ] && seen=$(tr -dc '0-9' < "$d/seen" 2>/dev/null)
    [ -n "$seen" ] || seen=$(file_mtime "$d" || echo "$now")
    [ $(( now - seen )) -gt "$retain" ] || continue
    [ -n "$(session_name "$sid")" ] && [ $(( now - seen )) -le "$named" ] && continue
    rm -rf "$d" 2>/dev/null && pruned=$((pruned + 1))
  done
  printf '%s\n' "$pruned"
}

# Pruning is bookkeeping, so it happens on its own rather than being something
# to remember. Rate limited hard: the scan is cheap but it runs behind every
# reeve-* call, and once an hour is plenty for a directory that grows by one
# entry per session.
sessions_prune_maybe() {
  local mark age now
  mark="$REEVE_HOME_D/state/sessions/.pruned"
  [ -d "$REEVE_HOME_D/state/sessions" ] || return 0
  now=${REEVE_NOW:-$(date +%s)}
  if [ -f "$mark" ]; then
    age=$(tr -dc '0-9' < "$mark" 2>/dev/null)
    case $age in ''|*[!0-9]*) age=0 ;; esac
    [ $(( now - age )) -ge "${REEVE_PRUNE_EVERY:-3600}" ] || return 0
  fi
  printf '%s\n' "$now" 2>/dev/null > "$mark" || return 0
  sessions_prune >/dev/null
}

# session_state: alive while `seen` is inside session-stale. With the
# statusline timer that keeps an idle reeve's seen fresh (reeve-doctor's
# heartbeat check), a reeve that dies without SessionEnd, a crash or a killed
# terminal, reads alive for up to session-stale after death however long it
# was idle before: until then a resume in its pane, reeve-adopt of its errands
# and reeve-name claim of its name all refuse. Without the timer, one idle past
# session-stale and then killed read dead at once, but an idle live one read
# dead too. The bound is session-stale either way; config/session-stale is the
# one lever on it.
session_state() { # session_state <sid> -> alive | dead | unknown
  local s=$1 f now seen
  [ -n "$s" ] || { printf 'unknown\n'; return; }
  f=$(session_dir "$s")/seen
  [ -f "$f" ] || { printf 'unknown\n'; return; }
  seen=$(tr -dc '0-9' < "$f" 2>/dev/null)
  [ -n "$seen" ] || { printf 'unknown\n'; return; }
  now=${REEVE_NOW:-$(date +%s)}
  if [ $(( now - seen )) -le "$(config_get session-stale 900)" ]
    then printf 'alive\n'
    else printf 'dead\n'
  fi
}

# --- reeve names ------------------------------------------------------------
# A session id is a uuid, which is identity and not something the liege can
# read in a sidebar. So each reeve also carries a short name, and a hand it
# sends out is labelled with it: `Scout of Aldric`. The id stays the
# authority everywhere; a name is presentation and is never matched to decide
# anything destructive.
#
# Two files in the session's own record: `name`, and `pane`, the terminal pane
# it runs in. The pane is what lets a name survive /clear: a pane runs one
# harness at a time, so another record naming this same pane is the session
# that this one replaced, and its name carries over.
#
# Unique among the reeves on this home that still hold theirs (holder_holds),
# never globally: a session long gone keeps its record, and refusing its name
# forever would empty the pool.

REEVE_NAME_POOL="Aldric Bran Cedric Edric Osric Godric Alaric Elric Wulf Hugh Odo Garth Merek
Roland Anselm Galen Ywain Leof Rowan Percy"

valid_reeve_name() {
  # ^[A-Za-z][A-Za-z-]{0,11}$, in negated classes under LC_COLLATE=C.
  case $1 in
    ''|*[!A-Za-z-]*) return 1 ;;
    [!A-Za-z]*)      return 1 ;;
  esac
  [ ${#1} -le 12 ]
}

# reeve_pane   this session's pane, as `<pane id>@<server socket>`. Pane ids are
# per server, herdr's counted per session, so the id alone would make two
# reeves on two servers one pane. Bare id when the socket is unknown. Whitespace
# dropped: the key is one field. No epoch: herdr restores its panes with their
# ids across a restart, so the same id there is the same pane, and the name
# following it is right.
#
# Inside hall (HALL_ENV=1) hall's own pair. hall sets the herdr pair to the same
# values in its panes, so a key read either way names one pane.
reeve_pane() {
  if [ "${HALL_ENV:-}" = 1 ]; then
    [ -n "${HALL_PANE_ID:-}" ] || return 0
    printf '%s%s' "$HALL_PANE_ID" "${HALL_SOCKET_PATH:+@$HALL_SOCKET_PATH}" | tr -d '[:space:]'
    return 0
  fi
  [ -n "${HERDR_PANE_ID:-}" ] || return 0
  printf '%s%s' "$HERDR_PANE_ID" "${HERDR_SOCKET_PATH:+@$HERDR_SOCKET_PATH}" | tr -d '[:space:]'
}

# reeve_workspace   the workspace this session's pane sits in, as `<workspace
# id>@<server socket>`, the shape a group id has (reeve_group), so the two
# compare. Nothing outside herdr or hall, or where the multiplexer does not say:
# a hand has it taken away at launch, being no reeve.
#
# Inside hall, read live from the pane (the backend's own_workspace, hall pane
# get): $HALL_WORKSPACE_ID names the workspace the pane started in, and a pane
# moved since leaves it naming the old one, so strict seating would keep the
# seat there and refuse a reeve in the workspace this one left. Unread, the
# workspace this very pane recorded for this reeve (hall_workspace_of), else
# the variable, as it always was; with it unset, none, as before. Asked once
# per command (reeve_workspace_load), never per record.
reeve_workspace() {
  if [ "${HALL_ENV:-}" = 1 ]; then
    reeve_workspace_load
    hall_workspace_of "$(reeve_session)"
    return 0
  fi
  [ -n "${HERDR_WORKSPACE_ID:-}" ] || return 0
  printf '%s%s' "$HERDR_WORKSPACE_ID" "${HERDR_SOCKET_PATH:+@$HERDR_SOCKET_PATH}" | tr -d '[:space:]'
}

# reeve_workspace_load   read the hall workspace reeve_workspace prints into
# _REEVE_WS, once for the variables it reads from: a later call in this shell,
# or in a subshell of it, asks hall nothing. Called where it runs in the shell
# of the command itself (pane_store, seat_rival, and a command before its first
# `$(seat_rival)`), since one made inside `$(...)` is lost with it. A long
# running loop (the sentry) clears _REEVE_WS_KEY each poll to read it afresh.
# A live read asked and not answered (a timeout, a busy server) sets
# _REEVE_WS_UNREAD, and _REEVE_WS then holds the variable's: neither it nor
# a workspace recorded earlier is known good, so hall_workspace_of and
# pane_store go by both.
reeve_workspace_load() {
  local key w=''
  [ "${HALL_ENV:-}" = 1 ] || return 0
  key="${HALL_WORKSPACE_ID:-}|${HALL_PANE_ID:-}|${HALL_SOCKET_PATH:-}|${REEVE_HAND:-}"
  [ "${_REEVE_WS_KEY:-}" = "$key" ] && return 0
  _REEVE_WS_KEY=$key _REEVE_WS='' _REEVE_WS_UNREAD=''
  [ -n "${HALL_WORKSPACE_ID:-}" ] || return 0
  if [ -n "${HALL_PANE_ID:-}" ] && [ -n "${HALL_SOCKET_PATH:-}" ] && [ -z "${REEVE_HAND:-}" ]; then
    w=$("$REEVE_ROOT_D/bin/reeve-backend" call own_workspace --backend hall 2>/dev/null | head -n 1)
    [ -n "$w" ] || _REEVE_WS_UNREAD=1
  fi
  [ -n "$w" ] || w=$HALL_WORKSPACE_ID
  _REEVE_WS=$(printf '%s%s' "$w" "${HALL_SOCKET_PATH:+@$HALL_SOCKET_PATH}" | tr -d '[:space:]')
  return 0
}

# hall_workspace_of <sid>   reeve_workspace inside hall, for that session,
# after reeve_workspace_load: the live read. Unread, the workspace recorded for
# this reeve by this very pane (workspace_recorded_here), else the variable's.
# The variable names the workspace the pane started in, so once the pane has
# moved it would compare this command's seat against the workspace it left:
# refusing it where a reeve sat down since, or letting it through where it
# sits now. The record was a good read of this same pane, so the command is
# judged as it was at that read.
hall_workspace_of() {
  local w=''
  [ -n "${_REEVE_WS_UNREAD:-}" ] && w=$(workspace_recorded_here "$1")
  printf '%s' "${w:-${_REEVE_WS:-}}"
}

# workspace_recorded_here <sid>   the `workspace` recorded for this pane by
# <sid>'s own record, else by the newest named record whose harness is this
# very one, still running, on this same pane: the session a /clear replaced,
# the same reeve, so its /clear or resume start is judged by the seat it
# recorded, not by the variable. Nothing otherwise.
workspace_recorded_here() {
  local s=$1 p k w h
  p=$(reeve_pane); [ -n "$p" ] || return 0
  if [ -n "$s" ] && pane_eq "$(session_pane "$s" | tr -d '[:space:]')" "$p"; then
    w=$(head -n 1 "$(session_dir "$s")/workspace" 2>/dev/null | tr -d '[:space:]')
    [ -n "$w" ] && { printf '%s\n' "$w"; return 0; }
  fi
  h=$(harness_pid); [ -n "$h" ] || return 0
  for k in $(harness_sharers "$h" "${s:-.}" | cut -d' ' -f3); do
    pane_eq "$(session_pane "$k" | tr -d '[:space:]')" "$p" || continue
    w=$(head -n 1 "$(session_dir "$k")/workspace" 2>/dev/null | tr -d '[:space:]')
    [ -n "$w" ] && { printf '%s\n' "$w"; return 0; }
  done
  return 0
}

# pane_eq <a> <b>   one pane. A record written before the socket was kept holds
# the bare id, and is that same pane when the ids match.
pane_eq() {
  [ -n "$1" ] && [ -n "$2" ] || return 1
  [ "$1" = "$2" ] && return 0
  case $1$2 in *@*@*) return 1 ;; esac
  [ "${1%%@*}" = "${2%%@*}" ]
}

# pane_gone <pane key> [<backend>]   0 only when the server the key names
# answers that the pane is not there. herdr's ids read `w4:p1`. A bare key has
# no server to ask, and a server that cannot be asked proves nothing: both are
# no. The backend is the one the pane's holder recorded (session_backend),
# herdr when none is given.
pane_gone() {
  local p=$1
  case $p in *@*) ;; *) return 1 ;; esac
  "$REEVE_ROOT_D/bin/reeve-backend" call pane_gone "${p%%@*}" "${p#*@}" --backend "${2:-herdr}" \
    >/dev/null 2>&1
}

# pane_vacant <pane key> [<backend>]   0 only when the server the key names
# answers that no harness runs in that pane: it is gone, or it fell back to a
# shell. What a reeve that crashed leaves behind. Anything that cannot be asked
# is a no.
pane_vacant() {
  local p=$1
  case $p in *@*) ;; *) return 1 ;; esac
  "$REEVE_ROOT_D/bin/reeve-backend" call pane_vacant "${p%%@*}" "${p#*@}" --backend "${2:-herdr}" \
    >/dev/null 2>&1
}

# pane_server_gone <pane key>   0 when the server socket the key names is an
# absolute path no file is at: that server is gone, so no harness runs in any
# of its panes. The one proof of vacancy that needs no answer from a server. A
# bare key, a relative path, or a socket file that is there (whether or not
# anything answers on it) is a no.
pane_server_gone() {
  local sock
  case $1 in *@/*) ;; *) return 1 ;; esac
  sock=${1#*@}
  [ ! -e "$sock" ] && [ ! -L "$sock" ]
}

# pane_asked <pane key> [<backend>]   what the pane's server says, one word:
# `vacant` (pane_vacant's yes, or pane_server_gone), `running` (it answered
# that a harness runs there: a backend's pane_vacant exit 3), or `unasked`
# (anything else: a bare key, a server that does not answer, a backend that
# cannot say). For wording a refusal; holder_holds decides.
pane_asked() {
  local p=$1 rc
  if pane_server_gone "$p"; then printf 'vacant\n'; return 0; fi
  case $p in *@*) ;; *) printf 'unasked\n'; return 0 ;; esac
  "$REEVE_ROOT_D/bin/reeve-backend" call pane_vacant "${p%%@*}" "${p#*@}" --backend "${2:-herdr}" \
    >/dev/null 2>&1
  rc=$?
  case $rc in
    0) printf 'vacant\n' ;;
    3) printf 'running\n' ;;
    *) printf 'unasked\n' ;;
  esac
}

# session_backend <sid>   the backend that session's pane lives on: the first
# word of its `place` record, herdr without one. Every record from before hall
# has none, and every one of those is a herdr pane.
session_backend() {
  local f b='' rest
  f=$(session_dir "$1")/place
  [ -f "$f" ] && { read -r b rest < "$f"; } 2>/dev/null
  printf '%s\n' "${b:-herdr}"
}

# --- the harness a session runs in ------------------------------------------
# A pane runs one harness at a time, unless one is started inside another: a
# claude run from a live reeve's own shell. Both record the same pane, so the
# pane alone cannot tell the /clear that carries a reeve on (same harness
# process, new session id) or its restart (the old process gone) from that
# nested rival (the old process still running, a different one asking). The
# harness process can: `harness-pid` in the session record, `<pid> <start
# time>`, the start time so a pid the system handed out again is never read as
# the old harness still running.

# harness_bins   the harness binaries this household knows, one per line, by
# the `bin` each harnesses/*.toml declares.
harness_bins() {
  sed -n 's/^bin[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$REEVE_ROOT_D"/harnesses/*.toml 2>/dev/null \
    | sed 's#.*/##' | grep .
}

# harness_pid   the pid of the harness this process runs under, or nothing.
# Up from this process, the first harness binary met, then on up while its
# parent is the same harness binary again, so a helper the harness runs as a
# child of itself reads as the harness. A nested harness sits under a shell of
# the outer one, so it stops there and is told apart. $REEVE_HARNESS_PID
# overrides it, a pid or empty for none: what bin/reeve-session-start hands the
# carry it detaches, which has no harness above it any more, and the tests.
harness_pid() {
  local p=$$ pp c b bins found='' fb='' n=0
  if [ -n "${REEVE_HARNESS_PID+set}" ]; then
    case $REEVE_HARNESS_PID in ''|*[!0-9]*) return 0 ;; esac
    printf '%s\n' "$REEVE_HARNESS_PID"; return 0
  fi
  command -v ps >/dev/null 2>&1 || return 0
  bins=$(harness_bins)
  while [ "$n" -lt 32 ]; do
    pp='' c=''
    read -r pp c <<HARNESS_PS_EOF
$(ps -o ppid=,comm= -p "$p" 2>/dev/null)
HARNESS_PS_EOF
    case $pp in ''|*[!0-9]*) break ;; esac
    b=${c##*/}
    # Up past the first match only while the parent is that same binary: a
    # harness another one runs directly, with no shell between, is its own.
    if [ -z "$found" ]; then
      [ -n "$b" ] && lines_has "$b" "$bins" && { found=$p; fb=$b; }
    elif [ "$b" = "$fb" ]; then found=$p
    else break
    fi
    [ "$pp" -gt 1 ] || break
    p=$pp; n=$((n + 1))
  done
  [ -n "$found" ] && printf '%s\n' "$found"
  return 0
}

# harness_stamp <pid> [legacy]   "<pid> <start time>" of a running process, or
# nothing. The start time in the C locale and UTC, so a reader whose TZ or
# locale differs from the writer's reads the same text. `legacy` reads it in
# the caller's own locale and zone instead: the form a stamp had before, which
# harness_state still accepts, so a reeve that was running when the household
# was upgraded is not read as gone.
harness_stamp() {
  local t
  case $1 in ''|*[!0-9]*) return 0 ;; esac
  if [ "${2:-}" = legacy ]; then t=$(ps -o lstart= -p "$1" 2>/dev/null)
  else t=$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null)
  fi
  t=$(printf '%s\n' "$t" | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')
  [ -n "$t" ] && printf '%s %s\n' "$1" "$t"
  return 0
}

# harness_recorded <sid>   the pid that session's harness-pid names, or nothing
harness_recorded() {
  local l
  l=$(head -n 1 "$(session_dir "$1")/harness-pid" 2>/dev/null)
  l=${l%% *}
  case $l in ''|*[!0-9]*) return 0 ;; esac
  printf '%s\n' "$l"
}

# harness_state <sid>   alive, gone or unknown: whether the harness that
# session recorded still runs. Unknown for a record without one (written
# before this existed, or by a process with no harness above it) and where ps
# cannot answer: never a proof either way. A stamp in the older form, the
# writer's own locale and zone, still matches when this reader's are the same.
harness_state() {
  local l pid
  l=$(head -n 1 "$(session_dir "$1")/harness-pid" 2>/dev/null | tr -s ' \t' ' ' | sed 's/ $//')
  pid=${l%% *}
  case $pid in ''|*[!0-9]*) printf 'unknown\n'; return 0 ;; esac
  command -v ps >/dev/null 2>&1 || { printf 'unknown\n'; return 0; }
  if [ "$(harness_stamp "$pid")" = "$l" ] || [ "$(harness_stamp "$pid" legacy)" = "$l" ]; then
    printf 'alive\n'
  else printf 'gone\n'
  fi
}

# harness_store <sid>   record the harness this process runs under, unless the
# one recorded still runs: a second process resuming the same session id
# elsewhere does not take its record. Nothing when no harness is found.
harness_store() {
  local d h st
  [ "$(harness_state "$1")" = alive ] && return 0
  h=$(harness_pid); [ -n "$h" ] || return 0
  st=$(harness_stamp "$h"); [ -n "$st" ] || return 0
  d=$(session_dir "$1"); mkdir -p "$d" 2>/dev/null || return 0
  printf '%s\n' "$st" > "$d/harness-pid.$$" 2>/dev/null && mv -f "$d/harness-pid.$$" "$d/harness-pid" \
    || rm -f "$d/harness-pid.$$"
  return 0
}

# harness_rival <sid> [<this harness pid>]   0 when that session's harness
# still runs and is not this process's own: a harness nested in its pane, never
# the /clear or the restart that carries it on. No record, a gone one, or this
# process's own harness unknown: no, which is what a pane alone always said.
# seat_rival alone fails closed on the unknown.
harness_rival() {
  local mine
  if [ $# -ge 2 ]; then mine=$2; else mine=$(harness_pid); fi
  [ -n "$mine" ] || return 1
  [ "$(harness_state "$1")" = alive ] || return 1
  [ "$(harness_recorded "$1")" != "$mine" ]
}

# holder_live <sid>   0 when that session still holds what it holds: its
# heartbeat is fresh, and its recorded pane, if it has one, still runs a
# harness. A heartbeat alone stays fresh for session-stale after a crash, which
# kept a reeve relaunched in another pane out of its own name that long. A pane
# on a server whose socket is gone runs nothing (pane_server_gone), and a
# recorded harness that is gone proves the same.
holder_live() {
  local p
  [ "$(session_state "$1")" = alive ] || return 1
  [ "$(harness_state "$1")" = gone ] && return 1
  p=$(session_pane "$1" | tr -d '[:space:]')
  [ -n "$p" ] || return 0
  pane_server_gone "$p" && return 1
  ! pane_vacant "$p" "$(session_backend "$1")"
}

# session_replaced <sid>   0 when that other session ran in this very pane: the
# one /clear replaced, whatever its heartbeat says. A pane runs one harness at a
# time, so it cannot still be there. The same rule names and groups use. Not
# when its harness still runs and this is another one (harness_rival): that is
# a harness nested inside it, which replaced nothing.
#
# Or when it ended and its successor record leads to this session: what
# bin/reeve-session-start writes once Claude Code itself said the old session
# ended (SessionEnd) and this one took over its trail. The proof a pane gives,
# for a reeve outside herdr, whose old heartbeat stays fresh for session-stale.
# Never once that session is seen again: successor_of's rule.
session_replaced() {
  local me
  me=$(reeve_session)
  [ -n "${1:-}" ] && [ -n "$me" ] && [ "$1" != "$me" ] || return 1
  pane_eq "$(session_pane "$1" | tr -d '[:space:]')" "$(reeve_pane)" && ! harness_rival "$1" && return 0
  [ "$(session_follow "$1")" = "$me" ]
}

# session_follow <sid>   the session that carries on for <sid>: its successor
# record, followed to the end, or <sid> itself. Bounded, so a loop in the
# records costs a wrong answer at worst, never a hang.
session_follow() {
  local s=$1 n i=0
  while [ "$i" -lt 16 ]; do
    n=$(successor_of "$s")
    [ -n "$n" ] && [ "$n" != "$1" ] && [ "$n" != "$s" ] || break
    s=$n; i=$((i + 1))
  done
  printf '%s\n' "$s"
}

# successor_of <sid>   the session its successor record names, or nothing. A
# record older than <sid>'s newest heartbeat, past config/resume-slack (default
# 60s), is void: <sid> was seen after it was replaced, so it came back, by a
# resume, and carries on as itself. A live reeve never loses its name, its
# errands or its watch to a record like that.
successor_of() {
  local d n m seen slack
  d=$(session_dir "$1")
  [ -f "$d/successor" ] || return 0
  n=$(head -n 1 "$d/successor" 2>/dev/null | tr -d '[:space:]')
  # Empty stays empty: reeve_session would read an empty override as unset.
  [ -n "$n" ] && n=$(REEVE_SESSION=$n reeve_session)
  [ -n "$n" ] || return 0
  m=$(file_mtime "$d/successor")
  seen=$(marker_read "$d/seen" | tr -dc '0-9')
  slack=$(config_get resume-slack 60)
  case $slack in ''|*[!0-9]*) slack=60 ;; esac
  case $m in *[!0-9]*) m='' ;; esac
  [ -n "$m" ] && [ -n "$seen" ] && [ "$seen" -gt $((m + slack)) ] && return 0
  printf '%s\n' "$n"
}

# --- session hooks ----------------------------------------------------------
# Claude Code hands every hook its input as JSON on stdin. These read just
# enough of it, by text alone, to tell a reeve from everyone else before
# anything costlier runs: every session on the machine runs a plugin's hooks.

# hook_field <hook input> <key>   a string field, by text alone, or nothing. A
# value holding a quote or a backslash reads as nothing: a caller that parses
# the input properly checks against that.
hook_field() {
  printf '%s' "$1" | tr '\n' ' ' \
    | sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"\\]*\)".*/\1/p'
}

# hook_session <hook input>   its session_id, under reeve_session's own rule
# for a usable id, or nothing. The last one, when a malformed input has two: a
# caller that parses the input properly checks it against that.
hook_session() {
  local s
  s=$(hook_field "$1" session_id)
  # Empty stays empty: reeve_session would read an empty override as unset.
  [ -n "$s" ] && REEVE_SESSION=$s reeve_session
  return 0
}

# A trail: what bin/reeve-session-end leaves when a reeve's session ends, for
# bin/reeve-session-start to take up in the session that follows it. One per
# pane, else one per working directory, under state/trails: a pane runs one
# harness at a time, and a directory is the next best guess at "the same place".
#
# trail_key [<cwd>]   `pane <key>` inside herdr, else `cwd <dir>`
trail_key() {
  local p; p=$(reeve_pane)
  if [ -n "$p" ]; then printf 'pane %s\n' "$p"; else printf 'cwd %s\n' "${1:-$PWD}"; fi
}

trail_file() { # trail_file <key>   the file that key's trail lives in
  printf '%s/state/trails/%s\n' "$REEVE_HOME_D" "$(printf '%s' "$1" | cksum | tr ' ' '-')"
}

# trail_here <cwd>   this pane's trail, else this directory's, or nothing. Found
# by file name and its key line alone.
trail_here() {
  local key k
  for key in "$(trail_key "$1")" "cwd $1"; do
    k=$(trail_file "$key")
    [ -f "$k" ] && [ "$(sed -n 's/^key=//p' "$k" 2>/dev/null | head -n 1)" = "$key" ] \
      && { printf '%s\n' "$k"; return 0; }
  done
  return 0
}

# pane_predecessor [<except sid>]   "<sid> <name>" of the last reeve in this
# pane: the most recently seen named record on it, other than <except sid>, or
# nothing. Nothing outside herdr or hall, where there is no pane to key on. Read
# by text, a grep over the pane records first, so a session on a pane no reeve
# ever used pays for one grep.
pane_predecessor() {
  local pane d k n f
  pane=$(reeve_pane); [ -n "$pane" ] || return 0
  [ -d "$REEVE_HOME_D/state/sessions" ] || return 0
  grep -lF -- "${pane%%@*}" "$REEVE_HOME_D"/state/sessions/*/pane 2>/dev/null | while IFS= read -r f; do
    d=$(dirname "$f"); k=$(basename "$d")
    [ "$k" = "${1:-}" ] && continue
    pane_eq "$(head -n 1 "$f" 2>/dev/null | tr -d '[:space:]')" "$pane" || continue
    n=$(session_name "$k"); [ -n "$n" ] || continue
    printf '%s %s %s\n' "$(tr -dc '0-9' 2>/dev/null < "$d/seen")" "$k" "$n"
  done | sort -n | tail -n 1 | sed 's/^[0-9]* *//'
}

# hook_log <hook> <sid> <note>   one line in state/session-hooks.log. A session
# hook says nothing to the liege, so this is where its failures go. Kept to its
# last 200 lines once past 64k, so it never grows without bound.
hook_log() {
  local f="$REEVE_HOME_D/state/session-hooks.log" sz
  [ -d "$REEVE_HOME_D/state" ] || return 0
  printf '%s %s %s %s\n' "$(status_stamp)" "$1" "${2:--}" "$3" >> "$f" 2>/dev/null || return 0
  sz=$(wc -c < "$f" 2>/dev/null | tr -d ' ')
  case $sz in ''|*[!0-9]*) return 0 ;; esac
  [ "$sz" -le 65536 ] && return 0
  tail -n 200 "$f" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" || rm -f "$f.$$"
  return 0
}

session_name() { # session_name <sid>   the stored name, or nothing
  local n=''
  [ -n "${1:-}" ] && [ -f "$(session_dir "$1")/name" ] \
    && n=$(head -n 1 "$(session_dir "$1")/name" 2>/dev/null | tr -d '[:space:]')
  valid_reeve_name "$n" && printf '%s\n' "$n"
  return 0
}

session_pane() { # session_pane <sid>
  [ -f "$(session_dir "$1")/pane" ] && head -n 1 "$(session_dir "$1")/pane" 2>/dev/null
  return 0
}

# name_granted <sid>   when the record's current name was granted, in epoch
# seconds, from the `named` stamp name_store writes under the names lock.
# Nothing for a record with no stamp, or a stamp for a name it no longer holds.
name_granted() {
  local f t n rest
  f="$(session_dir "$1")/named"
  [ -f "$f" ] || return 0
  { read -r t n rest || [ -n "$t" ]; } < "$f" 2>/dev/null || return 0
  case $t in ''|*[!0-9]*) return 0 ;; esac
  [ -n "$n" ] && [ "$n" = "$(session_name "$1")" ] && printf '%s\n' "$t"
  return 0
}

reeve_name_pool() {
  # config/reeve-names, one per line, bad lines skipped. Read whole rather than
  # through config_get, which squeezes a file into a single token.
  local f n out=''
  f=$(config_file reeve-names)
  if [ -f "$f" ]; then
    while IFS= read -r n || [ -n "$n" ]; do
      n=$(printf '%s' "$n" | tr -d '[:space:]')
      valid_reeve_name "$n" && out="$out$n
"
    done < "$f"
  fi
  # A file with no usable line is a mistake, not a request for no names at all.
  [ -n "$out" ] || out=$(printf '%s\n' $REEVE_NAME_POOL)
  printf '%s' "$out" | grep .
}

# name_holders [<except sid>]   "<name> <state> <pane> <sid>" per named record
name_holders() {
  local d sid n p
  for d in "$REEVE_HOME_D"/state/sessions/*; do
    [ -d "$d" ] || continue
    sid=$(basename "$d")
    [ "$sid" = "${1:-}" ] && continue
    n=$(session_name "$sid"); [ -n "$n" ] || continue
    # `-` for no pane, so the four fields always read back as four
    p=$(session_pane "$sid" | tr -d '[:space:]')
    printf '%s %s %s %s\n' "$n" "$(session_state "$sid")" "${p:--}" "$sid"
  done
}

# session_ended <sid>   0 when that session provably ended: a successor record
# names the session that took over from it (successor_of's rule), or a trail
# bin/reeve-session-end left names it and it was not seen after that trail,
# past config/resume-slack (default 60s). Seen later, it came back, by a
# resume, and carries on as itself. What SessionEnd leaves is the one proof of
# an end a pane cannot give: /clear keeps the pane running a harness.
session_ended() {
  local sid=$1 f e seen slack
  [ -n "$sid" ] || return 1
  [ -n "$(successor_of "$sid")" ] && return 0
  [ -d "$REEVE_HOME_D/state/trails" ] || return 1
  seen=$(marker_read "$(session_dir "$sid")/seen" | tr -dc '0-9')
  slack=$(config_get resume-slack 60)
  case $slack in ''|*[!0-9]*) slack=60 ;; esac
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    e=$(sed -n 's/^ended=//p' "$f" 2>/dev/null | head -n 1 | tr -dc '0-9')
    [ -n "$e" ] || continue
    [ -n "$seen" ] && [ "$seen" -gt $((e + slack)) ] && continue
    return 0
  done <<SESSION_ENDED_EOF
$(grep -lxF -- "session=$sid" "$REEVE_HOME_D"/state/trails/* 2>/dev/null)
SESSION_ENDED_EOF
  return 1
}

# pane_superseded <sid> <pane>   0 when that session's heartbeat is stale and
# another session's record, seen after it, names the same pane. A pane runs one
# harness at a time, so the later one is what runs there now: the reeve that
# was there exited with no hook to say so, and its pane went on to something
# else. Also how the liege clears a name a reused pane still holds: any reeve
# command run in that pane (`reeve-name set`, say) records the newer session.
# Never while the holder's own heartbeat is fresh: a claude nested inside a
# live reeve's pane records the same pane, and must not take its name away.
# Nor, heartbeat stale, while the holder's recorded harness still runs, by a
# later record whose own harness is another: that one is nested, and only a
# later record under that same harness (its /clear), or one with none
# recorded, is what runs there now.
pane_superseded() {
  local sid=$1 pane=$2 seen f d k s hp=''
  [ "$(session_state "$sid")" = alive ] && return 1
  [ "$(harness_state "$sid")" = alive ] && hp=$(harness_recorded "$sid")
  seen=$(marker_read "$(session_dir "$sid")/seen" | tr -dc '0-9')
  [ -n "$seen" ] || seen=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    d=$(dirname "$f"); k=$(basename "$d")
    [ "$k" = "$sid" ] && continue
    pane_eq "$(head -n 1 "$f" 2>/dev/null | tr -d '[:space:]')" "$pane" || continue
    if [ -n "$hp" ]; then
      s=$(harness_recorded "$k")
      [ -z "$s" ] || [ "$s" = "$hp" ] || continue
    fi
    s=$(marker_read "$d/seen" | tr -dc '0-9')
    [ -n "$s" ] && [ "$s" -gt "$seen" ] && return 0
  done <<PANE_SUPERSEDED_EOF
$(grep -lF -- "${pane%%@*}" "$REEVE_HOME_D"/state/sessions/*/pane 2>/dev/null)
PANE_SUPERSEDED_EOF
  return 1
}

# holder_holds <sid> <its pane, or -> <pane asking>   0 when that named record
# still holds its name against a session in <pane asking>.
#
# A holder that ended lets go at once: session_ended. Otherwise a holder with a
# recorded pane holds for as long as that pane is not provably vacant, whatever
# its heartbeat says: a reeve idle for an hour, its gauge not refreshing, is
# still sitting there. Only its server answering that the pane is gone or back
# at a shell frees it, or a later session recorded on it (pane_superseded), and
# a pane that cannot be asked holds it. The group rule, group_held_elsewhere.
# A holder with no pane, a reeve in a plain terminal, holds while its heartbeat
# is fresh: there is nothing else to ask.
#
# A holder that passed its name on lets go too: name_passed_on, a record of that
# same name on another pane was granted it later, under the names lock, which
# it could only be once this one had let go. So an old record that never ended
# (a crash, no trail, no successor) never outranks the reeve now carrying its
# name. And a holder whose pane's server socket is gone holds nothing
# (pane_server_gone): a dead server must never keep a name from the reeve that
# carries it on. A socket file that is there but does not answer still holds.
#
# A holder on the asking pane is the session /clear replaced, or the one a
# restart after its harness exited or crashed carries on, never a rival: that
# is how a name survives /clear with no hook. A claude nested inside a live
# reeve's pane is a rival now: the holder's recorded harness still runs, and
# the asker runs under another (harness_rival). It holds its name against that
# nested session, which strict seating (seat_rival) refuses outright anyway. A
# holder with no harness recorded, from before the record existed, is the
# /clear as it always was, so an upgrade never takes a live reeve's name.
holder_holds() {
  local sid=$1 p=$2 pane=$3
  [ "$p" != - ] && pane_eq "$p" "$pane" && ! harness_rival "$sid" && return 1
  # Nor the session this one took over from: session_replaced's rule.
  session_replaced "$sid" && return 1
  session_ended "$sid" && return 1
  name_passed_on "$sid" && return 1
  if [ "$p" = - ]; then
    [ "$(session_state "$sid")" = alive ]
    return
  fi
  pane_superseded "$sid" "$p" && return 1
  pane_server_gone "$p" && return 1
  ! pane_vacant "$p" "$(session_backend "$sid")"
}

# name_passed_on <sid>   0 when another record holding that session's name, on
# a pane other than its own, was granted it after this one was. A name is
# granted only under the names lock, and only from a holder that has let go, so
# the later grant is proof this one let go first. Granted, never seen: a
# heartbeat (a resume, any session_touch) refreshes an old record's `seen` with
# no grant, and must never order the reeve carrying the name behind it. A later
# one on its own pane is no proof: that is a claude nested inside it, or the
# /clear pane_superseded and session_replaced already judge. A record with no
# grant stamp (name_granted), one from a home older than the stamp, proves
# nothing either way: its holder holds, and as the later one it frees nobody.
name_passed_on() {
  local sid=$1 n g pane f d k p s
  n=$(session_name "$sid"); [ -n "$n" ] || return 1
  g=$(name_granted "$sid"); [ -n "$g" ] || return 1
  pane=$(session_pane "$sid" | tr -d '[:space:]')
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    d=$(dirname "$f"); k=$(basename "$d")
    [ "$k" = "$sid" ] && continue
    [ "$(session_name "$k")" = "$n" ] || continue
    p=$(session_pane "$k" | tr -d '[:space:]')
    [ -n "$pane" ] && [ -n "$p" ] && pane_eq "$p" "$pane" && continue
    s=$(name_granted "$k")
    [ -n "$s" ] && [ "$s" -gt "$g" ] && return 0
  done <<NAME_PASSED_EOF
$(grep -lxF -- "$n" "$REEVE_HOME_D"/state/sessions/*/name 2>/dev/null)
NAME_PASSED_EOF
  return 1
}

# name_live_elsewhere <name> <pane> [<except sid>]
#   prints the session holding <name> against a session on <pane>, by
#   holder_holds, rc 0 if there is one.
name_live_elsewhere() {
  local want=$1 pane=$2 n st p sid
  while read -r n st p sid; do
    [ "$n" = "$want" ] || continue
    holder_holds "$sid" "$p" "$pane" || continue
    printf '%s\n' "$sid"; return 0
  done <<NAME_HOLDERS_EOF
$(name_holders "${3:-}")
NAME_HOLDERS_EOF
  return 1
}

# names_held <name_holders lines> <pane>   each name one of those records
# holds against a session on <pane>, once. The pool's second pass.
names_held() {
  local out='' n st p sid
  while read -r n st p sid; do
    [ -n "$n" ] && [ -n "$sid" ] || continue
    lines_has "$n" "$out" && continue
    holder_holds "$sid" "$p" "$2" && out="$out$n
"
  done <<NAMES_HELD_EOF
$1
NAMES_HELD_EOF
  printf '%s' "$out"
}

# names_owning   every name that still owns something, once each. The pool
# never hands one of these to a new reeve, which would otherwise take up what
# that reeve left: an errand in flight under it (its record's `reeve=`, else
# its owning session's name; in flight by the sentry's rule, a target or a
# dispatch stamp and no tornDown), a wake not yet delivered in the spool of a
# session that held it, or a trail naming it inside config/resume-window.
#
# One awk over every record, a thousand at a time, as bin/reeve-listing reads
# them: most are torn down.
names_owning() {
  local st="$REEVE_HOME_D/state" metas i d f sid n e now win reeve own
  now=${REEVE_NOW:-$(date +%s)}
  win=$(config_get resume-window 259200)
  case $win in ''|*[!0-9]*) win=259200 ;; esac
  {
    metas=( "$st"/*.meta )
    if [ -f "${metas[0]}" ]; then
      i=0
      while [ "$i" -lt ${#metas[@]} ]; do
        awk '
          BEGIN {
            for (a = 1; a < ARGC; a++) {
              f = ARGV[a]; torn = 0; split("", v); split("", got)
              while ((getline line < f) > 0) {
                j = index(line, "="); if (j < 2) continue
                k = substr(line, 1, j - 1); if (k in got) continue
                got[k] = 1; v[k] = substr(line, j + 1)
                if (k == "tornDown" && v[k] != "") torn = 1
              }
              close(f)
              if (!torn && (v["target"] != "" || v["dispatched"] != ""))
                printf "%s\037%s\n", v["reeve"], v["session"]
            }
            exit
          }' "${metas[@]:$i:1000}"
        i=$((i + 1000))
      done
    fi | while IFS=$'\037' read -r reeve own; do
      if valid_reeve_name "$reeve"; then printf '%s\n' "$reeve"
      elif [ -n "$own" ]; then session_name "$own"
      fi
    done
    for d in "$st"/sessions/*/wake; do
      [ -d "$d" ] || continue
      for f in "$d"/*; do
        [ -f "$f" ] || continue
        sid=$(basename "$(dirname "$d")")
        session_name "$sid"
        break
      done
    done
    for f in "$st"/trails/*; do
      [ -f "$f" ] || continue
      n=$(sed -n 's/^name=//p' "$f" 2>/dev/null | head -n 1 | tr -d '[:space:]')
      valid_reeve_name "$n" || continue
      e=$(sed -n 's/^ended=//p' "$f" 2>/dev/null | head -n 1 | tr -dc '0-9')
      [ -n "$e" ] && [ $((now - e)) -le "$win" ] && printf '%s\n' "$n"
    done
  } | grep . | sort -u
  return 0
}

# name_store <sid> <name>   grant the name. Only ever under the names lock,
# and with it the grant stamp, `named`: `<epoch> <name>`, which name_passed_on
# orders same-name records by. Written first, so a name never stands with a
# stamp from an earlier grant; a stamp naming another name is no stamp. Nothing
# else writes either file: a resume or a heartbeat grants nothing.
name_store() {
  local d; d=$(session_dir "$1")
  mkdir -p "$d" 2>/dev/null || return 1
  printf '%s %s\n' "$(date +%s)" "$2" > "$d/named.$$" 2>/dev/null && mv -f "$d/named.$$" "$d/named" \
    || { rm -f "$d/named.$$"; return 1; }
  printf '%s\n' "$2" > "$d/name.$$" 2>/dev/null && mv -f "$d/name.$$" "$d/name" \
    || { rm -f "$d/name.$$"; return 1; }
  # Every name this session has held, so a group it labelled under an older one
  # is still recognised as its own after a rename. Presentation only.
  grep -qxF -- "$2" "$d/names" 2>/dev/null || printf '%s\n' "$2" >> "$d/names" 2>/dev/null
  return 0
}

session_names() { # session_names <sid>   every name the record held, current last
  local d; d=$(session_dir "$1")
  { [ -f "$d/names" ] && cat "$d/names" 2>/dev/null; session_name "$1"; } \
    | tr -d ' \t' | grep . | awk '!seen[$0]++'
}

# pane_store <sid>   record the pane, when there is one and it moved. With it,
# what strict seating reads (seat_rival): the workspace the pane sits in,
# `workspace`, and the harness this process runs under, `harness-pid`
# (harness_store). A hall pane whose live read went unanswered is in one of
# two workspaces, neither known good: the one recorded for this same pane
# (hall_workspace_of), which a move since leaves stale, and the variable's,
# the one it started in, which it may have left or come back to. Both are held,
# fail closed: `workspace` keeps the recorded one, and `workspace.unread` holds
# the variable's when it differs, read as a second seat (seat_rival,
# group_seats) while its harness runs (workspace_unread), and only against a
# session that would take a new seat (seat_rival), until the next good read of
# status, brief, adopt, doctor, name, the sentry's poll or a resume takes it
# away, or bin/reeve-session-end does. With none recorded for the pane, the variable, as
# before.
pane_store() {
  local d p w v='' b='' n='' rest; p=$(reeve_pane); [ -n "$p" ] || return 0
  d=$(session_dir "$1")
  mkdir -p "$d" 2>/dev/null || return 0
  if [ "${HALL_ENV:-}" = 1 ]; then
    reeve_workspace_load; w=$(hall_workspace_of "$1")
    [ -n "${_REEVE_WS_UNREAD:-}" ] && [ "${_REEVE_WS:-}" != "$w" ] && v=${_REEVE_WS:-}
  else
    w=$(reeve_workspace)
  fi
  if [ -z "$w" ]; then
    rm -f "$d/workspace" "$d/workspace.unread" 2>/dev/null
  else
    if [ "$(head -n 1 "$d/workspace" 2>/dev/null)" != "$w" ]; then
      printf '%s\n' "$w" > "$d/workspace.$$" 2>/dev/null && mv -f "$d/workspace.$$" "$d/workspace" \
        || rm -f "$d/workspace.$$"
    fi
    if [ -z "$v" ]; then
      rm -f "$d/workspace.unread" 2>/dev/null
    elif [ "$(head -n 1 "$d/workspace.unread" 2>/dev/null)" != "$v" ]; then
      printf '%s\n' "$v" > "$d/workspace.unread.$$" 2>/dev/null \
        && mv -f "$d/workspace.unread.$$" "$d/workspace.unread" || rm -f "$d/workspace.unread.$$"
    fi
  fi
  harness_store "$1"
  if [ "$(session_pane "$1")" = "$p" ]; then
    # Inside hall, a place missing or holding no session name, which a hall
    # that could not say leaves, is asked again rather than kept for life.
    if [ "${HALL_ENV:-}" = 1 ]; then
      [ -f "$d/place" ] && { read -r b n rest < "$d/place"; } 2>/dev/null
      [ -n "$n" ] || place_store "$d"
    fi
    return 0
  fi
  printf '%s\n' "$p" > "$d/pane.$$" 2>/dev/null && mv -f "$d/pane.$$" "$d/pane" || rm -f "$d/pane.$$"
  place_store "$d"
}

# place_store <session dir>   beside the pane, `place`: `<backend> <session
# name>`, which server the pane key is on, for pane_gone and pane_vacant and
# for the listing. Written for a hall pane only, the one reeve_pane keys by
# hall's pair. A herdr pane has none, so its record reads exactly as before and
# session_backend reads herdr; one left from a hall pane is taken away when the
# session moves to a herdr pane. A new file, so a reader of `pane` alone is
# unchanged.
place_store() {
  local d=$1 n
  if [ "${HALL_ENV:-}" != 1 ]; then
    [ -f "$d/place" ] && rm -f "$d/place"
    return 0
  fi
  n=$("$REEVE_ROOT_D/bin/reeve-backend" call place --backend hall 2>/dev/null | head -n 1)
  printf 'hall %s\n' "$n" > "$d/place.$$" 2>/dev/null && mv -f "$d/place.$$" "$d/place" || rm -f "$d/place.$$"
}

# workspace_unread <sid>   the second seat pane_store held for that record
# while a read of its pane went unanswered (`workspace.unread`), only while the
# harness it recorded still runs. A reeve that crashed or ended never makes the
# good read that takes the file away, so a harness gone, or none recorded to go
# by, holds nothing by it. Nothing when there is none.
workspace_unread() {
  local f; f="$(session_dir "$1")/workspace.unread"
  [ -f "$f" ] || return 0
  [ "$(harness_state "$1")" = alive ] || return 0
  head -n 1 "$f" 2>/dev/null | tr -d '[:space:]'
}

# --- strict seating -----------------------------------------------------------
# One live reeve per pane, and one per workspace (a herdr or hall group). A
# session that would become a reeve where another live reeve sits does not: no
# name is granted, no errand adopted, briefed or dispatched, no workspace
# labelled, no resume offered, and it is told which reeve holds the seat, so the
# liege starts the new reeve in another workspace. The gates: reeve_name's
# grant, bin/reeve-name (bare, claim, set), bin/reeve-adopt, bin/reeve-brief,
# bin/reeve-dispatch, bin/reeve-session-start.
#
# A seat is a live harness. A reeve holds its pane and its workspace while the
# harness it recorded (`harness-pid`) still runs, and of two that would sit
# together, the harness that started first holds it (seat_rank_of). So a
# /clear, the same harness process under a new session, keeps the seat, and so
# does a rename. A restart after an exit or a crash, or a `claude --resume`, is
# a new harness, started now: the reeve carried on, name and all, where no
# other live reeve sits, and the rival, refused, where one does. A claude
# nested in a live reeve's pane started after it, so it is the rival.
#
# The order is among named reeves only. A session with no name never outranks
# a live holder, however early its harness started: a plain claude open in a
# workspace before a reeve sat down there is no reeve, and becoming one later
# never puts it ahead of the reeve already sitting. Unless a named record shares
# its very harness, still running (the session its /clear replaced): it ranks
# by that harness, the reeve carried on.
#
# Its workspace is the one its pane sits in (`workspace`, and `workspace.unread`
# too while the last read of that pane went unanswered and its harness runs,
# against a session taking a new seat only, pane_store), or the
# group its hands open in (`group.<backend>`) while that is still its seat
# (group_seats): a workspace its pane left stays its own only while its hand
# tabs are open there. A holder lets go at once when it is provably gone whatever its
# harness: ended (session_ended), carried on by this very session, its name
# passed on, or its pane's server socket gone. Only named records hold
# anything.
#
# A record with no harness recorded, from before the record existed, never
# holds a pane, as before. It holds a workspace while its pane is not provably
# superseded or vacant (with no pane, while its heartbeat is fresh), ranked by
# when its pane was recorded, so two reeves an older version seated together
# never shut each other out. This session's own harness unknown: a live
# harness in its pane holds it (fail closed), and a named one is ranked by its
# own pane record, else after every seat already taken; one with no name ranks
# after every seat already taken.
#
# Never for a hand (REEVE_HAND), which is no reeve, and never in a plain
# terminal: no pane, no workspace, nothing to seat.

# seat_rank_of <epoch> <pid>   a place in the seat order, as text that compares
# in that order: earlier first, then the lower pid, so no two harnesses tie.
seat_rank_of() { printf '%012d%010d\n' "$1" "$2"; }

# harness_started <pid>   when that running process started, in epoch
# seconds, read from its C-locale UTC stamp (harness_stamp). Nothing when it
# does not run.
harness_started() {
  local st; st=$(harness_stamp "$1"); [ -n "$st" ] || return 0
  printf '%s\n' "${st#* }" | awk '
    function days(y, m, d) {
      if (m <= 2) { y--; m += 12 }
      return 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d - 719469
    }
    NF >= 5 {
      m = index("JanFebMarAprMayJunJulAugSepOctNovDec", $2); n = split($4, t, ":")
      if (m && n == 3) printf "%d\n", days($5 + 0, (m + 2) / 3, $3 + 0) * 86400 + t[1] * 3600 + t[2] * 60 + t[3]
    }'
}

# harness_rank <pid>   that running harness's place in the seat order, or
# nothing when it does not run.
harness_rank() {
  local t; t=$(harness_started "$1")
  case $t in ''|*[!0-9]*) return 0 ;; esac
  seat_rank_of "$t" "$1"
}

# pane_rank <sid>   a record's place in the seat order by when its pane was
# recorded: for one with no harness to go by. Nothing with no pane record.
pane_rank() {
  local t; t=$(file_mtime "$(session_dir "$1")/pane")
  case $t in ''|*[!0-9]*) return 0 ;; esac
  seat_rank_of "$t" 0
}

# harness_sharers <pid> <except sid>   "<granted> <seen> <sid>" of every
# named record but <except sid> whose recorded harness is that very process,
# still running: the sessions one harness ran, a /clear apart. Newest named
# first, then newest seen: a `claude --resume` of a session the /clear replaced
# is seen afresh but was named before it. Nothing for no pid.
harness_sharers() {
  local pid=$1 me=$2 f d k sn g
  case $pid in ''|*[!0-9]*) return 0 ;; esac
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    d=$(dirname "$f"); k=$(basename "$d")
    [ "$k" = "$me" ] && continue
    [ "$(harness_recorded "$k")" = "$pid" ] || continue
    [ "$(harness_state "$k")" = alive ] || continue
    sn=$(marker_read "$d/seen" | tr -dc '0-9'); g=$(name_granted "$k")
    printf '%012d %012d %s\n' "${g:-0}" "${sn:-0}" "$k"
  done <<HARNESS_SHARERS_EOF | sort -r
$(grep -l . "$REEVE_HOME_D"/state/sessions/*/name 2>/dev/null)
HARNESS_SHARERS_EOF
}

# seat_rival   "<sid> <name> pane|workspace" of the live reeve holding this
# session's seat, rc 0, else nothing and rc 1. A named session ranks by its
# harness; one with no name after every holder, unless a named record shares
# its live harness (the one its /clear replaced) (seat_rank). The session
# reported is the newest of those its holder's harness ran, so a /clear's
# predecessor is never named in its place, and one holding the seat only by an
# unanswered read (`workspace.unread`) is named only when no other holds it.
seat_rival() {
  local me pane ws b mine rank fresh='' f d k n kp kw ku kg how weak held='' kh top
  me=$(reeve_session); [ -n "$me" ] || return 1
  [ -z "${REEVE_HAND:-}" ] || return 1
  # No record to sit beside, no seat to read: hall is not asked.
  [ -d "$REEVE_HOME_D/state/sessions" ] || return 1
  reeve_workspace_load; pane=$(reeve_pane); ws=$(reeve_workspace)
  [ -n "$pane$ws" ] || return 1
  b=herdr; [ "${HALL_ENV:-}" = 1 ] && b=hall
  mine=$(harness_pid)
  rank=$(seat_rank "$me" "$mine")
  [ "$rank" = "$(seat_rank_of 999999999999 9999999999)" ] && fresh=yes
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    d=$(dirname "$f"); k=$(basename "$d")
    [ "$k" = "$me" ] && continue
    n=$(session_name "$k"); [ -n "$n" ] || continue
    kp=$(session_pane "$k" | tr -d '[:space:]')
    how=''; weak=''
    if [ -n "$pane" ] && pane_eq "$kp" "$pane"; then
      how=pane
    elif [ -n "$ws" ]; then
      kw=$(head -n 1 "$d/workspace" 2>/dev/null | tr -d '[:space:]')
      # The second seat an unanswered read held (workspace_unread) refuses only
      # a session that would take a new seat here. A reeve already seated, by
      # name or by the harness its /clear replaced, is never refused by it: its
      # own good reads put it here, and the rival's file may name the workspace
      # it left long since. It is the weaker match, so a reeve whose recorded
      # seat or group is here is the one named, whatever the glob order.
      ku=''; [ -n "$fresh" ] && ku=$(workspace_unread "$k")
      if pane_eq "$kw" "$ws"; then
        how=workspace
      else
        kg=$(head -n 1 "$d/group.$b" 2>/dev/null | tr -d '[:space:]')
        if pane_eq "$kg" "$ws" && group_seats "$k" "$b" seated; then
          how=workspace
        elif pane_eq "$ku" "$ws"; then
          how=workspace; weak=yes
        fi
      fi
    fi
    [ -n "$how" ] || continue
    seat_holds "$k" "$how" "$mine" "$rank" || continue
    if [ "$(harness_state "$k")" = alive ]; then
      kh=$(harness_recorded "$k")
      top=$(harness_sharers "$kh" "$me" | head -n 1 | cut -d' ' -f3)
      if [ -n "$top" ] && [ "$top" != "$k" ] && [ -n "$(session_name "$top")" ]; then
        k=$top; n=$(session_name "$top")
      fi
    fi
    if [ -n "$weak" ]; then
      [ -n "$held" ] || held="$k $n $how"
      continue
    fi
    printf '%s %s %s\n' "$k" "$n" "$how"
    return 0
  done <<SEAT_RIVAL_EOF
$(grep -l . "$REEVE_HOME_D"/state/sessions/*/name 2>/dev/null)
SEAT_RIVAL_EOF
  [ -n "$held" ] || return 1
  printf '%s\n' "$held"
}

# seat_rank <sid> <this harness pid>   that session's place in the seat order,
# as seat_rival ranks it: one with no name after every holder (fresh), unless
# a named record shares its live harness (the one its /clear replaced); else
# by its harness, else by its own pane record, else after every seat already
# taken.
seat_rank() {
  local me=$1 mine=$2 r=''
  if [ -z "$(session_name "$me")" ] && [ -z "$(harness_sharers "$mine" "$me")" ]; then
    seat_rank_of 999999999999 9999999999; return 0
  fi
  [ -n "$mine" ] && r=$(harness_rank "$mine")
  [ -n "$r" ] || r=$(pane_rank "$me")
  [ -n "$r" ] || r=$(seat_rank_of "$(date +%s)" 9999999999)
  printf '%s\n' "$r"
}

# seat_holds <sid> pane|workspace <this harness pid> <this rank>   0 when that
# reeve still sits in the seat seat_rival found it in, ahead of this session.
# A harness of its own still running holds it when it started first, never
# when it is this one (the session this one's /clear replaced). A harness gone
# holds nothing. None recorded: never a pane, a workspace while its pane is
# not provably superseded or vacant, by when that pane was recorded.
seat_holds() {
  local k=$1 how=$2 mine=$3 rank=$4 p kh
  session_ended "$k" && return 1
  [ "$(session_follow "$k")" = "$(reeve_session)" ] && return 1
  name_passed_on "$k" && return 1
  p=$(session_pane "$k" | tr -d '[:space:]')
  [ -n "$p" ] && pane_server_gone "$p" && return 1
  case $(harness_state "$k") in
    gone) return 1 ;;
    alive)
      kh=$(harness_recorded "$k")
      [ -n "$mine" ] && [ "$kh" = "$mine" ] && return 1
      [ -z "$mine" ] && [ "$how" = pane ] && return 0 ;;
    *)
      [ "$how" = pane ] && return 1
      if [ -z "$p" ]; then
        [ "$(session_state "$k")" = alive ] || return 1
      else
        pane_superseded "$k" "$p" && return 1
        pane_vacant "$p" "$(session_backend "$k")" && return 1
      fi ;;
  esac
  seat_ahead "$k" "$mine" "$rank"
}

# seat_ahead <sid> <this harness pid> <this rank>   0 when that record comes
# before this session in the seat order: by its harness while that runs, else
# by when its pane was recorded. Held unless this session is strictly first.
# Nothing to rank it by, or a tie (two panes recorded in one second, no pid to
# part them): it comes first, fail closed. Never when it runs on this very
# harness (the session this one's /clear replaced). The order only: whether
# the record still sits at all is its caller's rule (seat_holds,
# group_held_elsewhere).
seat_ahead() {
  local k=$1 mine=$2 rank=$3 kh kr
  if [ "$(harness_state "$k")" = alive ]; then
    kh=$(harness_recorded "$k")
    [ -n "$mine" ] && [ "$kh" = "$mine" ] && return 1
    kr=$(harness_rank "$kh")
  else
    kr=$(pane_rank "$k")
  fi
  [ -z "$kr" ] || ! [ "$rank" \< "$kr" ]
}

# seat_is_own <seat_rival line> <sid>   0 when the reeve holding the seat is
# that very session's reeve: it bears the same name, or, named itself, runs on
# the harness that session recorded, still running (a `claude --resume` of the
# session a /clear replaced, the /clear renamed since). An earlier session of
# the holder, then, never a rival reeve. A session with no name was never a
# reeve, so it is never an earlier session of one.
seat_is_own() {
  local k=${1%% *} rest=${1#* } n own r
  n=${rest%% *}
  [ -n "$2" ] || return 1
  own=$(session_name "$2")
  [ -n "$own" ] || return 1
  [ "$own" = "$n" ] && return 0
  r=$(harness_recorded "$2")
  [ -n "$r" ] && [ "$(harness_state "$2")" = alive ] && [ "$(harness_recorded "$k")" = "$r" ]
}

# seat_refusal <seat_rival line> [<sid>]   what a refused session (this one,
# else <sid>) is told, for the liege: who holds the seat and what to do
# instead. An earlier session of the holder (seat_is_own) is told to close,
# since its reeve already carries on as the holder.
seat_refusal() {
  local k=${1%% *} rest=${1#* } n how asker
  n=${rest%% *}; how=${rest#* }
  if [ $# -ge 2 ]; then asker=$2; else asker=$(reeve_session); fi
  if seat_is_own "$1" "$asker"; then
    printf 'not a reeve here: this is an earlier session of reeve %s, which runs as session %s, so this session takes no name and no errands. close this session\n' "$n" "$k"
  elif [ "$how" = pane ]; then
    printf 'not a reeve here: reeve %s (session %s) already sits in this pane and its harness still runs, so this session takes no name and no errands. one reeve per pane and per workspace: start the new reeve in another workspace\n' "$n" "$k"
  else
    printf 'not a reeve here: reeve %s (session %s) already holds this workspace, so this session takes no name and no errands. one reeve per pane and per workspace: start the new reeve in another workspace\n' "$n" "$k"
  fi
}

# reeve_name_peek   this session's stored name, writing nothing. For a caller
# that promised to change nothing, a dispatch --dry-run.
reeve_name_peek() {
  local s; s=$(reeve_session); [ -n "$s" ] || return 0
  session_name "$s"
}

# reeve_name   this session's name, assigned on first ask. Nothing when the
# session has no id: there is no record to hold a name, and a caller degrades.
#
# No name at all, said once, for a session strict seating refuses (seat_rival):
# another live reeve already sits in its pane or workspace. A stored name is
# never taken back here.
#
# Order: the stored name; $REEVE_NAME; the name of the session this pane ran
# before; the first pool name no reeve holds (name_live_elsewhere's rule),
# preferring one no record holds at all, and never one that still owns
# something (names_owning); then <Name>-II and on, so the pool running out
# never fails.
# Under a lock, so two reeves starting together never take the same name.
reeve_name() {
  local s n lk pane holders cand k d
  s=$(reeve_session); [ -n "$s" ] || return 0
  n=$(session_name "$s")
  if [ -n "$n" ]; then pane_store "$s"; printf '%s\n' "$n"; return 0; fi

  # A caller degrades on an empty name, so the reason is said here, once.
  lk=$(lock_acquire names 15 "$(config_get lock-stale 10)") \
    || { warn "no name: the names lock in $REEVE_HOME_D/state is held, hands go out unlabelled"; return 0; }
  # Strict seating, under the lock, so two sessions starting together in one
  # workspace never both pass: the second finds the first's grant.
  if cand=$(seat_rival); then
    warn "$(seat_refusal "$cand")"
    lock_release "$lk"
    return 0
  fi
  pane=$(reeve_pane)
  n=$(session_name "$s")
  if [ -z "$n" ] && [ -n "${REEVE_NAME:-}" ]; then
    if ! valid_reeve_name "$REEVE_NAME"; then
      warn "REEVE_NAME '$REEVE_NAME' is not a name: letters and hyphens, a letter first, at most 12. ignored"
    elif cand=$(name_live_elsewhere "$REEVE_NAME" "$pane" "$s"); then
      # The same refusal claim and set give: two live reeves under one name
      # would label their hands alike.
      warn "REEVE_NAME '$REEVE_NAME' is held by reeve $cand on another pane. ignored, taking one from the pool"
    else n=$REEVE_NAME
    fi
  fi
  holders=$(name_holders "$s")
  if [ -z "$n" ] && [ -n "$pane" ]; then
    # The most recently seen record on this pane, which is the one /clear replaced.
    n=$(pane_predecessor "$s" | cut -d' ' -f2)
    # Never inherit a name a live reeve on another pane has since claimed.
    [ -n "$n" ] && name_live_elsewhere "$n" "$pane" "$s" >/dev/null && n=''
  fi
  if [ -z "$n" ]; then
    local pool k2 suffix='' named held='' asked='' owned
    pool=$(reeve_name_pool)
    named=$(printf '%s\n' "$holders" | cut -d' ' -f1)
    # Never a name that still owns something: a stranger under it would take up
    # what the reeve of that name left. names_owning's rule.
    owned=$(names_owning)
    # A spent pool runs on in numerals, <Name>-II and on: a name is letters and
    # hyphens, so a digit would not pass, and the numeral suits the household.
    for k2 in '' II III IV V VI VII VIII IX X; do
      suffix=${k2:+-$k2}
      # held by no record at all, then held by none by name_live_elsewhere's
      # rule, asked once and only when the first pass finds nothing
      for cand in $pool; do
        valid_reeve_name "$cand$suffix" || continue
        lines_has "$cand$suffix" "$owned" && continue
        lines_has "$cand$suffix" "$named" || { n=$cand$suffix; break; }
      done
      [ -n "$n" ] && break
      [ -n "$asked" ] || { held=$(names_held "$holders" "$pane"); asked=yes; }
      for cand in $pool; do
        valid_reeve_name "$cand$suffix" || continue
        lines_has "$cand$suffix" "$owned" && continue
        lines_has "$cand$suffix" "$held" || { n=$cand$suffix; break; }
      done
      [ -n "$n" ] && break
    done
    # Ten full pools of live reeves on one home. Still never fail.
    [ -n "$n" ] || n=Reeve
  fi
  name_store "$s" "$n"
  pane_store "$s"
  lock_release "$lk"
  printf '%s\n' "$n"
}

# hand_label <office> <id> [<reeve name>]
#   What a backend shows for a hand: config/hand-label, else `{Office} of
#   {reeve}`. With no name, `{Office}: {id}`, whatever the template. {Office}
#   is the office with its first letter capitalised, {office} as written. The
#   default leaves the id out: herdr shows it on the line under the tab, from
#   the terminal title, and nothing finds a hand by its label.
#   Read whole: config_get squeezes out the spaces this one is made of.
#   Quotes, backslashes and control characters are dropped, so the label stays
#   one argument a dry run can print inside double quotes.
hand_label() {
  local office=$1 id=$2 name=${3:-} t f cap
  cap=$(printf '%s' "${office:0:1}" | tr '[:lower:]' '[:upper:]')${office:1}
  t="{Office}: {id}"
  if [ -n "$name" ]; then
    t="{Office} of {reeve}"
    f=$(config_file hand-label)
    [ -f "$f" ] && f=$(head -n 1 "$f" 2>/dev/null) && [ -n "$f" ] && t=$f
  fi
  t=${t//'{reeve}'/$name}
  t=${t//'{Office}'/$cap}
  t=${t//'{office}'/$office}
  t=${t//'{id}'/$id}
  t=$(printf '%s' "$t" | tr -d '"\\' | tr -d '\000-\037\177')
  [ -n "$t" ] || t="$cap: $id"
  printf '%s\n' "$t"
}

# --- a reeve's group ----------------------------------------------------------
# A reeve owns one group on each backend, a herdr workspace, labelled with its
# name, and its hands open inside it as tabs. The id the backend returned is
# kept in the session's record, one file per backend (`group.herdr`), and
# handed back on the next call so the backend can reuse it rather than make
# another. Presentation only: a missing or failed group means a hand opens where
# it always did, and nothing ever decides anything destructive by it.

group_file() { printf '%s/group.%s\n' "$(session_dir "$1")" "$2"; } # group_file <sid> <backend>

group_known() { # group_known <sid> <backend>   the stored id, or nothing
  local f; f=$(group_file "$1" "$2")
  [ -f "$f" ] && head -n 1 "$f" 2>/dev/null
  return 0
}

# group_held_elsewhere <sid> <backend>   one per line, the group ids other
# reeves hold on this backend. One reeve per workspace: a reeve never relabels
# or nests into a group another is using. A holder on this same pane is the
# session /clear replaced, so it is not a rival, the same as for a name, unless
# its harness still runs and this is another (harness_rival).
#
# A holder with a recorded pane holds its group for as long as that pane
# exists, whatever its heartbeat says: a reeve quiet for an hour is still
# sitting there. Only a pane its server says is gone, or its server's socket
# gone (pane_server_gone), frees the group, and a pane that cannot be checked
# holds it. A holder with no pane, a reeve in a plain terminal, holds while its
# heartbeat is fresh. A group that is no longer its holder's seat
# (group_seats: a workspace its pane left, with no hand of its open there) is
# held by nobody, so a reeve sitting in it now may label it. Nor is one held
# against this reeve only by its holder's unanswered read (`workspace.unread`)
# when this reeve's own recorded seat (`workspace`) is that very workspace: a
# good read seated it there, as seat_rival judges it. Nor, there, by a holder
# this reeve outranks in the seat order (seat_ahead, seat_rank): a reeve moved
# back into a workspace another labelled since holds it ahead of that one, as
# seat_rival says, so its hands go there and it relabels it. The outranked one
# then finds it held: refused by seat_rival for a brief or dispatch, and its
# reeve-name labels nothing and makes nothing.
#
# Given <name>, a record under that same name is this reeve's own past, by the
# name rule: no two live reeves share one. It holds nothing against this one
# once holder_live says it is gone, so a reeve relaunched in another pane can
# go back to the workspace its hands are in.
group_held_elsewhere() {
  local me=$1 b=$2 n=${3:-} pane ws d k p g seated mine='' rank=''
  pane=$(reeve_pane)
  ws=$(head -n 1 "$(session_dir "$me")/workspace" 2>/dev/null | tr -d '[:space:]')
  for d in "$REEVE_HOME_D"/state/sessions/*; do
    [ -f "$d/group.$b" ] || continue
    k=$(basename "$d"); [ "$k" = "$me" ] && continue
    [ -n "$n" ] && [ "$(session_name "$k")" = "$n" ] && ! holder_live "$k" && continue
    p=$(session_pane "$k" | tr -d '[:space:]')
    if [ -n "$p" ]; then
      pane_eq "$p" "$pane" && ! harness_rival "$k" && continue
      pane_server_gone "$p" && continue
      pane_gone "$p" "$(session_backend "$k")" && continue
    else
      [ "$(session_state "$k")" = alive ] || continue
    fi
    g=$(head -n 1 "$d/group.$b" 2>/dev/null)
    [ -n "$g" ] || continue
    seated=''
    if pane_eq "$g" "$ws"; then
      seated=seated
      [ -n "$rank" ] || { mine=$(harness_pid); rank=$(seat_rank "$me" "$mine"); }
      seat_ahead "$k" "$mine" "$rank" || continue
    fi
    group_seats "$k" "$b" "$seated" && printf '%s\n' "$g"
  done
  return 0
}

# group_seats <sid> <backend> [seated]   0 when that record's group
# (`group.<backend>`) is still a seat of its reeve: it is the workspace the
# record's pane sits in (`workspace`, or `workspace.unread` while a read of that
# pane went unanswered and its harness runs, workspace_unread, never when asked
# for a reeve already `seated` there, seat_rival and group_held_elsewhere), the
# record has no such workspace (a plain terminal, where the group is the only
# one it has), it bears no name to look its hands up by, or
# hands of its name still run there (group_keeps_hands). A reeve whose pane
# moved keeps the workspace it left only while its hand tabs are open there:
# `group.<backend>` is rewritten only by reeve_group, at its next name or
# dispatch, so a reeve that only watched since would otherwise hold the old
# workspace for good and refuse a new reeve there. Read here, at each ask, so
# the last hand closing frees it with nothing rewritten. No group recorded is
# no seat; a hand whose pane its server cannot show is read as gone, as
# group_keeps_hands reads it for dispatch.
group_seats() {
  local d kg kw n
  d=$(session_dir "$1")
  kg=$(head -n 1 "$d/group.$2" 2>/dev/null | tr -d '[:space:]'); [ -n "$kg" ] || return 1
  kw=$(head -n 1 "$d/workspace" 2>/dev/null | tr -d '[:space:]')
  [ -n "$kw" ] || return 0
  pane_eq "$kg" "$kw" && return 0
  if [ "${3:-}" != seated ]; then pane_eq "$kg" "$(workspace_unread "$1")" && return 0; fi
  n=$(session_name "$1"); [ -n "$n" ] || return 0
  group_keeps_hands "$REEVE_ROOT_D/bin" "$2" "$n" "$kg"
}

# group_of_name <sid> <backend> <name>   the group the newest other record under
# this name kept, or nothing. How a group follows its name: through /clear,
# which inherits the name by pane, and through claim, which takes it back from
# a handoff. Without it each new session id made one more workspace under the
# same name and nothing ever closed them.
group_of_name() {
  local me=$1 b=$2 n=$3 d k
  for d in "$REEVE_HOME_D"/state/sessions/*; do
    [ -f "$d/group.$b" ] || continue
    k=$(basename "$d"); [ "$k" = "$me" ] && continue
    [ "$(session_name "$k")" = "$n" ] || continue
    printf '%s %s\n' "$(tr -dc '0-9' 2>/dev/null < "$d/seen")" "$(head -n 1 "$d/group.$b" 2>/dev/null)"
  done | sort -n | tail -n 1 | sed 's/^[0-9]* *//'
}

# group_args <sid> <backend> <name>   what reeve_group hands ensure_group after
# the name: the known id on the first line, empty when there is none, then each
# held id. One place, so a dispatch dry run prints the very call it would make.
group_args() {
  local known
  known=$(group_known "$1" "$2")
  [ -n "$known" ] || known=$(group_of_name "$1" "$2" "$3")
  printf '%s\n' "$known"
  group_held_elsewhere "$1" "$2" "$3"
}

# group_keeps_hands <bin> <backend> <name> <known>   0 when hands of this name's
# errands still run in the known group: an errand in flight under <name>, on
# this backend, whose target opens in that group and still exists there. Then
# the known group is this reeve's even when it now sits in another workspace,
# and its next hands go beside the others rather than into a second one.
group_keeps_hands() {
  local bin=$1 b=$2 n=$3 known=$4 f i tgt
  [ -n "$known" ] && [ -n "$n" ] || return 1
  for f in "$REEVE_HOME_D"/state/*.meta; do
    [ -f "$f" ] || continue
    i=$(basename "$f" .meta)
    [ -z "$(meta_get "$i" tornDown '')" ] || continue
    [ "$(meta_get "$i" reeve '')" = "$n" ] || continue
    [ "$(meta_get "$i" backend '')" = "$b" ] || continue
    tgt=$(meta_get "$i" target '')
    case $tgt in *'|'*) ;; *) continue ;; esac
    [ "${tgt%%|*}" = "${known%%@*}" ] || continue
    "$bin/reeve-backend" call target_exists "$tgt" --backend "$b" >/dev/null 2>&1 && return 0
  done
  return 1
}

# group_names <sid> <backend> <name> <known>   the names this reeve's records
# held for <known>, space separated: this session's, and those of each other
# record under this name that kept that same id. A backend relabels a known
# group only when it still shows one of them, so an id the server has since
# given to someone else's workspace is never renamed.
group_names() {
  local me=$1 b=$2 n=$3 known=$4 d k
  [ -n "$known" ] || return 0
  {
    session_names "$me"
    for d in "$REEVE_HOME_D"/state/sessions/*; do
      [ -f "$d/group.$b" ] || continue
      k=$(basename "$d"); [ "$k" = "$me" ] && continue
      [ "$(session_name "$k")" = "$n" ] || continue
      [ "$(head -n 1 "$d/group.$b" 2>/dev/null)" = "$known" ] || continue
      session_names "$k"
    done
  } | awk '!seen[$0]++' | tr '\n' ' ' | sed 's/ *$//'
}

# reeve_group <bin> <backend> <name>   ensure this session's group, store and
# print its id. rc 1 with nothing printed when there is no session, no name, or
# the backend has no ensure_group or it failed; the caller says so and carries
# on. The backend's own reason goes to stderr first, so the caller's note says
# why: dispatch's "gave <Name> no group" read alone when a socket refusal was
# dropped here. Not in REEVE_GROUP_NO_CREATE mode, reeve-name's, where the
# backend's "none is made here" is the caller's own note again. Its notes on a
# group that worked, such as passing over a workspace another reeve holds, are
# repeated too.
#
# The backend is handed this session's kept id, else the one its name kept, and
# every id another live reeve holds, which it never relabels or reuses. Under a
# lock, so two reeves starting in one workspace do not both take it.
#
# REEVE_GROUP_KEEP=1 tells it the known group still holds hands of this name
# (group_keeps_hands): it is then reused before the workspace the reeve now
# sits in, so a reeve that moved keeps one workspace while its hands run there.
reeve_group() {
  local bin=$1 b=$2 n=$3 s known g f lk err rc held args keep=''
  s=$(reeve_session); [ -n "$s" ] && [ -n "$n" ] || return 1
  lk=$(lock_acquire groups 15 "$(config_get lock-stale 10)") || return 1
  args=$(group_args "$s" "$b" "$n")
  known=$(printf '%s\n' "$args" | head -n 1)
  held=$(printf '%s\n' "$args" | sed 1d)
  group_keeps_hands "$bin" "$b" "$n" "$known" && keep=1
  err=$(mktemp "${TMPDIR:-/tmp}/reeve-group.XXXXXX") || { lock_release "$lk"; return 1; }
  # shellcheck disable=SC2086
  g=$(IFS='
'; REEVE_GROUP_KEEP=$keep REEVE_GROUP_NAMES=$(group_names "$s" "$b" "$n" "$known") \
     "$bin/reeve-backend" call ensure_group "$n" "$known" $held --backend "$b" 2>"$err"); rc=$?
  g=$(printf '%s\n' "$g" | head -n 1)
  if [ "$rc" -ne 0 ] || [ -z "$g" ]; then
    [ -n "${REEVE_GROUP_NO_CREATE:-}" ] || cat "$err" >&2
    rm -f "$err"; lock_release "$lk"; return 1
  fi
  cat "$err" >&2; rm -f "$err"
  if [ "$g" != "$(group_known "$s" "$b")" ]; then
    f=$(group_file "$s" "$b")
    mkdir -p "$(dirname "$f")" 2>/dev/null \
      && { printf '%s\n' "$g" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" || rm -f "$f.$$"; }
  fi
  lock_release "$lk"
  printf '%s\n' "$g"
}
# --- output -----------------------------------------------------------------
# Everything a script prints is read by the reeve, so keep it one fact per line.

die()  { printf 'reeve: %s\n' "$*" >&2; exit 1; }
warn() { printf 'reeve: %s\n' "$*" >&2; }
info() { printf '%s\n' "$*"; }

# print_help <script-path>   the script's own header comment, whole.
#
# A tool's usage IS its header comment, so this reads to wherever that comment
# actually ends rather than a fixed line range someone has to remember to
# update. The block is the shebang, then every line starting with '#' right
# after it; the first line that is not one ends the block.
print_help() {
  awk 'NR == 1 && /^#!/ { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"
}

# --- list matching ---------------------------------------------------------
# Never use `... | grep -q` under `set -o pipefail`. grep -q exits on the first
# match and closes the pipe, the upstream writer gets EPIPE, and pipefail then
# reports the whole pipeline as failed. The practical symptom is that matching
# the FIRST item of a list fails while the LAST one succeeds. Use these instead.

lines_has() {
  # lines_has <needle> <newline-separated-haystack>
  local needle=$1 hay=${2:-} line
  [ -n "$hay" ] || return 1
  while IFS= read -r line; do
    [ "$line" = "$needle" ] && return 0
  done <<LINES_HAS_EOF
$hay
LINES_HAS_EOF
  return 1
}

words_has() {
  # words_has <needle> <space-separated-haystack>
  local needle=$1 w
  for w in ${2:-}; do [ "$w" = "$needle" ] && return 0; done
  return 1
}

# --- errand ids -------------------------------------------------------------
# An errand id is also a branch suffix, a directory name and a backend label,
# so it must survive all three. Kebab case, no leading digit, bounded length.

valid_id() {
  # Negated classes rather than a positive pattern: `[a-z][a-z0-9-]*` needs two
  # characters to match at all, so it wrongly rejected a one character id.
  case $1 in
    ''|*[!a-z0-9-]*) return 1 ;;   # only lowercase, digits, hyphen
    [!a-z]*)         return 1 ;;   # must start with a letter
    *--*|*-)         return 1 ;;   # no doubled and no trailing hyphen
  esac
  [ ${#1} -le 48 ] || return 1
  return 0
}

require_id() {
  [ -n "${1:-}" ] || die "no errand id given"
  valid_id "$1" || die "bad errand id '$1': lowercase letters, digits and single hyphens, must start with a letter, max 48 chars"
}

slugify() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-*//' -e 's/-*$//' -e 's/--*/-/g' \
    | cut -c1-48 | sed -e 's/-*$//'
}

today() { date +%Y-%m-%d; }

# --- errand metadata --------------------------------------------------------
# key=value lines, one per line, no quoting. Absent key means absent, which is
# not the same as empty: meta_get returns the fallback only when the key is
# missing entirely.

meta_get() {
  local id=$1 key=$2 fallback=${3:-} f
  f=$(meta_file "$id")
  [ -f "$f" ] || { printf '%s\n' "$fallback"; return; }
  local line
  line=$(grep -m1 "^${key}=" "$f" 2>/dev/null) || { printf '%s\n' "$fallback"; return; }
  printf '%s\n' "${line#*=}"
}

meta_set() {
  local id=$1 key=$2 val=$3 f tmp
  f=$(meta_file "$id")
  mkdir -p "$(dirname "$f")"
  tmp="$f.$$"
  if [ -f "$f" ]; then grep -v "^${key}=" "$f" > "$tmp" 2>/dev/null || : ; else : > "$tmp"; fi
  printf '%s=%s\n' "$key" "$val" >> "$tmp"
  mv "$tmp" "$f"
}

meta_write() {
  # meta_write <id> <key=val> ...  Atomic whole-file write for initial creation.
  local id=$1; shift
  local f tmp
  f=$(meta_file "$id"); mkdir -p "$(dirname "$f")"; tmp="$f.$$"
  : > "$tmp"
  local kv
  for kv in "$@"; do printf '%s\n' "$kv" >> "$tmp"; done
  mv "$tmp" "$f"
}

# branch_birth <repo> <branch> -> "<sha> <unix time>" of the branch's oldest
# reflog entry, or nothing. The identity of one ref rather than of its name:
# deleting a branch, by any route, deletes its reflog with it (files and
# reftable alike), so a later branch of the same name starts a reflog of its
# own and is born again. Nothing when there is no reflog, it expired, or
# core.logAllRefUpdates is off; a caller reads that as no identity. Nothing
# either when any entry is a `git branch -m/-M` rename or `-c/-C` copy onto the
# name: on reftable a forced one keeps the overwritten ref's old entries, so
# the oldest would still be the household's birth under another ref's content.
branch_birth() {
  local log line
  log=$(git -C "$1" reflog show --date=unix --format='%H %gd%x09%gs' "refs/heads/$2" -- 2>/dev/null) \
    || return 0
  while IFS= read -r line; do
    case $line in
      *"	"[Bb]"ranch: renamed refs/heads/"*" to refs/heads/$2" \
      | *"	"[Bb]"ranch: copied refs/heads/"*" to refs/heads/$2") return 0 ;;
    esac
  done <<< "$log"
  printf '%s\n' "$log" | tail -n 1 | cut -f 1 \
    | sed -n 's/^\([0-9a-f]\{40,\}\) .*@{\([0-9]\{1,\}\)}$/\1 \2/p'
}

# branch_owned <id> -> 0 when the record's branch= is the very ref its dispatch
# made: branchMade= is that ref's birth now, and nothing since dropped it. The
# rule --prove-landed in bin/reeve-teardown applies, asked of one record, so a
# later branch of the name, the liege's or anyone's, is never the record's own.
branch_owned() {
  local br made rp
  br=$(meta_get "$1" branch ''); made=$(meta_get "$1" branchMade ''); rp=$(meta_get "$1" repo '')
  [ -n "$br" ] && [ -n "$made" ] && [ -n "$rp" ] || return 1
  [ -z "$(meta_get "$1" branchDropped '')" ] || return 1
  [ "$(branch_birth "$rp" "$br")" = "$made" ]
}

# holding_default <holding> -> its base: in manors.md, else main. The branch
# work lands on, resolved as bin/reeve-brief and bin/reeve-teardown resolve it.
holding_default() {
  local d=main
  [ -n "${1:-}" ] && d=$(holding_field "$1" base main)
  printf '%s\n' "$d"
}

# records_of_repo <repo> -> "<id><TAB><branch>" for every errand record whose
# repo= is that repository, read the way meta_get reads them (the first repo=
# and branch= of each file). One awk over every record and one `cd` per
# distinct repo= value, where a meta_get and a `cd` per record per question cost
# seconds on a home of several hundred records.
records_of_repo() {
  local repo_p raw raws=''
  repo_p=$(cd "$1" 2>/dev/null && pwd -P) || return 0
  set -- "$REEVE_HOME_D"/state/*.meta
  [ -f "$1" ] || return 0
  while IFS= read -r raw; do
    [ -n "$raw" ] && [ "$(cd "$raw" 2>/dev/null && pwd -P)" = "$repo_p" ] \
      && raws="$raws$raw
"
  done <<ROR_EOF
$(awk '/^repo=/ && !(FILENAME in seen) { seen[FILENAME] = 1; print substr($0, 6) }' "$@" \
  | sort -u)
ROR_EOF
  [ -n "$raws" ] || return 0
  ROR_REPOS=$raws awk '
    BEGIN { n = split(ENVIRON["ROR_REPOS"], a, "\n")
            for (k = 1; k <= n; k++) if (a[k] != "") want[a[k]] = 1 }
    function flush() { if (f != "" && hr && (r in want)) print f "\t" b }
    FNR == 1 { flush(); f = FILENAME; sub(/.*\//, "", f); sub(/\.meta$/, "", f)
               r = ""; b = ""; hr = 0; hb = 0 }
    /^repo=/ && !hr { r = substr($0, 6); hr = 1 }
    /^branch=/ && !hb { b = substr($0, 8); hb = 1 }
    END { flush() }' "$@"
}

# long_lived_branches <repo> [<holding>] -> the branches work lands on, one per
# line: the holding's default, then each of main, master, dev and develop that
# exists as refs/heads/<name> and that no errand record of the repository names
# as its branch=, so an errand's branch is never one. The liege lands on these,
# and work on any of them has landed, as bin/reeve-teardown's landed-work test
# and its sweep read it.
#
# A sweep computes the set once and hands it to every teardown it runs as
# REEVE_LONG_LIVED, "<repo>\t<default>\t<names...>", read back only for that
# same repository and default. It is an environment variable, so anyone can set
# it, and this set is the landed-work test itself: the cache may only narrow.
# Its names are put to the very test below, each one of the default, main,
# master, dev or develop, existing, and named by no record; it only spares the
# `cd` per distinct repo= that records_of_repo pays, since records_naming_any
# asks only about the few records that name one of them.
long_lived_branches() {
  local repo=$1 d n repo_p named seen='' c_repo c_def c_names cand=''
  repo_p=$(cd "$repo" 2>/dev/null && pwd -P) || return 0
  d=$(holding_default "${2:-}")
  if [ -n "${REEVE_LONG_LIVED:-}" ]; then
    IFS=$'\t' read -r c_repo c_def c_names <<< "$REEVE_LONG_LIVED"
    if [ "$c_repo" = "$repo_p" ] && [ "$c_def" = "$d" ]; then
      for n in $c_names; do
        case " $d main master dev develop " in *" $n "*) cand="$cand $n" ;; esac
      done
      [ -n "$cand" ] || return 0
      # shellcheck disable=SC2086 # cand: the vetted names, word-split on purpose
      named=$(records_naming_any "$repo" $cand)
    fi
  fi
  if [ -z "$cand" ]; then
    cand="$d main master dev develop"
    named=$(records_of_repo "$repo" | cut -f2)
  fi
  for n in $cand; do
    case " $seen " in *" $n "*) continue ;; esac
    seen="$seen $n"
    git -C "$repo" rev-parse --verify --quiet "refs/heads/$n^{commit}" >/dev/null 2>&1 || continue
    [ "$n" != "$d" ] && lines_has "$n" "$named" && continue
    printf '%s\n' "$n"
  done
}

# records_naming_any <repo> <branch...> -> the branch= of every errand record
# of the repository whose branch= is one of those names, read the way
# records_of_repo reads them (the first repo= and branch= of each file). One
# awk over every record, then a `cd` only for the records naming one.
records_naming_any() {
  local repo_p rr rb
  repo_p=$(cd "$1" 2>/dev/null && pwd -P) || return 0
  shift
  [ "$#" -gt 0 ] || return 0
  RNA_NAMES="$*" awk '
    BEGIN { n = split(ENVIRON["RNA_NAMES"], a, " ")
            for (k = 1; k <= n; k++) want[a[k]] = 1 }
    function flush() { if (f && hr && hb && (b in want)) print r "\t" b }
    FNR == 1 { flush(); f = 1; r = ""; b = ""; hr = 0; hb = 0 }
    /^repo=/ && !hr { r = substr($0, 6); hr = 1 }
    /^branch=/ && !hb { b = substr($0, 8); hb = 1 }
    END { flush() }' "$REEVE_HOME_D"/state/*.meta 2>/dev/null \
  | while IFS=$'\t' read -r rr rb; do
      [ -n "$rr" ] && [ "$(cd "$rr" 2>/dev/null && pwd -P)" = "$repo_p" ] && printf '%s\n' "$rb"
    done
  return 0
}

# long_lived_cache <repo> [<holding>] -> the REEVE_LONG_LIVED value for that
# repository, for a caller about to run several teardowns in it.
long_lived_cache() {
  local repo_p
  repo_p=$(cd "$1" 2>/dev/null && pwd -P) || return 0
  printf '%s\t%s\t%s\n' "$repo_p" "$(holding_default "${2:-}")" \
    "$(long_lived_branches "$1" "${2:-}" | tr '\n' ' ')"
}

# branch_landed_long <repo> <branch> [<holding>] -> 0 when refs/heads/<branch>
# is on any of long_lived_branches, the question a sweep or a teardown asks
# before it drops a branch with its copy.
branch_landed_long() {
  local n
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    branch_landed "$1" "$2" "$n" && return 0
  done <<BLL_EOF
$(long_lived_branches "$1" "${3:-}")
BLL_EOF
  return 1
}

# branch_landed <repo> <branch> <default> -> 0 when refs/heads/<branch> is
# reachable from refs/heads/<default>, so `git branch -d` against it loses
# nothing. Never the default itself; anything git cannot answer is not landed.
branch_landed() {
  local b d
  [ -n "$2" ] && [ "$2" != "$3" ] || return 1
  b=$(git -C "$1" rev-parse --verify --quiet "refs/heads/$2^{commit}" 2>/dev/null) || return 1
  d=$(git -C "$1" rev-parse --verify --quiet "refs/heads/$3^{commit}" 2>/dev/null) || return 1
  git -C "$1" merge-base --is-ancestor "$b" "$d" 2>/dev/null
}

# errand_session <id> <bin dir>
#
# The hand's session as the errand records it, for a command about to type into
# it. Sets `target`, `backend` and `live` in the caller, `live` being the
# backend's agent_state, or `unreadable` when it could not be asked. Returns 1,
# with `live` empty, when the record names no session, so each caller says what
# that means for it. The bin dir is the caller's, as for stale_silence.
errand_session() {
  target=$(meta_get "$1" target '')
  backend=$(meta_get "$1" backend herdr)
  live=''
  [ -n "$target" ] || return 1
  live=$("$2/reeve-backend" call agent_state "$target" --backend "$backend" 2>/dev/null || echo unreadable)
}

# --- status reconciliation --------------------------------------------------
# The status file is append-only and every append is a WAKE EVENT, not the
# current state. This function is the single owner of turning the log into a
# verdict. Nothing else may read the last line and call it the state.
#
# Grammar, one per line:   <state>[ [key=<slug>]]: [<stamp> ]<note>
# States: working needs-decision blocked done failed resolved
#
# The stamp is the UTC time the line was written, `2026-10-04T15:36:02Z`, put
# there by status_append and never typed by a hand. Optional, because every log
# written before it existed has none, and a hand whose helper refused may still
# append a bare line: both read exactly as they always did. It sits after the
# state's colon, never before the state, so a reader from before the stamp
# still splits the state at its first colon and reads state, key and decision
# right; all it shows is the stamp at the front of the note. A watch or a reeve
# on older code shares this home with newer writers, so the placement is the
# compatibility. The interim form, `<stamp> <state>...: <note>`, is still read,
# since logs written by it exist on disk.
#
# A needs-decision stays open until a resolved with the SAME key lands. A later
# done: never closes it, because a hand finishing is not the liege answering.
#
# Prints, in order:
#   state=<verdict>
#   open=<count of open decisions>
#   divergence=<yes|no>     terminal state reached with decisions still open
#   last=<last note>
#   at=<stamp of the line that note came from, empty when it carried none>
#   decision=<key>\t<question>    one line per open decision, in order asked

# A stamp, as a case pattern: ISO 8601, UTC, whole seconds, `Z`. Unquoted where
# it is used, so it globs.
status_stamp_glob='[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'

status_stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# status_append <status file> <head> <note>
#
# The one writer of a status line: bin/reeve-say for a hand, bin/reeve-answer
# for the reeve. Stamps it here, so no hand ever types the time. One printf,
# one line, one write under PIPE_BUF, so an append racing another lands whole.
# A newline in the note would forge a second line, so it is flattened to a space.
status_append() {
  local note
  note=$(printf '%s' "$3" | tr '\r\n' '  ')
  printf '%s: %s %s\n' "$2" "$(status_stamp)" "$note" >> "$1"
}

status_reconcile() {
  local id=$1 f
  f=$(status_file "$id")
  if [ ! -f "$f" ]; then
    printf 'state=absent\nopen=0\ndivergence=no\nlast=\n'
    return 0
  fi

  local terminal='' progress='' last='' at='' opened='' resolved=''
  local line state key note stamp
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in ''|'#'*) continue ;; esac
    stamp=''
    # the interim leading form: its own colons would end the state at the hour
    case $line in $status_stamp_glob' '*) stamp=${line%% *}; line=${line#* } ;; esac
    # split off the note at the first colon that ends the state token
    state=${line%%:*}
    note=${line#*:}
    note=${note# }
    case $note in $status_stamp_glob' '*) stamp=${note%% *}; note=${note#* } ;; esac
    key=''
    case $state in
      *'[key='*']')
        key=${state#*'[key='}; key=${key%%']'*}
        state=${state%%'['*}
        ;;
    esac
    # In the shell, not through tr: a fork per line was most of what reading a
    # log cost, and the listing reads every log in flight once a second.
    state=${state//[[:space:]]/}
    case $state in
      working)        progress=$state; last=$note; at=$stamp ;;
      blocked|failed) terminal=''; progress=$state; last=$note; at=$stamp ;;
      done)           terminal=$state; last=$note; at=$stamp ;;
      needs-decision) [ -n "$key" ] || key="unkeyed-$(printf '%s' "$note" | cksum | cut -d' ' -f1)"
                      opened="$opened$key	$note
"; last=$note; at=$stamp ;;
      resolved)       [ -n "$key" ] && resolved="$resolved$key
" ;;
      *)              : ;;  # unknown verb: ignore, never guess
    esac
  done < "$f"

  # open = opened minus resolved, preserving ask order, deduped by key
  local open_lines='' okey seen=''
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    okey=${line%%	*}
    lines_has "$okey" "$resolved" && continue
    lines_has "$okey" "$seen"     && continue
    seen="$seen$okey
"
    open_lines="$open_lines$line
"
  done <<EOS
$opened
EOS

  local open_n=0
  if [ -n "$open_lines" ]; then
    open_n=$(printf '%s' "$open_lines" | grep -c . 2>/dev/null) || open_n=0
    open_n=$(printf '%s' "$open_n" | tr -d '[:space:]')
    [ -n "$open_n" ] || open_n=0
  fi

  local verdict divergence=no
  if [ "$open_n" -gt 0 ]; then
    verdict=needs-decision
    # a hand that reported done while a decision is open is a divergence: the
    # work cannot be complete if a question it depends on was never answered
    case $terminal in done) divergence=yes ;; esac
    case $progress in blocked|failed) divergence=yes ;; esac
  elif [ -n "$terminal" ]; then
    verdict=$terminal
  elif [ -n "$progress" ]; then
    verdict=$progress
  else
    verdict=unknown
  fi

  printf 'state=%s\n' "$verdict"
  printf 'open=%s\n' "$open_n"
  printf 'divergence=%s\n' "$divergence"
  printf 'last=%s\n' "$last"
  printf 'at=%s\n' "$at"
  printf '%s' "$open_lines" | while IFS= read -r line; do
    [ -n "$line" ] && printf 'decision=%s\n' "$line"
  done
  return 0
}

status_field() {
  # status_field <id> <field>
  #
  # Read without a pipe, for the reason the header of this file gives about
  # `grep -q`: `grep -m1` exits on its first match and closes the pipe under it,
  # and status_reconcile is still writing its `decision=` lines when it does. The
  # value was always right, because the match had already come back, but the
  # writer got EPIPE and bash printed "printf: write error: Broken pipe" on
  # stderr for it. Only when the errand had an open decision, and only when the
  # reader won the race, so it read as noise from nowhere. A caretaker has to be
  # silent to be useful, and that includes not saying this.
  #
  # Same values, and that part was measured: byte identical over 306 cases,
  # including a missing field, an empty one, values carrying tabs, globs and
  # backslashes, an errand with sixty open decisions and an errand that does not
  # exist. Not the same exit status, which an earlier note here claimed and this
  # one corrects: the piped form returned 1 when the field was absent, because
  # `grep -m1` missed and pipefail carried it out, and 141 when it lost the race
  # above. This form returns 0 always. Nothing reads it, today: all ten call
  # sites capture with $(...) and no script in bin/ runs under `set -e`. Anything
  # that comes to depend on an absent field being distinguishable from an empty
  # one has to reintroduce that distinction deliberately, and say so here, rather
  # than find it by accident in an exit status.
  local line key=$2
  while IFS= read -r line; do
    case $line in "$key="*) printf '%s\n' "${line#"$key="}"; return 0 ;; esac
  done <<STATUS_FIELD_EOF
$(status_reconcile "$1")
STATUS_FIELD_EOF
  return 0
}

# --- settled errands --------------------------------------------------------
# A home keeps every errand it ever ran, and nearly all of them are finished:
# done or failed, nothing open, copy and session gone. Their verdict cannot
# change unless their log does, yet a listing reconciled every one of them on
# every look, a few hundred forks a row, and took minutes on a home of five
# hundred. So the verdict of a finished log is written down once, as
# state/settled/<id>, `<state> <length>`, and read back with builtins alone.
#
# The length is the log's, in characters as `read` counts them, and it is the
# whole invalidation: the log is append only, so any line added after, a
# `resolved`, a hand steered back to `working:`, makes it longer and the marker
# no longer matches. Not the file's mtime, which bash 3.2 compares in whole
# seconds, so a line appended in the second the marker was written would have
# read as nothing new. A locale that counts differently is a miss, never a
# wrong hit: the marker is rewritten from a fresh reconcile.
#
# The whole file, past any NUL: one `read -d ''` stops at the first, so a log
# holding one (only a raw write can put it there) measured the same however
# much was appended after, and never gave way. Not `wc -c` or `stat`, which
# would cost the fork per errand this is here to save.
#
# Only a verdict of done or failed with nothing open is ever written, so a
# marker that matches means exactly that. status_reconcile stays the one reader
# of the grammar: this only remembers what it said.

settled_file() { printf '%s/state/settled/%s\n' "$REEVE_HOME_D" "$1"; }

# log_length <file>   LOG_LEN set to the file's length, every NUL counted as
# one, read with builtins alone. A file that cannot be read measures 0.
log_length() {
  local chunk=''
  LOG_LEN=0
  while IFS= read -r -d '' chunk; do LOG_LEN=$((LOG_LEN + ${#chunk} + 1)); done < "$1" 2>/dev/null
  LOG_LEN=$((LOG_LEN + ${#chunk}))
}

# settled_get <id>   0 when the marker stands and the log has not grown since,
# with SETTLED set to the verdict, done or failed. No fork.
settled_get() {
  local m s v='' n=''
  SETTLED=''
  m="$REEVE_HOME_D/state/settled/$1"; s="$REEVE_HOME_D/errands/$1/status"
  [ -f "$m" ] && [ -f "$s" ] || return 1
  IFS=' ' read -r v n < "$m" 2>/dev/null || [ -n "$v" ] || return 1
  log_length "$s"
  [ "$LOG_LEN" = "$n" ] || return 1
  case $v in done|failed) SETTLED=$v; return 0 ;; esac
  return 1
}

# settled_note <id>   reconcile once, and when the verdict is done or failed
# with nothing open, write the marker and return 0 with SETTLED set. The log is
# read on both sides of the reconcile, and a log that grew in between is not
# written down: the verdict may predate the line. A marker that cannot be
# written costs only the next listing the same reconcile.
settled_note() {
  local id=$1 s m d n1 line st='' open=''
  SETTLED=''
  s=$(status_file "$id"); m=$(settled_file "$id")
  [ -f "$s" ] || return 1
  log_length "$s"; n1=$LOG_LEN
  while IFS= read -r line; do
    case $line in
      state=*) st=${line#state=} ;;
      open=*)  open=${line#open=} ;;
    esac
  done <<SETTLED_EOF
$(status_reconcile "$id")
SETTLED_EOF
  log_length "$s"
  [ "$n1" = "$LOG_LEN" ] || return 1
  case $st in done|failed) ;; *) return 1 ;; esac
  [ "$open" = 0 ] || return 1
  d=${m%/*}
  [ -d "$d" ] || mkdir -p "$d" 2>/dev/null
  # Written in place, no rename: a fork per errand is what this is here to
  # save, and a marker caught half written reads as a miss, never as a verdict.
  { printf '%s %s\n' "$st" "$n1" > "$m"; } 2>/dev/null
  SETTLED=$st
  return 0
}

# --- staleness --------------------------------------------------------------
# A hand whose last word was `working:` and whose session sits idle at its
# prompt, while its status file has not grown for longer than a threshold, is
# STALE. Measured, because nothing else separated a hand thinking hard for forty
# minutes from one whose turn died the night before: three hands ended their
# turns on `API Error: Can't reach the API server (ENOTFOUND)` when the network
# dropped, sat alive and idle with `working:` as their last line, and every tool
# here read that as progress for twenty two hours.
#
# Three signals, all required, and a fourth that only shortens the wait:
#
#   reported state is `working`    done, failed and an open decision explain the
#                                  silence. So does `blocked`: the hand said it
#                                  is waiting on the reeve, the reeve was woken
#                                  for it, and a second wake about the same stall
#                                  adds nothing, the rule the attention probe in
#                                  bin/reeve-sentry already follows
#   attention is `settled`         idle at its own composer. `working` is a turn
#                                  in progress however long, `waiting` is the
#                                  attention probe's own wake, and `unknown` is a
#                                  backend that cannot say, never a licence
#   silent past `hand-stale`       seconds since the status file last changed,
#                                  default two hours, three times the longest
#                                  legitimate turn seen so far
#   the pane shows a dead turn     claude's own `API Error:` line ending the last
#                                  turn of an idle pane. The turn is provably over, so
#                                  the long wait that protects a long turn is not
#                                  needed: `hand-stale-error` applies instead,
#                                  default ten minutes
#
# The marker is cheap and only ever moves the verdict earlier on evidence: the
# pane is read only for an errand that already passed the first two, and a
# capture that fails or a harness that words its errors differently falls back
# to time alone, which is the later answer, never the wrong one.
#
# Either threshold set to 0 turns its half off, and only its half. A value that
# is not a whole number turns its half off too, rather than reading as zero
# seconds and firing on every poll: fail closed, the same way an unreadable
# backend does. Closed is also silent, so stale_config_warn says so, and both
# the sentry and the listing run it.

stale_after() { # stale_after <config key> <default>   prints seconds, or rc 1 when off
  local v; v=$(config_get "$1" "$2")
  case $v in ''|*[!0-9]*) return 1 ;; esac
  [ "$v" -gt 0 ] || return 1
  printf '%s\n' "$v"
}

# One stderr line per threshold that is set to something other than a whole
# number. Zero is a choice and is not remarked on.
stale_config_warn() {
  case $(config_get hand-stale 0) in
    ''|*[!0-9]*) warn "config/hand-stale is not a whole number of seconds, so the staleness check on time alone is off" ;;
  esac
  case $(config_get hand-stale-error 0) in
    ''|*[!0-9]*) warn "config/hand-stale-error is not a whole number of seconds, so the shorter staleness check after an API error is off" ;;
  esac
  case $(config_get hand-wedged 0) in
    ''|*[!0-9]*) warn "config/hand-wedged is not a whole number of seconds, so the check for a hand wedged mid turn is off" ;;
  esac
}

# How many lines this errand's log holds right now. grep -c pads its answer on
# some platforms and says nothing at all when the file is missing, so the trim
# and the zero are both load bearing.
status_lines() {
  local n=0
  [ -f "$1" ] && n=$(grep -c . "$1" 2>/dev/null || echo 0)
  n=$(printf '%s' "$n" | tr -d '[:space:]')
  printf '%s' "${n:-0}"
}

# The status file's mtime, BSD stat first, then GNU.
# file_mtime <path>   its mtime in epoch seconds. GNU form first: GNU `stat -f`
# is filesystem mode and prints to stdout before it fails, while BSD `stat -c`
# fails with nothing on stdout (measured on macOS), so this order is clean on both.
file_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
status_mtime() { file_mtime "$1"; }

# Seconds since the status file last changed. The file's own mtime, because an
# append is the only thing that changes it, and it needs no record of our own.
status_silence() { # status_silence <id>
  local f m now
  f=$(status_file "$1"); [ -f "$f" ] || return 1
  m=$(status_mtime "$f") || return 1
  case $m in ''|*[!0-9]*) return 1 ;; esac
  now=${REEVE_NOW:-$(date +%s)}
  [ "$now" -ge "$m" ] || { printf '0\n'; return 0; }
  printf '%s\n' $(( now - m ))
}

# Captured pane text in, yes or no out. Only the last turn's transcript is read:
# the lines above the composer, the last `❯` line, with blank lines and the
# composer's rules dropped, and of those only the last twelve. A fixed tail of
# the capture once missed a dead turn outright: a settled claude pane pads the
# gap between its transcript and its composer with blank rows, 35 of 52 on a
# real herdr capture, and the composer's box and status lines took the rest.
#
# Only a line that STARTS with the error counts, right after claude's `⏺` or `⎿`
# and its indent: a hand writing about API errors puts the words mid sentence,
# and where its prose wraps, the continuation line opens with bare indent and no
# glyph, so it cannot pass for one. And only the last such line, with no `⏺` or
# `❯` entry after it: an error the turn went on past is a turn that recovered.
# The `✻ Baked for ... · done` footer under it opens no entry, so a dead turn
# still reads dead with it there.
#
# It assumes a settled pane, which its one caller, stale_silence, checks first
# (attn=settled). On its own it is neither dialog nor spinner safe: a permission
# dialog's `❯ 1. Yes` reads as the composer, and a spinner line under an error
# opens no entry, so either can read dead. Any new caller must gate on settled.
turn_died_from_text() {
  local t c e
  t=$(printf '%s\n' "$1")
  c=$(grep -nE '^[[:space:]]*❯' <<<"$t" | tail -n 1 | cut -d: -f1)
  [ -n "$c" ] && t=$(head -n $(( c - 1 )) <<<"$t")
  t=$(grep -vE '^[[:space:] ─]*$' <<<"$t" | tail -n 12)
  e=$(grep -nE '^[[:space:]]*(⏺|⎿)[[:space:]]*API Error:' <<<"$t" | tail -n 1 | cut -d: -f1)
  [ -n "$e" ] || return 1
  tail -n +$(( e + 1 )) <<<"$t" | grep -qE '^[[:space:]]*(⏺|❯)' && return 1
  return 0
}

# How long a session must sit waiting, or idle, before it is worth a wake. A hand
# between tool calls can read as not-working for an instant, and a wake for that
# would be noise. Overridable only so the test suite can drive it.
attn_dwell=${REEVE_ATTN_DWELL:-90}

# The clock the dwell is measured against. Overridable only so the test suite
# can hold time still while it backdates a reading and then asserts the exact
# boundary: without this, the gap between writing that reading and this process
# reading the real clock is enough wall time to cross a one-second edge on a
# loaded machine, which is a flake, not a bug in the dwell itself.
attn_now() { printf '%s' "${REEVE_ATTN_NOW:-$(date +%s)}"; }

# The idle latch, one file per errand, `<since> <lines> <mtime> <woke>`: when
# this silence was first seen stale, what the status file looked like then, as
# its line count and mtime, and whether the sentry has reported it. The wedged
# latch is the same machinery with a kind of its own, `wedged`, and one more
# word in its mark, the pane's fingerprint: `<since> <lines> <mtime> <print>
# <woke>`. Both are read and written by stale_latch and stale_write, so the rule
# about a steer and the rule about an atomic write hold for both by construction.
# The gone latch, `gone`, is the sentry's `stale:` line under the same machinery
# and the idle latch's mark: `<since> <lines> <mtime> <woke>`. `<kind>@<session>`
# is the same wake said by one `--all` watch over an errand not its own, kept
# apart so it never stands for the owner's: `<session>` is the watching one, empty
# for a watch that cannot name its session. An errand id holds no `@` and a
# session id no `/`, so neither can reach another errand's file.
stale_file() { # stale_file <id> [idle|wedged|gone][@<session>]
  case ${2:-idle} in
    wedged)   printf '%s/state/.wedged-%s\n' "$REEVE_HOME_D" "$1" ;;
    wedged@*) printf '%s/state/.wedged-%s@%s\n' "$REEVE_HOME_D" "$1" "${2#wedged@}" ;;
    gone)     printf '%s/state/.gone-%s\n' "$REEVE_HOME_D" "$1" ;;
    gone@*)   printf '%s/state/.gone-%s@%s\n' "$REEVE_HOME_D" "$1" "${2#gone@}" ;;
    idle@*)   printf '%s/state/.stale-%s@%s\n' "$REEVE_HOME_D" "$1" "${2#idle@}" ;;
    *)        printf '%s/state/.stale-%s\n' "$REEVE_HOME_D" "$1" ;;
  esac
}

# When bin/reeve-steer last delivered to an errand, on attn_now's clock. A watch
# pass that read the latch just before a steer cleared it can still write it
# back just after, carrying the old silence's `since` and `woke=yes`, and that
# late write would swallow the wake for the steered turn's death. Every latch a
# pass starts after the steer has a `since` at or past this time, so stale_latch
# takes one from before it as no latch at all. A steer cannot be in the future,
# so one dated past attn_now, a clock stepped back since, is ignored rather than
# holding every fresh latch back until the clock catches up.
steered_file() { printf '%s/state/.steered-%s\n' "$REEVE_HOME_D" "$1"; }

steered_get() { # steered_get <id>   prints the time, or nothing and rc 1
  local v
  v=$(cat "$(steered_file "$1")" 2>/dev/null | tr -d '[:space:]')
  case $v in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$v"
}

# Whole, through a temp file and a rename, as delivered_set and for its reason.
steered_set() { # steered_set <id> <time>
  local f tmp
  f=$(steered_file "$1"); tmp="$f.$$"
  printf '%s\n' "$2" 2>/dev/null > "$tmp" || { rm -f "$tmp" 2>/dev/null; return 1; }
  mv "$tmp" "$f" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
}

# stale_silence <id> <state> <attention> <target> <backend> <bin dir>
#
# Prints `<silent seconds> <error|quiet>` and returns 0 when the errand is silent
# past its threshold, prints nothing and returns 1 otherwise. The rule alone, no
# dwell and no latch: the sentry adds those, and the listing only reads what the
# sentry recorded, through stale_look.
#
# Reads only, and never acts: what to do with a stale hand is the reeve's
# decision, and a tool that tidied one away could destroy work that is only
# paused. The bin dir is the caller's, so a test that stubs reeve-backend beside
# its caller is honoured.
stale_silence() {
  local id=$1 st=$2 attn=$3 tgt=$4 bk=$5 bin=$6 quiet err age text kind
  [ "$st" = working ] || return 1
  [ "$attn" = settled ] || return 1
  [ -n "$tgt" ] || return 1
  # Each half on its own value: a bad hand-stale once switched the error path
  # off with it, although that path's own threshold was fine.
  quiet=$(stale_after hand-stale 7200) || quiet=''
  err=$(stale_after hand-stale-error 600) || err=''
  [ -n "$quiet$err" ] || return 1
  age=$(status_silence "$id") || return 1
  kind=''
  if [ -n "$err" ] && [ "$age" -ge "$err" ]; then
    text=$("$bin/reeve-backend" call capture "$tgt" 200 --backend "$bk" 2>/dev/null) || text=''
    if [ -n "$text" ] && turn_died_from_text "$text"; then kind=error; fi
  fi
  if [ -z "$kind" ]; then
    [ -n "$quiet" ] && [ "$age" -ge "$quiet" ] || return 1
    kind=quiet
  fi
  printf '%s %s\n' "$age" "$kind"
}

# The status file as the latch records it, `<lines> <mtime>`. An append changes
# both, so a hand that speaks again and then falls silent again is a new silence.
stale_mark() {
  local f; f=$(status_file "$1")
  printf '%s %s\n' "$(status_lines "$f")" "$(status_mtime "$f")"
}

# stale_latch <id> <mark> [idle|wedged|gone][@<session>]
#
# Prints `<since> <woke>` when the latch records the silence <mark> describes,
# returns 1 when there is no latch, it records an earlier one, or it started
# before the last steer (steered_file says why). Reads only, so the listing asks
# it too. The mark is everything between the first word and the last, so a kind
# whose mark carries more words needs nothing of its own here.
stale_latch() {
  local sf line since mark woke steered
  sf=$(stale_file "$1" "${3:-idle}"); [ -f "$sf" ] || return 1
  read -r line < "$sf" || return 1
  since=${line%% *}; woke=${line##* }; mark=${line#* }; mark=${mark% *}
  case $since in ''|*[!0-9]*) return 1 ;; esac
  [ "$mark" = "$2" ] || return 1
  if steered=$(steered_get "$1") && [ "$since" -lt "$steered" ] \
    && [ "$steered" -le "$(attn_now)" ]; then return 1; fi
  printf '%s %s\n' "$since" "${woke:-no}"
}

# stale_write <id> <since> <mark> <woke> [idle|wedged|gone][@<session>]
#
# The sentry's alone: it is the one clock, and the listing writes nothing. The
# dwell is the attention probe's own, for the reason it has one: a hand between
# tool calls can read `settled` for an instant, so the sentry's first stale
# reading only starts the clock, here, and a `working` reading deletes the file
# and so stops it. That deletion is also what lets a steer re-arm it: the reeve
# tells a dead turn to carry on, the hand works without writing a line, and dies
# again, and keyed off the status file alone that second death was never
# reported. `unknown` re-arms nothing, so a backend that blinks for one poll
# cannot buy a repeat. A steer through bin/reeve-steer deletes it too, since a
# watch is rarely polling while the steered turn runs, and records when, so a
# pass already under way cannot write the old silence back after it.
#
# Temp file then rename, as session_touch does: a write that truncates first
# leaves an empty file for an instant, and a reader that met it took the
# reported silence for a new one and woke a second time. Returns 1 when the
# write did not land, and the caller says so, because a latch that cannot be
# written is an idle wake that never comes, or one that comes every poll.
#
# The wedged latch, the optional fifth argument, is written the same way and by
# the same process, for the same reasons.
stale_write() {
  local sf; sf=$(stale_file "$1" "${5:-idle}")
  if { printf '%s %s %s\n' "$2" "$3" "$4" > "$sf.$$" && mv -f "$sf.$$" "$sf"; } 2>/dev/null; then
    return 0
  fi
  rm -f "$sf.$$" 2>/dev/null
  return 1
}

# stale_look <id> <state> <attention> <target> <backend> <bin dir>
#
# The listing's question. Prints `<silent seconds> <error|quiet> <idle|silent>`
# and returns 0 when the errand is silent past its threshold, prints nothing and
# returns 1 otherwise. `idle` only once the sentry's latch has held this silence
# for the dwell, which is the moment the sentry wakes for it, so the two never
# call one hand two things. Before that, `silent`: the silence is shown on the
# first look, without the word, so a hand dead for a day is visible on a fresh
# home or a read only one that no watch has ever latched.
#
# Writes nothing, in every listing form.
stale_look() {
  local sil latch
  sil=$(stale_silence "$@") || return 1
  if latch=$(stale_latch "$1" "$(stale_mark "$1")") \
     && [ $(( $(attn_now) - ${latch%% *} )) -ge "$attn_dwell" ]; then
    printf '%s idle\n' "$sil"
  else
    printf '%s silent\n' "$sil"
  fi
}

# stale_unseen <id> <state> <attention>
#
# The case stale_silence cannot judge and should not pass over in silence: a
# `working` hand silent past `hand-stale` whose attention reads `unknown`. That
# is every hand on a backend or harness that cannot tell idle from busy, where
# `settled` never comes and the check above can never fire, nor `working`, so
# the wedged check below cannot either. Prints the silence in seconds when that
# is the case, so the caller can say both checks are blind here rather than let
# it read as quiet.
stale_unseen() {
  local quiet age
  [ "$2" = working ] && [ "$3" = unknown ] || return 1
  quiet=$(stale_after hand-stale 7200) || return 1
  age=$(status_silence "$1") || return 1
  [ "$age" -ge "$quiet" ] || return 1
  printf '%s\n' "$age"
}

# --- wedging ----------------------------------------------------------------
# The case the idle rule cannot see, because it needs `settled`. A hand frozen
# inside one command, a test that hangs or a network call that never returns,
# keeps its session reading `working` for as long as it is frozen, so it read as
# progress forever and nothing ever woke the reeve for it. Silence alone cannot
# judge it either: one hand legitimately thought for forty minutes in a single
# turn, and a timeout on the status file alone would cry wolf at every long one.
#
# So the screen is the second witness. A hand that is getting on with it grows
# its transcript; a wedged one's transcript stands still while only its chrome
# moves. WEDGED is all of:
#
#   reported state is `working`    as for staleness, and for the same reasons
#   attention is `working`         the turn is still running: exactly the half
#                                  the idle rule leaves alone
#   silent past `hand-wedged`      seconds since the status file last changed,
#                                  default two hours, the idle rule's default
#   the screen unchanged as long   pane_print the same for that whole span, which
#                                  the sentry measures in the wedged latch: its
#                                  `since` is when it first saw this print over
#                                  this status file, and any change restarts it
#
# Reported once per silence and never acted on, as idle is. A pane that cannot
# be read, or a backend that cannot capture at all, cannot be judged, so it
# never wakes on one: the sentry says so on stderr instead. A threshold of 0
# turns the check off; one that is not a whole number turns it off too, and
# stale_config_warn says so.
#
# One known cost of reading the screen and not the model: a single thinking
# block that runs past the whole window with nothing new on screen but its timer
# reads as wedged. Three times the longest turn seen so far, and only an alarm.

# pane_print <captured text>
#
# A fingerprint of what the hand has put on its screen, with the chrome that
# moves on its own taken out, because chrome that ticks would hide every wedge.
# Shaped on claude's pane, where the spinner glyph turns and its verb can change,
# the turn's timer and token counter tick, a pending tool's bullet blinks, and the
# statusline under the composer redraws, and none of that is the hand doing
# anything. In order:
#
#   blank lines and trailing blanks go, everywhere: a tip or a hint line comes
#     and goes and moves everything under it
#   the composer and everything under it go: from its top rule, a run of `─`
#     or the box's `╭` with the prompt's `>` on the line under it, the last such
#     pair on the screen, to the end. However tall the panel under the composer
#     grows, the pair is still found. Only a whole composer counts: both rules
#     at the left edge, and the next rule under the prompt is its bottom border,
#     `─` or the box's `╰`, at the left edge too. A composer quoted in the
#     transcript is indented under its tool, so it is never taken for the real
#     one, and what follows it is never thrown away. With no such pair, from
#     the first rule line among the bottom fifteen
#   from twelve lines above the last spinner or interrupt hint line down to the
#     end, or in the bottom twelve lines when there is neither, a running turn's
#     chrome: a spinner line (a glyph, then a verb up to its ellipsis, then
#     nothing or its parenthesis), the tip hung under it, and any line carrying
#     the interrupt hint go whole, then every number with the unit letters
#     stuck to it, so `1m 3s` and `2h 0m 2s` read alike, every spinner or bullet
#     glyph, and every space, since what they leave is spacing too. Anchored at
#     the spinner and not at the bottom, because claude draws its todo list
#     under the spinner, and a long one would push the running tool's own
#     timers up out of a window counted from below. The verb may be several
#     words, since claude takes any string in its `spinnerVerbs` setting, and
#     current claude draws no interrupt hint to anchor on instead
#
# Checked against a real claude pane mid tool call: two captures forty seconds
# apart differed in the tool's elapsed time, its output's elapsed time and the
# spinner's glyph, timer and token count, and printed the same. A few seconds
# into a call claude adds a background hint under the command once, which is
# one restart of the clock and not a moving one.
#
# Above that window nothing is touched, so a digit that changes in the
# transcript is a change. A transcript that grows scrolls the whole capture, so
# a hand getting on with it never prints the same twice. Inside it a change that
# is only digits is not, so a running tool whose only news is its line count
# reads as still: what counts is anything new above the running tool's line.
#
# Glyphs as alternations and never as bracket expressions: an awk that reads
# bytes takes `[✢✳]` as a set of single bytes, several of them lead bytes that
# box drawing shares, and would eat pieces of other characters.
pane_print() {
  printf '%s\n' "$1" | awk '
    BEGIN {
      g = "(·|✢|✳|✶|✻|✽|\\*|∗|⏺|●|•|◦|⠋|⠙|⠹|⠸|⠼|⠴|⠦|⠧|⠇|⠏)"
      spin = "^[ \t]*" g "[ \t]+[^ \t(][^(]*(…|\\.\\.\\.)([ \t]+\\(.*)?$"
      rule = "^[ \t]*(╭|─|━|═)(─|━|═)(─|━|═)"
      edge = "^(╭|─|━|═)(─|━|═)(─|━|═)"
      foot = "^(╰|─|━|═)(─|━|═)(─|━|═)"
      prompt = "^[ \t]*(│[ \t]*)?(>|❯)"
      tip = "^[ \t]*⎿[ \t]+Tip:"
    }
    { sub(/\r$/, ""); sub(/[ \t]+$/, ""); if ($0 != "") L[++n] = $0 }
    END {
      cut = n + 1
      shut = 0
      for (i = n; i > 1; i--) {
        if (L[i - 1] ~ edge && L[i] ~ prompt && shut) { cut = i - 1; break }
        if (L[i] ~ foot) shut = 1; else if (L[i] ~ rule) shut = 0
      }
      if (cut > n) for (i = n; i > 0 && i > n - 15; i--) if (L[i] ~ rule) cut = i
      n = cut - 1
      top = n
      for (i = n; i > 0; i--) if (L[i] ~ spin || L[i] ~ /esc to interrupt/) { top = i; break }
      top -= 12
      for (i = 1; i <= n; i++) {
        s = L[i]
        if (i > top) {
          if (s ~ spin || s ~ /esc to interrupt/ || s ~ tip) continue
          gsub(/[0-9]+[A-Za-z]*/, "", s); gsub(g, "", s); gsub(/[ \t]+/, "", s)
        }
        print s
      }
    }' | cksum | awk '{ print $1 "-" $2 }'
}

# The status file and the screen as the wedged latch records them,
# `<lines> <mtime> <print>`: a line written or a screen that moved is a new
# silence, which is what re-arms the alarm.
wedge_mark() { printf '%s %s\n' "$(stale_mark "$1")" "$2"; }

# wedge_probe <id> <state> <attention> <target> <backend> <bin dir>
#
# Prints `<silent seconds> <print>` and returns 0 for a hand the rule applies to.
# Returns 1, printing nothing, for one it does not: not `working` in both senses,
# no session, or the check is off. Returns 2, printing only the silence, when the
# pane could not be read, so the caller can say the check is blind there rather
# than let it read as fine. An empty capture is a failed one: a hand's pane is
# never empty.
#
# The sentry asks this of a working hand every poll, from the first second of its
# silence and not from the threshold, because the screen has to be seen unchanged
# across the whole window and only a look taken at its start can say so. Reads
# only, like stale_silence, and the bin dir is the caller's for the same reason.
wedge_probe() {
  local id=$1 st=$2 attn=$3 tgt=$4 bk=$5 bin=$6 age text
  [ "$st" = working ] && [ "$attn" = working ] && [ -n "$tgt" ] || return 1
  stale_after hand-wedged 7200 >/dev/null || return 1
  age=$(status_silence "$id") || return 1
  text=$("$bin/reeve-backend" call capture "$tgt" 200 --backend "$bk" 2>/dev/null) || text=''
  [ -n "$text" ] || { printf '%s\n' "$age"; return 2; }
  printf '%s %s\n' "$age" "$(pane_print "$text")"
}

# wedge_due <silent seconds> <since>
#
# True once both witnesses have held still for `hand-wedged`: the status file,
# by its silence, and the screen, by the latch's `since` on attn_now's clock. The
# one test both the wake and the listing apply, so they turn on together.
wedge_due() {
  local w; w=$(stale_after hand-wedged 7200) || return 1
  [ "$1" -ge "$w" ] && [ $(( $(attn_now) - $2 )) -ge "$w" ]
}

# wedge_look <id> <state> <attention> <target> <backend> <bin dir>
#
# The listing's question. Prints `<silent seconds> <unchanged seconds>` and
# returns 0 when the sentry's latch has held this screen over this silence for
# the whole window, which is the moment the sentry wakes for it. Returns 1
# otherwise. A working hand is shown as nothing but working before that, since a
# long turn is not news. The screen is read again here and never taken from the
# latch: the sentry may not have looked for an hour, and a hand that moved since
# is not wedged whatever the latch last saw. Only read once the cheap tests have
# passed, so a listing captures nothing for a hand inside its window.
#
# Writes nothing, in every listing form.
wedge_look() {
  local w age probe latch since
  [ "$2" = working ] && [ "$3" = working ] || return 1
  w=$(stale_after hand-wedged 7200) || return 1
  [ -f "$(stale_file "$1" wedged)" ] || return 1
  age=$(status_silence "$1") || return 1
  [ "$age" -ge "$w" ] || return 1
  probe=$(wedge_probe "$@") || return 1
  latch=$(stale_latch "$1" "$(wedge_mark "$1" "${probe#* }")" wedged) || return 1
  since=${latch% *}
  wedge_due "${probe%% *}" "$since" || return 1
  printf '%s %s\n' "${probe%% *}" $(( $(attn_now) - since ))
}

# How long, for a human. The long form for a reason line, the short one for a
# table cell that has sixteen characters to hold the whole process state:
# `alive/silent ` leaves it three, so the short form never prints a fourth.
# Weeks past ninety nine days, years past ninety nine weeks, and a status file
# cannot be older than the epoch, so three is the most it can ever need.
silence_say() {
  local s=${1:-0}
  if   [ "$s" -lt 60 ];     then printf '%ss\n' "$s"
  elif [ "$s" -lt 3600 ];   then printf '%sm\n' $(( s / 60 ))
  elif [ "$s" -lt 172800 ]; then printf '%sh %sm\n' $(( s / 3600 )) $(( s % 3600 / 60 ))
  else printf '%sd %sh\n' $(( s / 86400 )) $(( s % 86400 / 3600 )); fi
}
silence_short() {
  local s=${1:-0}
  if   [ "$s" -lt 3600 ];   then printf '%sm\n' $(( s / 60 ))
  elif [ "$s" -lt 172800 ]; then printf '%sh\n' $(( s / 3600 ))
  elif [ "$s" -lt 8640000 ]; then printf '%sd\n' $(( s / 86400 ))
  elif [ "$s" -lt 60480000 ]; then printf '%sw\n' $(( s / 604800 ))
  else printf '%sy\n' $(( s / 31536000 )); fi
}

# --- offices ---------------------------------------------------------------
# Single owner of "what offices exist". The directory also holds a README and a
# settings.json per office, so a bare `ls` lists things that are not offices.

office_names() {
  ls "$REEVE_ROOT_D/offices"/*.md 2>/dev/null | while read -r f; do
    n=$(basename "$f" .md)
    [ "$n" = README ] && continue
    printf '%s\n' "$n"
  done
}

# office_canon <office> [<var>]   the office's current name, printed, or into
# <var> with no subshell (the listing calls it for every errand). The mason was
# the artificer until 2026-10, and errands sent out before then still record
# office=artificer, so every reader of a record or of --office goes through
# here. Only the name moved: their copies keep their artificer-<id> paths.
office_canon() {
  local o=$1
  [ "$o" = artificer ] && o=mason
  if [ -n "${2:-}" ]; then printf -v "$2" '%s' "$o"; else printf '%s\n' "$o"; fi
}

# --- the office default tier ------------------------------------------------
# What an office spends when the dispatch names nothing. Declared as one table
# row per office under "## The default tier" in offices/README.md, and read from
# there rather than described there.
#
# Why that file, and not either of the two an office already owns:
#   offices/<office>.settings.json is a claude permissions document, copied
#     verbatim into the errand directory for the harness to enforce. A harness
#     agnostic tier in a harness specific file would be shipped to every hand
#     and read by nothing.
#   offices/<office>.md is inlined verbatim into every brief, so anything
#     declared there becomes text the hand reads as instruction. The tier is the
#     reeve's spending decision about a hand, not part of the hand's role.
# offices/README.md is already where an office is described, so the table a
# human reads and the table dispatch parses are one table. Same reasoning as
# manors.md above: two representations of one registry drift, and then neither
# is true.
#
# An empty cell is written `(none)`, which means unset: today's behaviour, the
# harness deciding. Never a guess at what the harness would have chosen.

office_tier() {
  # office_tier <office> <model|effort>   prints the value, or nothing
  local office=$1 axis=$2 f val
  case $axis in model|effort) ;; *) die "office_tier: unknown axis '$axis'" ;; esac
  f="$REEVE_ROOT_D/offices/README.md"
  [ -f "$f" ] || return 0
  # One awk, no pipeline: `sed | grep -m1` would close the pipe on the first
  # match, and under pipefail that reads as a failed lookup rather than a found
  # row. The section guard is what keeps an office name in the first column of
  # some other table in this file from becoming a declaration by accident.
  val=$(awk -F'|' -v office="$office" -v a="$axis" '
    /^## / { insec = ($0 ~ /^## The default tier/) }
    insec && !found && $0 ~ "^\\|[ \t]*" office "[ \t]*\\|" {
      v = (a == "model") ? $3 : $4
      gsub(/`/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v)
      print v; found = 1
    }' "$f")
  case $val in ''|'(none)'|'-') return 0 ;; esac
  # The value is substituted into a harness flag and lands unquoted on a command
  # line, so a cell that is not one plain token is a documentation error worth
  # refusing over, not something to pass through and find out about at launch.
  case $val in *[!a-zA-Z0-9._-]*) die "office '$office' declares an unusable default $axis '$val' in $f" ;; esac
  printf '%s\n' "$val"
}

tier_say() {
  # tier_say <value> <origin> [note]   one phrase, for anything that prints a
  # tier. Single owner of the wording so dispatch and status never disagree
  # about what "harness" means: no value, because the household never learns
  # what the harness picked.
  local val=${1:-} from=${2:-harness} note=${3:-}
  if [ -z "$val" ]; then printf 'harness default\n'
  elif [ -n "$note" ]; then printf '%s (%s, %s)\n' "$val" "$from" "$note"
  else printf '%s (%s)\n' "$val" "$from"; fi
}

tier_resolve() {
  # tier_resolve <office> <model|effort> [flag-value]   prints <value>|<origin>
  #
  # Precedence, highest first: the flag the reeve passed, the office default,
  # then the harness. Each axis resolves alone, so an office may default effort
  # without pinning a model. Origin travels with the value because "this errand
  # ran cheap" and "who decided that" are two different questions, and the
  # second one is the one a reeve asks later.
  local office=$1 axis=$2 flag=${3:-} val
  if [ -n "$flag" ]; then printf '%s|flag\n' "$flag"; return 0; fi
  val=$(office_tier "$office" "$axis") || return 1
  if [ -n "$val" ]; then printf '%s|office\n' "$val"; else printf '|harness\n'; fi
}

# --- holdings registry -----------------------------------------------------
# manors.md is one file that both a human and a script can read. Each holding is
# one line in a fixed field order so `holding_field` can pull a value out
# without a parser, while the prose around it stays readable to the reeve.
#
#   - holding: portfolio | manor: portfolio | path: /abs/path | instructions: AGENT.md | base: main | setup: pnpm install | test: pnpm test
#
# `setup` is optional and runs once in a fresh worktree before the hand starts.
# `test` is passed through to the brief so a hand knows how to validate itself.
# `fresh-clone: yes` is optional, appended last, and makes every brief for the
# holding ask for that test run again in a fresh clone with an empty home.
#
# One file, not a markdown copy plus a machine index, because two
# representations of the same registry drift and then nobody knows which is true.

manors_file() { printf '%s/manors.md\n' "$REEVE_HOME_D"; }

holding_line() {
  local name=$1 f
  f=$(manors_file)
  [ -f "$f" ] || return 1
  grep -m1 "^[[:space:]]*-[[:space:]]*holding:[[:space:]]*${name}[[:space:]]*|" "$f" 2>/dev/null
}

holding_field() {
  # holding_field <holding> <field> [fallback]
  local line field=$2 val
  line=$(holding_line "$1") || { printf '%s\n' "${3:-}"; return 1; }
  val=$(printf '%s' "$line" | tr '|' '\n' \
        | sed -n "s/^[[:space:]]*${field}:[[:space:]]*//p" | head -1 \
        | sed -e 's/[[:space:]]*$//')
  if [ -n "$val" ]; then printf '%s\n' "$val"; else printf '%s\n' "${3:-}"; fi
}

holding_names() {
  local f; f=$(manors_file); [ -f "$f" ] || return 0
  sed -n 's/^[[:space:]]*-[[:space:]]*holding:[[:space:]]*\([^ |]*\).*/\1/p' "$f"
}

# Every holding registered under one manor. A manor is one project that may span
# several repositories, and the registry has carried a manor: field per holding
# from the start, so this reads a grouping that is already recorded rather than
# inventing one.
#
# What it is for: a hand can reach its own worktree and one granted directory,
# and nothing else. A scout sent to find out why the web app mishandles a
# response from the API cannot open the API repository at all, and because it
# stalls inside a tool call it never reports `blocked:` either. Its last line
# stays `working:` and the watch reads it as healthy.
manor_holdings() { # manor_holdings <manor>
  local f m=$1; f=$(manors_file); [ -f "$f" ] || return 0
  [ -n "$m" ] || return 0
  # Field order in a holding line is fixed, so the manor is matched as a whole
  # field between its delimiters. Matching it loosely would make manor `web`
  # collect every holding of manor `web-admin`.
  #
  # The name is escaped first. It comes straight from `--manor` on
  # reeve-survey --register, so it is liege-supplied text and not a pattern: an
  # unescaped `/` closes the s/// command and sed fails, silently here because
  # the caller drops stderr, so the hand simply gets no siblings at all.
  local esc; esc=$(printf '%s' "$m" | sed 's/[][\\.*^$/&]/\\&/g')
  sed -n "s/^[[:space:]]*-[[:space:]]*holding:[[:space:]]*\([^ |]*\)[[:space:]]*|[[:space:]]*manor:[[:space:]]*$esc[[:space:]]*|.*/\1/p" "$f"
}

resolve_holding_path() {
  # Accept a registered holding name, an absolute path, or a path relative to
  # the current directory. Always returns a real git toplevel, or fails loudly:
  # guessing a repo path is how a hand ends up editing the wrong project.
  local want=$1 p
  p=$(holding_field "$want" path '') || p=''
  if [ -z "$p" ]; then
    case $want in
      /*) p=$want ;;
      *)  if [ -d "$want" ]; then p=$(cd "$want" && pwd); fi ;;
    esac
  fi
  [ -n "$p" ] || return 1
  [ -d "$p" ] || return 1
  git -C "$p" rev-parse --show-toplevel 2>/dev/null
}

# --- locking ----------------------------------------------------------------
# mkdir is atomic on every filesystem we care about. A stale lock names the pid
# that holds it so a human can judge it; we never break one automatically,
# except where the caller passes <stale seconds>: a lock that guards nothing but
# presentation (names, groups), whose holder is dead and which is older than
# that. A crash mid-call left one forever, and every later reeve went unnamed.
# Moved aside before removal, so two waiters breaking it at once break it once.

lock_acquire() {
  local name=$1 timeout=${2:-30} brk=${3:-} d elapsed=0 age
  d="$REEVE_HOME_D/state/.lock-$name"
  mkdir -p "$REEVE_HOME_D/state"
  case $brk in *[!0-9]*) brk='' ;; esac
  while ! mkdir "$d" 2>/dev/null; do
    if [ -n "$brk" ] && [ -f "$d/pid" ] && ! kill -0 "$(cat "$d/pid" 2>/dev/null)" 2>/dev/null; then
      age=$(file_mtime "$d" || echo '')
      age=$(printf '%s' "$age" | tr -dc '0-9')
      if [ -n "$age" ] && [ $(( $(date +%s) - age )) -ge "$brk" ] \
         && mv "$d" "$d.stale.$$" 2>/dev/null; then
        warn "broke stale lock $name held by dead pid $(cat "$d.stale.$$/pid" 2>/dev/null)"
        rm -rf "$d.stale.$$"
        continue
      fi
    fi
    # A caller that passed a stale age has it broken above once old enough, so
    # it is told that, never to remove by hand what clears by itself.
    if [ -f "$d/pid" ] && ! kill -0 "$(cat "$d/pid" 2>/dev/null)" 2>/dev/null; then
      if [ -n "$brk" ]; then
        warn "stale lock $name held by dead pid $(cat "$d/pid" 2>/dev/null), broken once it is ${brk}s old"
      else
        warn "stale lock $name held by dead pid $(cat "$d/pid" 2>/dev/null), not breaking it automatically"
        warn "remove it by hand if you are sure: rm -rf $d"
      fi
    fi
    elapsed=$((elapsed + 1))
    [ "$elapsed" -lt "$timeout" ] || die "could not acquire lock '$name' after ${timeout}s"
    sleep 1
  done
  printf '%s\n' "$$" > "$d/pid"
  printf '%s\n' "$d"
}

lock_release() { [ -n "${1:-}" ] && rm -rf "$1"; }

# --- home -------------------------------------------------------------------

home_ensure() {
  local h=$REEVE_HOME_D
  mkdir -p "$h/errands" "$h/state" "$h/state/sessions" "$h/config" "$h/manors"
  [ -f "$h/archive.md" ] || printf '%s\n\n%s\n' "# Archive" \
    "Retired knowledge. Append only, never loaded into context, never deleted." > "$h/archive.md"
  printf '%s\n' "$h"
}

config_get() {
  local key=$1 fallback=${2:-} f
  f=$(config_file "$key")
  if [ -f "$f" ]; then
    tr -d '[:space:]' < "$f"
    printf '\n'
  else
    printf '%s\n' "$fallback"
  fi
}

# proven_delete_granted -> 0 when this machine records the liege's standing
# proven-delete grant (AGENTS.md, hard rule 3) as the file config/proven-delete.
# Its presence is the grant, its content free text for the liege. liege.md says
# the same in words; this is how code reads it, so a machine without the file,
# a fresh one included, never deletes a branch on a patch-equivalence proof.
proven_delete_granted() { [ -f "$(config_file proven-delete)" ]; }

# proven_delete_also_names -> every `also: <branch>` line of the grant, as
# written, one name per line: the further long-lived branches the liege extended
# the grant to, such as dev, for work carried there under new commit ids. Only
# the names; proven_delete_also decides which of them count for a repository.
proven_delete_also_names() {
  proven_delete_granted || return 0
  sed -n 's/^[[:space:]]*also:[[:space:]]*\([^[:space:]]\{1,\}\)[[:space:]]*$/\1/p' \
    "$(config_file proven-delete)" 2>/dev/null
}

# proven_delete_also_long <name> -> 0 when an also: line may name it at all:
# one of main, master, dev or develop, the long-lived names. Anything else, a
# release branch or the liege's own, is ignored wherever it exists, so the
# grant never deletes work whose only copy sits on a branch the liege may throw
# away.
proven_delete_also_long() {
  case " main master dev develop " in *" $1 "*) return 0 ;; esac
  return 1
}

# proven_delete_also <repo> [<holding>] -> the also: branches the proof asks in
# that repository besides its default, one per line: each also: name that is
# also in long_lived_branches (one of main, master, dev or develop, existing as
# refs/heads/<name>, named by no errand record of the repository as its
# branch=), and is not the default, asked anyway. Anything else is ignored, so
# a marker naming the liege's branch, an errand's, or one that is not there,
# widens nothing. Nothing without the grant.
proven_delete_also() {
  local n d ll='' seen=''
  d=$(holding_default "${2:-}")
  while IFS= read -r n; do
    [ -n "$n" ] && proven_delete_also_long "$n" || continue
    case " $d $seen " in *" $n "*) continue ;; esac
    seen="$seen $n"
    [ -n "$ll" ] || ll=$(long_lived_branches "$1" "${2:-}")
    lines_has "$n" "$ll" && printf '%s\n' "$n"
  done <<PDA_EOF
$(proven_delete_also_names)
PDA_EOF
  return 0
}

# --- the household browser --------------------------------------------------
# A hand that changes or reviews something visible checks the result itself, in
# a browser the household owns: one MCP server, chrome-devtools-mcp at a pinned
# version. It never sees the liege's profile, cookies or tabs. Two modes, read
# from config/browser-mode, offices/README.md has the whole policy:
#
#   shared    one headless Chrome the household starts and owns, on a fixed
#             loopback port and a profile under state/browser/, and every hand's
#             server attaches to it with --browserUrl. The default on macOS:
#             each fresh Chrome launch there restarts the Dock (measured, 10
#             launches, 10 restarts; 10 pages in one Chrome, 1), so launching one
#             per hand made the Dock blink every few seconds while hands worked.
#   isolated  each hand's server launches its own Chrome, headless, on a
#             throwaway profile (--isolated). The default elsewhere, and the
#             fallback when the shared browser cannot be started.
#
# Either way it attaches only to the household's own Chrome, proven by its
# profile (browser_shared_alive), never to 9222 or any browser a person runs.
#
# An office opts in by allowing `mcp__<BROWSER_SERVER>` in its own settings
# file, which is the single owner of what a hand may do, so reeve-dispatch reads
# the opt in from there rather than from a second list.
BROWSER_SERVER=reeve-browser
BROWSER_PACKAGE=chrome-devtools-mcp@1.10.1

# browser_wanted <office>   true when the office's settings allow the browser
browser_wanted() {
  grep -qF "\"mcp__$BROWSER_SERVER\"" "$REEVE_ROOT_D/offices/$1.settings.json" 2>/dev/null
}

# browser_candidates   the default browsers, in the order browser_check tries
# them, one executable path a line: Microsoft Edge Dev, Microsoft Edge, Google
# Chrome. On macOS each in /Applications, then ~/Applications; on Linux at the
# vendors' own /opt paths. Other tools may read config/browser-chrome.
# REEVE_BROWSER_ROOT prefixes the system locations, for tests only.
BROWSER_DEFAULTS='Microsoft Edge Dev|Microsoft Edge|Google Chrome'
browser_candidates() {
  local r=${REEVE_BROWSER_ROOT:-} n d IFS
  case $(uname -s) in
    Darwin)
      IFS='|'
      for n in $BROWSER_DEFAULTS; do
        for d in "$r/Applications" "${HOME:-/nonexistent}/Applications"; do
          printf '%s/%s.app/Contents/MacOS/%s\n' "$d" "$n" "$n"
        done
      done ;;
    Linux)
      printf '%s\n' "$r/opt/microsoft/msedge-dev/msedge" "$r/opt/microsoft/msedge/msedge" \
        "$r/opt/google/chrome/chrome" ;;
    *) return 1 ;;
  esac
}

# browser_default   the first default browser present, or why there is none
# (returns 1): the paths it tried, or the platform with no default.
browser_default() {
  local c tried=''
  if ! tried=$(browser_candidates); then
    printf 'no default browser locations on %s, so pick one: reeve-browser choose <path>\n' "$(uname -s)"
    return 1
  fi
  while IFS= read -r c; do
    [ -f "$c" ] && [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
  done <<EOF
$tried
EOF
  printf 'no Edge Dev, Edge or Chrome found; tried %s. install one, or pick another Chromium browser: reeve-browser choose <name|path>\n' \
    "$(printf '%s\n' "$tried" | sed 's/$/,/' | tr '\n' ' ' | sed 's/, *$//')"
  return 1
}

# browser_check   prints the Chrome the server will launch and returns 0, or
# prints why there is no household browser on this machine and returns 1.
#
# config/browser-chrome, written by `reeve-browser choose`, names the browser:
# one line, any Chrome or Chromium executable, read whole rather than through
# config_get, which strips the spaces a macOS app path is full of. It is the
# household's one record of the liege's pick, and other tools may read it, so it
# only ever holds an absolute executable path, and only while a browser is
# picked. Without it, none when the liege chose no household browser
# (browser_none_chosen), else the first of browser_candidates present. Any
# Chromium build works, a person's own browser included: the household's
# instance is headless, on a profile of its own, and never attaches to a running
# one. Chrome for Testing stays a valid option, not the recommendation. The
# pick itself is browser_pick's; this adds the node the server needs.
browser_check() {
  local v major minor
  command -v node >/dev/null 2>&1 || { printf 'node is not on PATH\n'; return 1; }
  command -v npx  >/dev/null 2>&1 || { printf 'npx is not on PATH\n'; return 1; }
  v=$(node --version 2>/dev/null); v=${v#v}
  major=${v%%.*}; minor=${v#*.}; minor=${minor%%.*}
  case "$major.$minor" in
    *[!0-9.]*|.*|*.) printf 'node --version printed %s, which is not a version\n' "${v:-nothing}"
                     return 1 ;;
  esac
  # The package's own engines field: ^20.19.0 || ^22.12.0 || >=23.
  if ! { [ "$major" -ge 23 ] || { [ "$major" -eq 22 ] && [ "$minor" -ge 12 ]; } \
         || { [ "$major" -eq 20 ] && [ "$minor" -ge 19 ]; }; }; then
    printf 'node %s is too old for %s, which needs 20.19, 22.12, or 23 and later\n' \
      "$v" "$BROWSER_PACKAGE"
    return 1
  fi
  browser_pick
}

# browser_pick   the browser the liege's pick names (browser_check, without the
# node check): config/browser-chrome, else none by choice, else the first
# default present. Prints it and returns 0, or why not and returns 1. The tend
# restarts on it too, so a crash restart and a dispatch start the same browser.
browser_pick() {
  local chrome f
  f=$(config_file browser-chrome)
  if [ -f "$f" ]; then
    chrome=$(sed -n '1{s/^[[:space:]]*//;s/[[:space:]]*$//;p;}' "$f")
    if [ -z "$chrome" ] || [ ! -f "$chrome" ] || [ ! -x "$chrome" ]; then
      printf 'config/browser-chrome names %s, which is not an executable file\n' \
        "${chrome:-nothing}"
      return 1
    fi
  elif browser_none_chosen; then
    printf 'by choice, config/browser-choice says none; reeve-browser choose <name|path> picks one\n'
    return 1
  else
    chrome=$(browser_default) || { printf '%s\n' "$chrome"; return 1; }
  fi
  printf '%s\n' "$chrome"
}

# browser_none_chosen   0 when the liege chose no household browser:
# `reeve-browser choose default` on a machine with no default to keep writes
# `none` into config/browser-choice, a marker of its own so config/browser-chrome
# never holds anything but a path. A later pick of a browser removes it.
browser_none_chosen() { [ "$(config_get browser-choice '')" = none ]; }

# browser_app_name <executable>   the app a person knows it by: the X of a
# macOS .../X.app/Contents/MacOS/..., else the executable's own name.
browser_app_name() {
  case $1 in
    */*.app/Contents/MacOS/*) local a=${1%%.app/Contents/MacOS/*}; printf '%s\n' "${a##*/}" ;;
    *) printf '%s\n' "${1##*/}" ;;
  esac
}

# browser_not_chromium <name|path>   0 for a browser known not to be Chromium,
# which chrome-devtools-mcp cannot drive: Safari and Firefox, by any spelling.
browser_not_chromium() {
  case $(printf '%s' "$1" | tr '[:upper:]' '[:lower:]') in
    *safari*|*firefox*) return 0 ;;
  esac
  return 1
}

# browser_resolve <name|path>   the executable a pick names, or why not (rc 1).
# A path (holding a /) is taken as is, save a .app bundle's, which names its
# Contents/MacOS/<bundle name>. A name is an app: a few short names
# first (edge, edge dev, chrome, brave, chromium), then on macOS <name>.app in
# /Applications or ~/Applications, on Linux the vendor path or PATH.
browser_resolve() {
  local want=$1 n r=${REEVE_BROWSER_ROOT:-} d c
  case $want in
    */*.app|*/*.app/|*.app/)
         n=${want%/}; n=${n%.app}; c="${want%/}/Contents/MacOS/${n##*/}"
         if [ -f "$c" ] && [ -x "$c" ]; then printf '%s\n' "$c"; return 0; fi
         printf '%s has no executable at Contents/MacOS/%s\n' "$want" "${n##*/}"; return 1 ;;
    */*) if [ -f "$want" ] && [ -x "$want" ]; then printf '%s\n' "$want"; return 0; fi
         printf '%s is not an executable file\n' "$want"; return 1 ;;
  esac
  n=${want%.app}
  case $(uname -s) in
    Darwin)
      case $(printf '%s' "$n" | tr '[:upper:]' '[:lower:]') in
        edge)               n='Microsoft Edge' ;;
        'edge dev'|edge-dev) n='Microsoft Edge Dev' ;;
        chrome)             n='Google Chrome' ;;
        brave)              n='Brave Browser' ;;
        chromium)           n='Chromium' ;;
      esac
      for d in "$r/Applications" "${HOME:-/nonexistent}/Applications"; do
        c="$d/$n.app/Contents/MacOS/$n"
        [ -f "$c" ] && [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
      done
      printf 'no %s.app with an executable in /Applications or ~/Applications\n' "$n"
      return 1 ;;
    Linux)
      case $(printf '%s' "$n" | tr '[:upper:]' '[:lower:]') in
        edge|'microsoft edge')                c="$r/opt/microsoft/msedge/msedge" ;;
        'edge dev'|edge-dev|'microsoft edge dev') c="$r/opt/microsoft/msedge-dev/msedge" ;;
        chrome|'google chrome')               c="$r/opt/google/chrome/chrome" ;;
        *) c=$(command -v "$(printf '%s' "$n" | tr '[:upper:] ' '[:lower:]-')" 2>/dev/null) || c='' ;;
      esac
      [ -n "$c" ] && [ -f "$c" ] && [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
      printf 'no executable found for %s\n' "$n"
      return 1 ;;
    *) printf 'no app names to resolve on %s, so pick by path\n' "$(uname -s)"; return 1 ;;
  esac
}

# --- one-time setup ------------------------------------------------------------
# What a fresh machine still has to settle with the liege, once. Each item is a
# word in SETUP_ITEMS with a setup_done_<item> test and a setup_how_<item> line
# saying how to settle it; a later one-time item joins by adding all three.
# setup_pending prints the unsettled ones, one a line: reeve-doctor, a
# reeve-status listing and the session-start context say so (setup_line), and
# the contract has the reeve carry a "Complete setup" item in Waiting on you
# until it is empty.
SETUP_ITEMS='browser'
setup_done_browser() { [ -f "$(config_file browser-chrome)" ] || browser_none_chosen; }
setup_how_browser() {
  local d
  if d=$(browser_default 2>/dev/null); then
    printf 'ask the liege which browser to use, then reeve-browser choose <name|path>, or choose default to keep %s\n' \
      "$(browser_app_name "$d")"
  else
    printf 'ask the liege which browser to use, then reeve-browser choose <name|path>, or choose default for no browser for workers (none detected: hands report not visually verified)\n'
  fi
}
setup_pending() {
  local i
  for i in $SETUP_ITEMS; do "setup_done_$i" || printf '%s\n' "$i"; done
}

# setup_line   the machine's one-time setup still owed (setup_pending), as the
# reeve must carry it, or nothing when it is all settled.
setup_line() {
  local p i how=''
  p=$(setup_pending | tr '\n' ' '); p=${p% }
  [ -n "$p" ] || return 0
  for i in $p; do how="$how $i: $("setup_how_$i")."; done
  printf '%s\n' "Setup incomplete: $p. Every reply carries a Complete setup item in Waiting on you, under General:, until it is settled.$how"
}

# browser_config_write <dest> <chrome>   the MCP configuration a hand is
# launched with, in claude's --mcp-config shape: one server and nothing else.
# Generated per errand rather than shipped as a file because the Chrome path is
# the machine's, and written into the errand directory like settings.json, so a
# later change here never alters what a hand already out may do.
#
#   --prefer-offline         npm's flag, read by npx: a cached package starts at
#                            once. Without it npx asks the registry on every
#                            launch, and with the network down that was 70
#                            seconds or more before the server started, likely
#                            past a harness's MCP startup wait. A flag over an env
#                            block, so it holds however a harness hands the
#                            server its environment.
#   --isolated               its own temporary profile, deleted when it closes
#   --headless               no window on the liege's screen
#   --executablePath         the Chrome browser_check found, never a guess
#   --browserUrl             shared mode instead of the three above: attach to
#                            the household's Chrome, which browser_shared_ensure
#                            started and proved its own, and launch nothing
#   --no-usage-statistics    nothing about the errand is reported to Google
#   --no-performance-crux    nor the URLs of the pages it traces
#
# browser_config_write <dest> <chrome> [<browserUrl>]   with a url, the shared
# form; without, the isolated one.
browser_config_write() {
  local dest=$1 chrome how
  chrome=$(printf '%s' "$2" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
  if [ -n "${3:-}" ]; then
    how="\"--browserUrl\", \"$3\","
  else
    how="\"--isolated\", \"--headless\",
               \"--executablePath\", \"$chrome\","
  fi
  cat > "$dest" <<JSON
{
  "mcpServers": {
    "$BROWSER_SERVER": {
      "command": "npx",
      "args": ["--prefer-offline", "-y", "$BROWSER_PACKAGE", $how
               "--no-usage-statistics", "--no-performance-crux"]
    }
  }
}
JSON
}

# browser_mode   prints shared or isolated, from config/browser-mode, else
# shared on macOS and isolated elsewhere. Any other value prints why and
# returns 1, so a typo is named rather than read as one of the two.
browser_mode() {
  local m
  m=$(config_get browser-mode '')
  case $m in
    shared|isolated) printf '%s\n' "$m" ;;
    '') case $(uname -s) in Darwin) echo shared ;; *) echo isolated ;; esac ;;
    *)  printf 'config/browser-mode says %s, which is neither shared nor isolated\n' "$m"
        return 1 ;;
  esac
}

# browser_port   the shared browser's loopback port: config/browser-port, else
# 9333. Never 9222, the port a person's own debuggable browser listens on, so a
# hand can never be pointed at one by a config line.
browser_port() {
  local p
  p=$(config_get browser-port 9333)
  case $p in
    ''|*[!0-9]*) printf 'config/browser-port says %s, which is not a port number\n' "${p:-nothing}"
                 return 1 ;;
  esac
  if [ "$p" -lt 1024 ] || [ "$p" -gt 65535 ]; then
    printf 'config/browser-port says %s; use a port from 1024 to 65535\n' "$p"; return 1
  fi
  if [ "$p" -eq 9222 ]; then
    printf 'config/browser-port says 9222, the port a person'"'"'s own browser debugs on; pick another\n'
    return 1
  fi
  printf '%s\n' "$p"
}

browser_dir()     { printf '%s/state/browser\n' "$REEVE_HOME_D"; }
browser_profile() { printf '%s/profile\n' "$(browser_dir)"; }

# browser_shared_url   prints http://127.0.0.1:<port>, or why there is none
browser_shared_url() {
  local p
  p=$(browser_port) || { printf '%s\n' "$p"; return 1; }
  printf 'http://127.0.0.1:%s\n' "$p"
}

# browser_shared_pid   prints the recorded pid when that process is alive AND
# runs on the household profile. A pid file outliving its Chrome, its number
# since reused by something else, is never ours to signal.
browser_shared_pid() {
  local f pid cmd
  f="$(browser_dir)/pid"
  [ -f "$f" ] || return 1
  pid=$(tr -dc '0-9' < "$f")
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
  cmd=$(ps -ww -o command= -p "$pid" 2>/dev/null) || return 1
  case $cmd in *"--user-data-dir=$(browser_profile)"*) printf '%s\n' "$pid" ;; *) return 1 ;; esac
}

# browser_port_listener <port>   the pid listening on loopback <port>, from
# lsof, else ss. Nothing printed when neither can say.
browser_port_listener() {
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP@127.0.0.1:"$1" -sTCP:LISTEN -t 2>/dev/null | head -n 1
  elif command -v ss >/dev/null 2>&1; then
    ss -Hltnp "sport = :$1" 2>/dev/null | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -n 1
  fi
}

# browser_shared_alive <port>   0 when the browser answering on <port> is the
# household's own. The proof: the process listening there is the recorded pid,
# whose command line runs on the household profile (browser_shared_pid), and it
# answers as a DevTools endpoint. Chrome's DevToolsActivePort file would be a
# neater proof, but Chrome writes it only for port 0, never for a fixed one.
browser_shared_alive() {
  local port=$1 pid
  pid=$(browser_shared_pid) || return 1
  [ "$(browser_port_listener "$port")" = "$pid" ] || return 1
  case $(curl -s --max-time 3 "http://127.0.0.1:$port/json/version" 2>/dev/null) in
    *'"webSocketDebuggerUrl"'*) return 0 ;;
  esac
  return 1
}

# browser_shared_ensure <chrome>   prints the shared browser's url once it is
# running and proven the household's own, starting it if need be: lazily, at
# the first dispatch that wants it, and again on any later one that finds it
# dead. Prints why and returns 1 otherwise, starting nothing it cannot prove.
#
# Started the way the caretaker is, nohup with every stream redirected, so it
# outlives the dispatch that started it. Flags: what puppeteer gives a Chrome it
# launches for chrome-devtools-mcp, so a page behaves as it did under
# --isolated, plus the port and the profile. No automation infobar flag, since
# headless shows none.
#
# The profile's default context, its Default/ directory (cookies, local and
# session storage, IndexedDB, service workers, cache), is removed before every
# start, so no page's storage outlives the Chrome that wrote it: a page opened
# outside an isolatedContext starts as empty as one under --isolated did. The
# rest of the profile is kept on purpose. A Chrome starting on an empty profile
# restarts the Dock, as each --isolated launch did; one starting on a used
# profile with Default/ removed does not (measured with Edge: empty profile,
# 2 of 2 restarted it; used profile, 4 of 4 did not; Default/ removed, 1 of 1
# did not). So only the very first start on a machine costs a Dock restart.
# Only once the port is proven free, so nothing is pulled from under a Chrome
# still serving there. Any start also lifts a stop by hand
# (browser_shared_tend).
#
# A start on another browser than the last one (state/browser/chrome, after
# `reeve-browser choose` switched it) resets the whole profile instead: one
# browser's profile is never handed to another, at the cost of that one start
# restarting the Dock.
browser_shared_ensure() {
  local chrome=$1 port url lock dir prof pid n rc=0
  command -v curl >/dev/null 2>&1 || { printf 'curl is not on PATH\n'; return 1; }
  port=$(browser_port) || { printf '%s\n' "$port"; return 1; }
  url="http://127.0.0.1:$port"
  dir=$(browser_dir); prof=$(browser_profile)
  mkdir -p "$dir" || { printf 'cannot create %s\n' "$dir"; return 1; }
  lock=$(lock_acquire browser 30 30) || { printf 'the browser lock is held\n'; return 1; }
  rm -f "$dir/stopped"
  if browser_shared_alive "$port"; then lock_release "$lock"; printf '%s\n' "$url"; return 0; fi
  # Ours, but not answering as it should: a hung Chrome is stopped, never reused.
  browser_shared_stop_locked
  if [ -n "$(browser_port_listener "$port")" ] \
     || curl -s -o /dev/null --max-time 3 "$url/json/version" 2>/dev/null; then
    lock_release "$lock"
    printf 'port %s already answers, and not as the household browser; set config/browser-port\n' "$port"
    return 1
  fi
  if [ -f "$dir/chrome" ] && [ "$(sed -n 1p "$dir/chrome")" != "$chrome" ]; then
    if ! rm -rf "$prof"; then
      lock_release "$lock"; printf 'cannot reset the profile at %s for another browser\n' "$prof"; return 1
    fi
  fi
  if ! { rm -rf "$prof/Default" && mkdir -p "$prof"; }; then
    lock_release "$lock"; printf 'cannot empty the default context at %s/Default\n' "$prof"; return 1
  fi
  nohup "$chrome" --headless=new "--remote-debugging-port=$port" "--user-data-dir=$prof" \
      --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic \
      --disable-background-networking --disable-background-timer-throttling \
      --disable-backgrounding-occluded-windows --disable-renderer-backgrounding \
      --disable-breakpad --disable-crash-reporter --disable-client-side-phishing-detection \
      --disable-component-extensions-with-background-pages --disable-default-apps \
      --disable-extensions --disable-sync --disable-hang-monitor --disable-popup-blocking \
      --disable-prompt-on-repost --metrics-recording-only --force-color-profile=srgb \
      --disable-features=Translate,MediaRouter,OptimizationHints \
      --hide-scrollbars --mute-audio --hide-crash-restore-bubble '--screen-info={3840x2160}' \
      about:blank >>"$dir/browser.log" 2>&1 </dev/null &
  pid=$!
  { disown; } 2>/dev/null || :
  printf '%s\n' "$pid" > "$dir/pid"
  printf '%s\n' "$chrome" > "$dir/chrome"
  # Bounded, 20 seconds, and cut short the moment the Chrome it started exits.
  n=0
  while [ "$n" -lt 40 ] && kill -0 "$pid" 2>/dev/null && ! browser_shared_alive "$port"; do
    sleep 0.5; n=$((n + 1))
  done
  if browser_shared_alive "$port"; then printf '%s\n' "$url"
  else
    browser_shared_stop_locked
    printf 'the shared browser did not come up on port %s; see %s\n' "$port" "$dir/browser.log"
    rc=1
  fi
  lock_release "$lock"
  return "$rc"
}

# browser_shared_stop_locked   stop the household's Chrome, if one runs, and
# forget its pid. Never signals a process it cannot prove is ours. The caller
# holds the browser lock.
browser_shared_stop_locked() {
  local pid n
  if pid=$(browser_shared_pid); then
    kill "$pid" 2>/dev/null
    n=0
    while [ "$n" -lt 20 ] && kill -0 "$pid" 2>/dev/null; do sleep 0.25; n=$((n + 1)); done
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
  fi
  rm -f "$(browser_dir)/pid"
}

# BROWSER_GRACE   seconds a freshly recorded session that reads dead still
# counts as a user: hall reads a hand's pane as a shell with no agent until the
# harness is up, which is dead to agent_state.
BROWSER_GRACE=120
BROWSER_RETRY=300
BROWSER_BIN=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# browser_shared_users   the errands still using the shared browser, one id a
# line: recorded as shared, not torn down, and either held by a dispatch still
# running (browserHeld=, its pid), mid launch on hall (launching=), or holding a
# session (target=) that is still there. Still there is the backend's word:
# alive, or unreadable, since a read that failed proves nothing and the cost of
# a wrong yes is one resident Chrome; dead or missing is a pane closed or
# crashed, whose record may outlive it for as long as its branch is unlanded.
# One recorded under BROWSER_GRACE seconds ago (browserSince=) that reads dead
# still counts, as a hand starting; missing never does, since a freed session
# reads missing however young it is.
#
# The records worth asking about are picked by one awk over every record, never
# a read per record: the watch and the caretaker ask this on every poll while
# the browser is down, which is the normal idle state, and a meta_get per record
# over a home of hundreds cost seconds a poll. Each key's first line wins, as
# meta_get reads it, and a thousand records per awk, as bin/reeve-listing does.
BROWSER_USERS_AWK='
  BEGIN {
    for (a = 1; a < ARGC; a++) {
      f = ARGV[a]; split("", v); split("", got)
      while ((getline line < f) > 0) {
        i = index(line, "="); if (i < 2) continue
        k = substr(line, 1, i - 1); if (k in got) continue
        got[k] = 1; v[k] = substr(line, i + 1)
      }
      close(f)
      if (v["browserMode"] == "shared" && v["tornDown"] == "") print f
    }
    exit
  }'
browser_shared_users() {
  local f i held tgt since now metas found n=0
  now=$(date +%s)
  metas=("$REEVE_HOME_D"/state/*.meta)
  [ -f "${metas[0]}" ] || return 0
  found=$(while [ "$n" -lt ${#metas[@]} ]; do
            awk "$BROWSER_USERS_AWK" "${metas[@]:$n:1000}"; n=$((n + 1000))
          done)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    i=$(basename "$f" .meta)
    held=$(meta_get "$i" browserHeld '')
    if { [ -n "$held" ] && kill -0 "$held" 2>/dev/null; } || [ -n "$(meta_get "$i" launching '')" ]; then
      printf '%s\n' "$i"; continue
    fi
    tgt=$(meta_get "$i" target '')
    [ -n "$tgt" ] || continue
    case $("$BROWSER_BIN/reeve-backend" call agent_state "$tgt" --backend "$(meta_get "$i" backend herdr)" 2>/dev/null </dev/null) in
      missing) ;;
      dead)
        since=$(meta_get "$i" browserSince '')
        case $since in ''|*[!0-9]*) since=0 ;; esac
        [ $((now - since)) -ge "$BROWSER_GRACE" ] || printf '%s\n' "$i" ;;
      *) printf '%s\n' "$i" ;;
    esac
  done <<USERS
$found
USERS
}

# browser_shared_tend   restart the shared browser when it has died under
# errands still using it, so a hand whose tools lost it gets it back within one
# poll: its server reconnects by itself on the next call, and the office text
# has it open fresh pages. Run by the watch and the caretaker on every poll.
# Cheap while the browser lives, the one case it asks the backends nothing, and
# while it is down with no errand recorded as using it, the normal idle state:
# one awk over the records (browser_shared_users). It
# restarts on the liege's current pick (browser_pick), as a dispatch would start
# it, so a pick made while an errand used the browser applies at the next start
# whoever makes it; a pick of another browser than the last resets the profile
# (browser_shared_ensure). It asks no node, so none is needed on the caretaker's
# PATH. A restart that fails is not retried for
# BROWSER_RETRY seconds (state/browser/tend-failed), so a Chrome that will not
# come up costs one bounded wait and one line, not one of each every poll.
# Never after a stop by hand (state/browser/stopped, written by reeve-browser
# stop and lifted by any start): the liege's stop stands. Quiet, and never a
# failure of its caller.
browser_shared_tend() {
  local dir port users chrome url
  dir=$(browser_dir)
  [ -f "$dir/chrome" ] || return 0
  [ -e "$dir/stopped" ] && return 0
  port=$(browser_port) || return 0
  browser_shared_alive "$port" && return 0
  users=$(browser_shared_users | tr '\n' ' ')
  [ -n "$users" ] || return 0
  if [ -f "$dir/tend-failed" ] \
     && [ $(( $(date +%s) - $(file_mtime "$dir/tend-failed") )) -lt "$BROWSER_RETRY" ]; then
    return 0
  fi
  if ! chrome=$(browser_pick); then
    url="no household browser: $chrome"
  elif url=$(browser_shared_ensure "$chrome"); then
    rm -f "$dir/tend-failed"
    warn "restarted the shared browser at $url for: ${users% }"
    return 0
  fi
  touch "$dir/tend-failed"
  warn "the shared browser is down and would not restart, next try in ${BROWSER_RETRY}s: $url"
  return 0
}

# browser_shared_release   stop the shared browser once no errand uses it.
# Called wherever a hand's session is freed. Quiet, and never a failure of its
# caller: a browser left running costs a process, not work.
browser_shared_release() {
  local lock
  browser_shared_pid >/dev/null || return 0
  lock=$(lock_acquire browser 30 30 2>/dev/null) || return 0
  if [ -z "$(browser_shared_users)" ]; then
    browser_shared_stop_locked
    info "stopped the shared browser: no errand uses it any more"
  fi
  lock_release "$lock"
  return 0
}
