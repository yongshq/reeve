# Supervision: the mechanism

`AGENTS.md` section 6 holds the rules a reeve acts on. This file holds only what that section does
not say: what a caretaker's line promises, why a `waiting` wake must be followed by a new watch at
once, how often `stale` is said, and the exact thresholds and limits behind `idle` and `wedged`.
Read it when a wake, a listing or a silence does not match what you expected.

## What a caretaker's line promises

Additions to `AGENTS.md` section 6 (who delivers the line, and on which stream):

- it is kept until its line has actually been written, so a trimmed listing costs you nothing
- delivering marks that errand reported, so one event stays one report. It is recorded in a file of
  the errand's own, written by nothing else, and never as a cursor: a cursor says how much of a log
  a watch has read, and a delivery reads none of it. A delivery that cannot be recorded, which is a
  home that has gone read only, costs you a duplicate and never the line: the line is written first
  and the failure to record it is said out loud
- a second reader cannot take it twice or destroy the rest, and a claim on one expires rather than
  lasting as long as the reader's pid number
- it follows the errand if another session adopts it with `bin/reeve-adopt`
- a command asking some other question never spends one, which is what lets the handoff copy
  survive your reset
- a watch says an undeliverable spool as its own wake line on stdout; a listing says it on stderr
  as `reeve: a pending notification cannot be delivered, check <dir>`, with no `undeliverable:` word

One case beyond the contract's: an undelivered line in the spool of a session `sessions_prune`
collects once it is past `session-retain`. Legitimate under that rule, and still a line that ends
unread.

An owner's watching right now (the caretaker stands aside for it, `AGENTS.md` section 6) is proved
by that session's own watch marker; an owner merely alive is not watching. The caretaker acts
within one of its polls, after leaving the terminal line in your spool if it is still owed.

A watch or caretaker tearing down a finished errand whose own branch is already an ancestor of the
holding's default, or of a long-lived branch such as `dev` that no errand names, drops that branch
in the same step, said as `landed branch <branch> dropped`; an unlanded branch is kept as before,
`kept with N commit(s)`. The drop is `bin/reeve-teardown`'s own, made for every caller, so a plain
`reeve-teardown <id>` by hand does the same.

## After a `waiting` wake: watch again at once

Every wake ends the watch, `waiting` included. A `waiting` errand is usually cleared by the liege
answering the dialog in the hand's own session, which gives you no turn: no reply arrives, so
nothing prompts you to watch again. Start `reeve-sentry` again in the same turn as the wake,
before you report it, whatever the liege is asked.

- Safe while the dialog still stands: that one stall wakes once. The new watch stays quiet over it
  until the hand reports a line, or a poll reads its session as anything but waiting (working,
  settled, even unknown, so it errs to an extra wake, never a missed one); after either, its next
  dialog wakes again. A second dialog that follows the first with neither between reads as the
  first, and stays silent.
- Once the dialog is answered, the listing shows the hand `working` again and no wake comes for it:
  progress, not news.
- The hand's later `done:`, `failed:`, `blocked:` or `needs-decision` reaches that watch as an
  ordinary wake. With no watch running, the caretaker frees the finished hand and leaves the line in
  your notifications, which arrive only when you next watch or list: if you never do, you go on
  reporting a finished hand as stuck.
- Only the owner's watch spends that wake, or the `waiting` wake itself. An `--all` watch over
  another reeve's errand says each such line, and each stall, once for itself, on a cursor and a
  latch of its own, and the owner's next watch still wakes for it. A finished errand it has said
  stops counting as in flight for that watch, so it still ends `nothing in flight` over an owner
  that never watches again.

`bin/reeve-watch-guard`, a Stop hook beside `bin/reeve-format-guard`, holds this in code after any
wake, not only `waiting`: a reeve that ends a turn with an errand of its own unfinished (not `done`
or `failed`) and no live watch marker for its session is sent back once, to start `reeve-sentry` in
the background. Before its marker is up, a fresh watch counts as started only if it is the turn's
last `reeve-sentry` run (a Bash command, not a mention elsewhere), went to the background, and no
notification of its exit has been delivered into the turn since. One only enqueued or dequeued has
not: it arrives as the next turn and wakes the reeve anyway. A watch that ran in the foreground, or
whose exit the turn already saw, has stopped, so the marker alone decides: a compliant reeve whose
fresh watch exits at once on a line it already reported is sent back once for that turn, never in a
loop. A spool it could not deliver from also counts as started. An errand whose session is gone
(the sentry's `stale:`) does not count as in flight, but the rest still do: the gone session is
said once (below), so the watch started after it keeps running over them. Where the sentry cannot
record it said (its latch unwritten and `state/` read only), every watch repeats it and exits at
once, and that counts as started. The marker is read before any errand record, and the records are
narrowed by one search for this session, so a reeve with a watch running pays almost nothing per
turn.

## `stale`: once per gone session

A watch stops at the first errand with something to say, so a gone session said on every watch
would hide every other errand's wake for as long as it stands in flight.

- Once per gone session, across watches, re-armed when the hand writes a line or its session is
  seen alive again. A terminal line ends it. A session that cannot be read re-arms nothing.
- Once per errand for the whole home, not per reeve: a reeve that adopts it is not told again, and
  only the listing shows it gone.
- Only the owner's watch marks it said. An `--all` watch over another reeve's errand says the line
  once for itself, in a latch of its own, and leaves the one wake to the owner. So an orphan, whose
  owner never watches again, masks no `--all` watch past its first saying. A watch that cannot name
  its session shares that latch with every other such watch.
- Never cleaned up, and the listing still shows the session gone after the wake.

## `idle`: thresholds and limits

Additions to the `idle:` row of `AGENTS.md` section 6. Defaults: `config/hand-stale` is two hours,
`config/hand-stale-error` ten minutes. The wake waits for the session to read idle for the same 90
seconds a `waiting` one must.

- Once per silence, re-armed when the hand writes a line or its session is seen working again, or
  it is steered with `bin/reeve-steer`. Typed into its session by hand, a steer re-arms it only if
  a watch happens to see that turn working.
- The listing reads the sentry's clock and writes nothing; before the threshold it shows the
  silence without the word.
- Only the owner's watch marks it said, as for `stale` above. An `--all` watch over another
  reeve's errand says it once for itself, and the owner's watch still wakes for it.
- The "a backend or harness cannot tell idle from busy" notice is said once per watch, for a hand
  silent past `config/hand-stale`.
- A threshold set to anything but a whole number of seconds turns its half of the check off, which
  the sentry and the listing both say on stderr.

## `wedged`: thresholds and limits

Additions to the `wedged:` row of `AGENTS.md` section 6. Default: `config/hand-wedged` is two
hours, for the status file's silence and for the screen unchanged. A timeout on silence alone would
cry wolf at every long turn, hence the screen test.

The screen is compared with its ticking chrome taken out: the spinner and its verb, the tip under
it, the composer and everything under it, and around the running tool and its spinner, timers,
counts and blinking bullets. So a turn that puts anything new on screen above the running tool's
own line resets the clock, while a tool whose only news is its own timer or line count reads as
still, and so does a single thinking block that shows nothing new for the whole window: that is
the price.

- Once per silence, re-armed when the hand writes a line, when its screen moves, when its session
  reads settled or waiting, or when it is steered with `bin/reeve-steer`.
- The clock starts the first time a watch sees the screen, so time with no watch running is not
  counted before then.
- The listing shows `wedged` on the same second the sentry wakes, reading the screen again and
  writing nothing; before that a working hand shows as working.
- Only the owner's watch marks it said, as for `idle`.
- The "a backend or harness cannot tell idle from busy" notice is said once per watch, alongside the idle
  limit. An unreadable screen, or a backend that cannot capture, gives no wake and is said on stderr
  once per watch for a hand silent past the window.
- A threshold that is not a whole number turns the check off, which the sentry and the listing both
  say on stderr; 0 turns it off silently.

## What a listing folds

`bin/reeve-status` bare, `--all` and `--orphans` list open errands and fold the rest into one
closing line, `+ N finished, cleaned (--history to list)`. `--history` (or `--finished`) adds those
rows under a `finished, cleaned: N` label, PROCESS `torn-down`. `<id>` is unchanged for any errand.

- Folded is all of: a dispatch on record, a cleanup on record (`tornDown`), no session named
  (`target` empty), and a log that reconciles `done` or `failed` with nothing open, so a divergence
  never folds. A session freed with its copy kept is not cleaned: it may hold unlanded commits, so
  its row stays, PROCESS `gone, copy kept` (`session-gone` in the `<id>` form).
- A folded errand is asked of no backend, no process and no git. Its verdict is read from
  `state/settled/<id>`, `<state> <length>`, written the first time its log reconciles finished, with
  builtins alone. The first listing after a home gains many finished errands pays one reconcile each,
  once; every listing after costs what its open errands cost.
- The length is the log's, and is the whole invalidation: the log is append only, so any later line
  makes it longer and the errand is reconciled afresh. That reconcile still decides: a `working:`
  after a `done:` still reads done and folds again, a `blocked:` or an unanswered
  `needs-decision` brings the row back. Not the file's mtime, which bash 3.2 compares in whole seconds.
- A caretaker's line is delivered whatever the table folds, on stderr, before the table, as above.
- Measured on a scratch home of 500 finished, cleaned errands, 2 with copies kept and 3 live: `--all`
  73 s before, about 1 s after (14 s on the first listing, which writes the markers); `--orphans`
  with every owner gone 79 s before, about 1 s after.

## `bin/reeve-listing`: the latches, read

A multiplexer that draws the household polls `bin/reeve-listing` once a second. Its `waiting`,
`idle` and `wedged` are the sentry's own verdicts, read off the latches a watch writes in `state/`
(`.attn-<id>`, `.stale-<id>`, `.wedged-<id>`) under the sentry's own dwell and window, so a flag
turns on at the moment the sentry wakes for it.

- It asks no backend and reads no screen, so it trails the sentry by up to one poll (15 seconds by
  default). `wedged` is not read off the screen again as `bin/reeve-status` does: a screen that
  moved voids the latch at the sentry's next poll.
- All three are false while the owner's watch is not running. Only a running watch clears a latch,
  so with none they would freeze on whatever they last said.
- `waiting` holds from the dwell until a poll sees the session anything but waiting, a few seconds
  after the dialog is answered.
- Each errand's `since` object, `{"waiting":N,"idle":N,"wedged":N}`, gives each flag's start: the
  first field of the latch behind it, in epoch seconds, or `null` while that flag is false. A watch
  that wakes exits and drops every flag until it is started again, so one silence rises twice. Its
  `since` does not change, since nothing deletes a latch on a watch's start or exit, so a reader
  that alerts once per errand, flag and `since` alerts once per silence. A new silence starts a new
  latch, and so a new `since`, and what starts one differs per flag. `waiting`: a line written
  since, or a poll that reads the session as anything but waiting. `idle`: a line written since, a
  steer, or a poll that reads it `working`. `wedged`: a line written since, a steer, a screen that
  moved, or a poll that reads it `settled` or `waiting`.
- It writes nothing, delivers no notification and touches no heartbeat, in any session.

### Each errand's `work`

Beside the flags, each errand carries `work`, what its local copy and branch hold, so a multiplexer
can show the changes the way a pull request does:
`{"repo":"<primary checkout>","copy":"<local copy>"|null,"branch":"<name>"|null,"base":"<name>"|null,"landed":false}`.

- Off the record's `repo=`, `worktree=`, `branch=` and `base=`. `copy` is null once its directory
  is gone, `branch` once the ref is gone or the record marks it dropped, `base` whenever `branch`
  is. `work` itself is null when there is neither: a steward, or a record whose copy and branch were
  never made or are both gone.
- `landed` reads the work landed where `bin/reeve-teardown` does: the branch is among
  `git for-each-ref --merged` of its base, of the holding's default (`base:` in `manors.md`, else
  `main`) or of a long-lived branch (`long_lived_branches` in `bin/reeve-lib.sh`), or the record
  marks it dropped. A branch still on the commit it was born on (`branchMade=`) has no commits of
  its own and reads false: a copy holding only uncommitted work, or nothing yet. A branch landed
  under other commit ids (a rebase, a cherry-pick, a squash) reads false too, as teardown refuses
  it, until a proven delete or a sweep marks it dropped; until then a reader shows a pull request
  whose patches are already upstream.
- Its cost: one read-only git call per repository for its branches, and one per repository and
  target for those on it, asked only for a branch and a target that both exist, however many
  errands share them, never one per branch. The long-lived list (`long_lived_branches`: a git
  call per name, a pass over every record and a `cd` per repository they name) is asked at most
  once per repository and holding, and only for a long-lived branch other than the default that
  holds the branch: the default counts on its own, as teardown counts it. All with
  `GIT_OPTIONAL_LOCKS=0`, so polling never writes in a repository either.
- A finished errand (done or failed, nothing open) stays listed while its branch is unlanded: that is
  the open pull request. One whose work has landed, whose session is already freed and whose copy
  is gone leaves the list, as its cleanup would take it. Still open, a question or its pane, it
  stays, and so does one whose copy is still on disk, which may hold uncommitted work.
- The diff to show is `<base>...<branch>` in `repo`; what the hand has not committed is in `copy`.
- Additive: `version` stays 1, and a reader tolerates `work` missing, from an older reeve.
