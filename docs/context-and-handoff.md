# Context and handoff

> The reeve's state should never depend on its context in the first place. A clean reset is
> deterministic and reviewable; a compaction is neither.

That sentence is the whole design. Everything below follows from it.

## Why the reeve is different

A coding agent holds a mental model of a codebase that genuinely lives in its head. Losing context
hurts, so compaction is a reasonable trade.

The reeve holds almost nothing of the kind. Its entire job is knowing which errands exist, what
they reported, what is open and what it has learned, and every one of those is already a file:

| What | Where | Rebuilt by |
|---|---|---|
| every errand, its instructions, its result | `$REEVE_HOME/errands/<id>/` | reading the directory |
| what each one reported, in order | `errands/<id>/status` | `bin/reeve-status <id>`, which reconciles the whole log |
| the exact line each launch handed its backend | `errands/<id>/launch`, one UTC-stamped line per launch | reading the file |
| where each ran, on what branch | `state/<id>.meta` | `bin/reeve-status --all --history` |
| what the household knows | `liege.md`, `manors/*.md` | session start |
| retired knowledge | `archive.md` | never loaded, on purpose |

So a fresh reeve reads three things and knows everything the old one did. On this machine that
durable record is 300K on disk and **218 tokens** of always-loaded context, because the rest is
read on demand.

## What a reset actually costs

About one page, and none of it is facts:

1. the goal above the individual errands
2. threads raised in conversation but never dispatched
3. decisions made in chat that never reached a brief or a memory entry
4. the next action, and whose move it is

That is what `/handoff` writes down, and it is the only thing it writes down. A handoff that
restates errand records is a long document that hides the four things that matter.

## Why not auto-compaction

Three reasons, in order of weight.

**It cannot keep its promise.** Compaction is lossy summarisation by definition. A skill offering
to compact "without losing detail" would be lying, and you would discover it at the worst possible
moment.

**It duplicates a built-in, worse.** Claude Code already auto-compacts and has the real token
accounting. A skill guessing from outside cannot do better.

**It hides the signal.** Context pressure means the session has accumulated state that should have
been written down. Compacting removes the symptom and leaves the cause. Handing off writes the
state where the next reeve can read it, which is what you wanted anyway.

## The gauge

The model cannot see its own context usage. The statusline can, so it writes the figure out and the
reeve reads it:

```sh
bin/reeve-context            # one line, plus an exit code
bin/reeve-context --percent  # just the number
```

Exit `0` comfortable, `1` past the threshold, `2` unknown. The threshold defaults to 50 and lives
in `$REEVE_HOME/config/context-threshold`.

Installation is a handful of guarded lines in the statusline, which no-op silently when
`$REEVE_HOME/state` does not exist, so they cannot break a machine without reeve on it:

```sh
if [ -n "$ctx_pct" ] && [ -d "${REEVE_HOME:-$HOME/.reeve}/state" ]; then
  rv_sid=$(printf '%s' "$input" | jq -r '.session_id // empty')
  [ -n "$rv_sid" ] || rv_sid=${CLAUDE_CODE_SESSION_ID:-}
  case $rv_sid in ''|*[!A-Za-z0-9._-]*|.|..) rv_sid='' ;; esac
  if [ -n "$rv_sid" ]; then
    rv_dir="${REEVE_HOME:-$HOME/.reeve}/state/sessions/$rv_sid"
    if mkdir -p "$rv_dir" 2>/dev/null; then
      printf '%s\n' "$ctx_pct" > "$rv_dir/context" 2>/dev/null || :
      date +%s > "$rv_dir/seen" 2>/dev/null || :
    fi
  fi
fi
```

**Per session, and that is not tidiness.** The statusline renders for every claude session on the
machine, not only reeve ones. A single shared file therefore held whatever the last session to
draw its statusline happened to be using, so a reeve read a stranger's figure and would offer a
handoff at the wrong moment or never offer one at all. Measured: with no reeve running anywhere,
the shared file tracked an unrelated session live.

The same write doubles as a **liveness mark**. A statusline renders constantly while a session is
open and stops the moment it closes, which is exactly the signal needed to tell a reeve that is
still there from one that is gone. `session_state` reads it and answers one of three things:

| | |
|---|---|
| `alive` | refreshed inside the window, so its reeve is still there |
| `dead` | it reported once and stopped, so its reeve is provably gone |
| `unknown` | it never reported at all |

`dead` is a proof and `unknown` is an absence, and only a proof ever authorises acting on somebody
else's errand. Collapsing the two would make every session that has not yet watched anything look
gone, and its live errands would be taken from under it.

### The records are cleared out on their own

A record is written for every claude session on the machine, because the statusline renders for all
of them and not only for reeve ones. Left alone that is one directory per session, forever, so a
reeve command prunes as it goes: at most once an hour, and only records that are both long idle and
answering for nothing.

| Rule | Why |
|---|---|
| never a session that owns an errand still in flight | `--orphans` finds abandoned work by asking whether its OWNER is gone, and only `dead` counts. Pruned, that answer becomes `unknown`, which `--orphans` excludes: the errand would not be tidied away, it would go invisible while still running |
| never the current session | it is the one certainly not gone |
| not until `session-retain` has passed, 7 days by default | stale means "not watching now"; prunable means "long enough ago that nobody will ask". `reeve-adopt` needs the record until then |
| a record holding a reeve name waits `session-retain-named`, 90 days by default | a reeve can sit quiet for weeks with its session open, nothing touching its heartbeat. Pruned under it, its name went too, so its end left no trail and the next session in its pane could not resume it |

`$REEVE_HOME/config/session-retain` holds the window in seconds, `session-retain-named` the named
one (never shorter). Set `session-retain` to `0` to keep every record forever. `bin/reeve-doctor` says how many are kept and both windows, the named one as `sessions_prune` reads it.

**An unknown reading is reported as unknown.** A reeve that invented a figure would hand off at the
wrong moment, or fail to hand off at all.

## Offer, never act

Past the threshold the reeve says where it is and stops:

> I am at 62% of my context. Want me to write a handoff so you can start me fresh?

It does not compact, does not summarise the conversation into a note, and does not suggest a reset
mid-errand. The moment to reset is a judgement about what you are in the middle of, and the reeve
cannot see that from a percentage.

## Resuming

Session start reads `bin/reeve-handoff newest <manor>` before anything else. If it resumed from
one it says so and names the next action, because you may not remember writing it.

```sh
bin/reeve-handoff new <manor>      # scaffold, factual sections pre-filled from disk
bin/reeve-handoff newest [manor]   # path of the most recent
bin/reeve-handoff list [manor]
```

Handoffs live in `$REEVE_HOME/handoffs/`, deliberately separate from `~/.claude/handoffs/` so
reeve's household records do not mix with the liege's own.

On the claude harness a handoff is not needed to come back in the same pane. After `/clear` the
hook carries the reeve on by itself: name claimed, `reeve-adopt --mine` run, the watch and the recent
conversation in its context. Ahead of the conversation, right after the name, comes what the last
reply before the reset left open, verbatim: its Opening, My side, Waiting on you and Next action,
from the newest reply of the reeve that has any of them, however far back (`Open from the last
session (verbatim):`). The conversation digest cuts every reply and keeps a window, so it never
carried My side, and a long session could push the last Waiting on you out of it. With no such
reply, the context says so in one line. The new reeve restates them as its own in its first reply.
The claim and the adopt run in a process of their own, and the hook
waits for them only until `config/session-start-budget` (default 20s), inside Claude Code's 30s hook
timeout. Past it they may still be finishing: the context says so and names where their result
lands, `state/sessions/<sid>/carry` (the open items follow its name and errands lines, after a
blank line), and `bin/reeve-sentry` waits for it before it watches (up to
the same budget, then watches regardless and says so on stderr), so a first watch never reads
`nothing in flight` over errands about to become its own. That wait is once per session, not per
watch: giving up is recorded in `carry.waited` beside it, so the watches after it neither wait nor
say so again while that same carry stands. `reeve-session-start --resume` in a session that has
already carried the reeve on (its own `/clear`, or an earlier `--resume`) finds no trail left,
because it took it, and says `already resumed: this session is reeve <Name>, ...` once this session
holds the old one's name, counting the errands in flight that are its own and those still the old
session's (`reeve-adopt --mine` named while any are). Before the name is held it says `not yet
resumed` while the carry still runs, else `not resumed` with why the claim failed and the two
commands to run; never `nothing to resume`, and never a bare successor record read as the reeve. Then says again what that carry said: the
open items, the digest, and the name, errands and watch as they stand now.

A start whose context never arrived is said again. The hook leaves `carry.owed` in the session's
record before anything slow, and keeps what it says beyond the name, errands and watch as
`carried-context` (the open items as `open`). Answered inside 25s, well inside Claude Code's 30s,
the mark goes, or turns to `carry` while the claim and the adopt still finish. The UserPromptSubmit
hook (`bin/reeve-resume-route`) checks for the mark on every prompt, by one file test, and the
first prompt that finds it, whatever it says, gets what is owed (`reeve-session-start --owed`),
once: the whole context, or the carry's result once it has landed.

After an exit, the session that comes
straight after a reeve there is offered it (`<Name> was here, say resume to pick up`), and a bare
`resume` or `continue` in that session is routed to `reeve-session-start --resume`, as is one
followed by the offered reeve's name, or any name its record held (`let's continue <Name>`), save
a former name another record holds now: a current name outranks a former one. Any
other word after it is not routed: `continue Bran` in Aldric's pane asks for Bran, and `resume
later` is no resume now. A reeve killed or crashed
leaves no trail, so its pane's record stands in for one. The harness process the reeve ran under,
recorded in its session record (`harness-pid`), tells its crash restart (that process gone) from a
claude nested inside the live reeve (still running, under another session): strict seating offers
the nested one nothing, says which reeve holds the pane, and refuses it a name and every errand.
A harness gone is the restart, offered and taken at once, unless another live reeve sat down in
the workspace meanwhile: its harness started first, so it keeps the seat and the restart is
refused like any newcomer. Only for a reeve with no harness
recorded, from before the record existed, does the old rule hold: inside `config/session-stale` of
its last heartbeat, a session reopened in that pane cannot tell the two apart. The crash restart is favoured: it is offered and routed, the offer
saying it goes through only once the old session is gone, and `--resume`, with the name claim,
refuses until the heartbeat is stale. Such a session withholds a later one in the pane only once it
outlived that window without resuming (its own heartbeat past the reeve's last plus
`config/session-stale`, read from the `seen` the statusline gauge writes, see `## The gauge`, so
without the gauge such a session never withholds a later one): until then it may have been the reeve's own restart, and after that it was
the session in between. Any other session that found the reeve and did not resume it withholds at
once. A bare `resume` is routed only where an offer was actually made: a start that found the reeve
and offered nothing, a live rival holding its name for one, is never routed, even once the rival is
gone.

Auto-resume shortens that for a restart in the same pane. When the trail is the pane's own (or,
with none, the pane's last reeve's record), never the directory fallback, and the reeve ended inside
`config/auto-resume-window` (seconds, default 900, `0` off), measured when the new session starts,
the offer reads `<Name> was here: your first message resumes it. Say fresh to start plain.` and
records `auto` as the offer's second line. The route then sends the first prompt, any message but
`fresh` or one naming another reeve, to `reeve-session-start --resume` under the same `--check`
guards, its note telling the session to answer that message itself once resumed rather than drop
it. A resume phrase whose one word is another reeve's name, a name of the pool (`config/reeve-names`,
else the built-in one) or one some session record carries, is not routed, even with no record of
it (`continue Odo`); one whose word names nobody (`resume please`, `continue now`) is. The session's
start context says to act only on that note: a first message that comes without one (another
reeve named, or a hook that never answered) leaves the session plain. `fresh` (alone, any case, trailing `.` or `!`) turns it down: the offer becomes `declined`,
so neither a later `resume` in that session nor the next session in the pane is routed to that
reeve. Only the first prompt is ever auto-routed, whatever came of it: later ones route by a
resume phrase alone, as above. The first copy of the hook to see the prompt takes the auto line
under a one-shot token (`offer.auto-taken`); a token older than a minute (well past the hook's 10s
timeout), left by a copy
killed before it put the offer back, is reclaimed by the next prompt, so the session is not locked
out of its resume. A pane reeve still alive by its heartbeat is routed the same way, and
`--resume` refuses it until that session is gone, unchanged. A hand and a session already holding a
name are never offered it.

## The habit this is really enforcing

Never hold something only in conversation that belongs in a file. If a decision matters past this
session it goes into memory through `/inscribe`. If it only matters until the work lands it goes
into a handoff. If it matters to one errand it goes in that errand's brief.

Do that consistently and a reset stops being an event. It becomes free.
