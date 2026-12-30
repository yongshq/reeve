# Offices

Each office is two files that travel together:

| File | Owns |
|---|---|
| `<office>.md` | the role: what it does, its rules, its definition of done. Vendor neutral, inlined into every brief |
| `<office>.settings.json` | what it is *able* to do, enforced by the harness |

The second file matters more than it looks. Telling a scout not to edit is an instruction it can
misread. Denying `Edit` means it cannot, whatever it decides. Where a permission can be enforced
rather than requested, enforce it.

## The default tier

The office predicts the tier in most errands, so each one declares its own here and the reeve names
a tier only when the office cannot. `bin/reeve-dispatch` reads this table: the row is the
declaration, not a description of one kept somewhere else. The tiers themselves, and which errand
shape deserves which, are in `skills/errand/errand.md`.

| Office | Model | Effort | Why |
|---|---|---|---|
| mason | (none) | (none) | the skill's table splits this office: a rename or a migration a test proves is cheap, building something new or hunting a bug is default. Nothing the office alone settles, so the reeve still names it |
| scout | (none) | (none) | default tier, which is what naming nothing already gives |
| warden | (none) | (none) | default, never cheap. Unset is what guarantees it: the harness default is the richest thing available, so the only thing a declaration here could do is make a review cheaper |
| scribe | (none) | low | cheap: a pass over files the brief already names |
| steward | (none) | low | cheap: a pass over entries the brief already names |

`(none)` means unset, and unset means today's behaviour: the harness decides. Precedence, highest
first, is `--model` or `--effort` on the dispatch, then this table, then the harness. The two
resolve independently, so an office may default effort without pinning a model.

No office pins a model, which is deliberate rather than unfinished. A model name is harness
specific, `opus` means nothing to codex, while this file is vendor neutral and one row serves every
harness. The reeve knows which harness an errand is going out on and can pass `--model` for it.
Effort is a plain word, `low` through `max`, so it survives the same row on any harness that has
the flag at all.

And when it does not: a harness declaring an empty `effort_flag` drops the setting silently, so a
row here is never proof it applied. `bin/reeve-dispatch` warns at dispatch and `bin/reeve-status`
prints the axis as dropped, naming the harness that has no flag for it.

## Why an allow list and not a blanket bypass

Measured against claude 2.1.236, four configurations, in a detached session so nothing reached
the user's terminal:

| configuration | result |
|---|---|
| `--permission-mode acceptEdits` | **stalls.** Edits are fine, but an unusual Bash command still raises "Do you want to proceed?" |
| `--permission-mode bypassPermissions` | **stalls.** Raises a full screen consent dialog defaulting to "No, exit" |
| `--dangerously-skip-permissions` | **stalls.** Same consent dialog |
| `--settings <file>` with an explicit `allow` list | **works.** No dialog, no prompt, Bash runs |
| the same, on a machine with any MCP tool source | **stalls, silently.** An inherited MCP tool falls outside the allow list and raises a consent dialog. `--strict-mcp-config --no-chrome`, with no `--mcp-config`, starts the hand with no MCP tools at all and removes the class |
| the same, plus `--mcp-config` naming the household browser alone, its tools in the allow list | **works.** Only that server's tools load and a call to one raises no dialog. See the household browser below |
| the same, scout settings, claude 2.1.308, interactive | **works.** `WebSearch` and `WebFetch` ran with no dialog; the same prompt under the warden settings raised "Do you want to proceed?" |

The first row is the trap, because it *looks* like it works: common commands match the user's own
`settings.local.json` allow list and run fine, so a hand gets minutes into real work before hitting
one that does not. That is exactly how the first live errand failed here.

The last row is worse than a stall, because it is a stall nobody is told about: the hand is
suspended inside a tool call, so it cannot append `blocked:` and its last status line stays
`working:`. Measured on a scribe errand that sat six minutes at a `claude-in-chrome` dialog. Two
flags because there are two sources: `--strict-mcp-config` drops the servers in the machine's MCP
configuration, and `--no-chrome` drops Claude in Chrome, which is a built-in integration that
`claude mcp list` never mentions and the strict flag alone leaves fully loaded.

## The household browser

Shutting off every MCP tool also shut off the only way a hand could look at a page it had changed,
so a builder shipped UI it had never seen and the liege checked it by hand after it landed. The
browser comes back as the household's own, not the machine's:

- **What:** one MCP server, `reeve-browser`: `chrome-devtools-mcp` at a pinned version, run
  through `npx`.
- **Which Chrome:** the household's own, never a person's. `$REEVE_HOME/config/browser-mode`
  picks how:
  - `shared`, the default on macOS: one headless Chrome the household starts on demand, on
    loopback port `config/browser-port` (default 9333) with its own profile under
    `$REEVE_HOME/state/browser/`, and every hand's server attaches with `--browserUrl`. Each fresh
    Chrome launch on macOS restarts the Dock, measured: 10 launches, 10 restarts; 10 pages in one
    Chrome, 1. One per hand made the Dock blink every few seconds while hands worked.
  - `isolated`, the default elsewhere: each hand's server launches its own, `--headless` and
    `--isolated`, with a temporary profile deleted when it closes. Also the fallback when the shared
    one cannot start, which the dispatch says out loud.
- **Never:** `--wsEndpoint`, `--autoConnect`, port 9222, or any browser a person is using.
  `--browserUrl` only ever names the shared browser, and only once it is proven the household's:
  the process listening on the port is the one `bin/reeve-browser` started, on the household
  profile. A port that answers as anything else is refused, never attached to.
- **Isolation between hands:** at the pinned version a server cannot be confined to one browser
  context, so hands sharing the browser can see each other's pages. The office text closes it by
  conduct, accepted by the liege because every hand is the household's own and its pages hold
  invented data: every page created with `new_page` in an `isolatedContext` named for the errand
  (its own cookies and storage), addressed by `pageId` (the server's default page id routing),
  closed before the hand reports, never a page found with `list_pages` or created by another hand,
  and after a browser restart the context and pages created again rather than picked up from the
  list. It is a rule a warden checks: a breach is a high finding.
- **Storage:** the shared profile's default context (`Default/`: cookies, storage, cache) is removed
  each time the browser starts, so nothing a page stores outlives that Chrome, even outside an
  `isolatedContext`. The rest of the profile is kept on purpose: a Chrome starting on an empty
  profile restarts the Dock, one starting on a used profile does not, so only the first start on a
  machine costs one. A start on another browser than the last resets the whole profile, at the cost
  of one more Dock restart.
- **Lifecycle:** `bin/reeve-dispatch` starts the shared browser when a hand that wants it goes out,
  or restarts it if it died, and a dispatch that fails before its hand is recorded stops it again
  when nobody else uses it. A `config/browser-mode` that is neither `shared` nor `isolated`
  refuses the dispatch, never sends a hand out blind. `bin/reeve-teardown` stops it once no errand
  recorded as using it holds a live session, so a land or a sweep, which tear down, stops it too; a
  session that is dead or missing no longer counts, even while its errand's record stays. While an
  errand still uses it, the watch and the caretaker restart it on their next poll if it died, and
  each hand's tools reconnect by themselves. `bin/reeve-browser status|start|stop` does the same by
  hand, and a stop by hand stays stopped until the next start or dispatch.
- **Who:** an office whose settings allow `mcp__reeve-browser`. Today the mason and the warden.
- **How:** `bin/reeve-dispatch` writes the server config into the errand directory, beside
  settings.json, and the harness's `browser_flag` passes it next to `--strict-mcp-config
  --no-chrome`.
- **Why no dialog:** the allow rule is in the office's own settings, so the server's tools are
  pre-approved like `Bash`.

`--strict-mcp-config` still keeps every configured server out and `--no-chrome` still keeps Claude
in Chrome out; `--mcp-config` adds exactly the one server back. The office text owns the conduct:
the hand starts the project's dev server on a free port of its own, in its own copy, looks at the
result, stops the server, and says in its `done:` line what it saw. Never the liege's running app,
never a port the liege's server uses.

Builder and warden both look, on purpose. The builder checks its own result first, which catches
the obvious before anyone else spends time on it. The warden checks again in fresh context against
the intent, which catches what an author cannot see in its own work. Two different checks, not a
cycle.

The browser is optional. `bin/reeve-doctor` reports whether this machine has it: `node` and `npx`
on PATH, and a Chromium browser the server can launch. That browser is whatever
`$REEVE_HOME/config/browser-chrome` names, one line holding an executable's absolute path, else the
first present of Microsoft Edge Dev, Microsoft Edge and Google Chrome (on macOS in `/Applications`,
then `~/Applications`; on Linux at the vendors' `/opt` paths). The liege picks once per machine
with `bin/reeve-browser choose <name|path>`, or `choose default` to keep the detected one, which
writes `config/browser-chrome`. That file is the household's one record of the pick, present only
while a browser is picked and always an absolute executable path, so other tools may read it.
`choose default` with nothing detected records no household browser instead
(`config/browser-choice`: `none`). Safari and Firefox are refused: the hands need a Chromium
browser. Until either is recorded, `bin/reeve-doctor`, a `bin/reeve-status` listing and the
session-start context say `setup incomplete: browser`. Any Chromium build works, a person's own
browser included, because the household's instance is headless, on a profile of its own, and never
attaches to a running one. Chrome for Testing (`npx @puppeteer/browsers install chrome@stable
--path <dir>`) stays a valid option, not the recommendation. A dispatch never refuses for want of it: the hand goes out without the
server, the dispatch says why, and the hand reports `not visually verified: <reason>`.

## Tool grants are coarse

`allow: ["Write"]` permits writing anywhere the hand can reach, not only the one file an office is
supposed to produce. Three things narrow it, and none of them is the tool list:

1. the hand's working directory is its own git worktree
2. the directories granted on top of it: its errand directory, and every other holding in its
   manor
3. `bin/reeve-teardown` refuses when a read-only errand's copy is dirty or its HEAD has moved

So a scout that writes where it should not is caught, not prevented. If you need it prevented, add
a `deny` entry rather than trusting the office text.

### The manor grant, and the deny that bounds it

A manor may span several repositories and a hand routinely has to READ one to understand another.
Without that a hand stalls, and stalls in the worst way available: the refusal arrives inside a
tool call, so it never appends `blocked:`, its last line stays `working:`, and the sentry reads it
as a healthy hand thinking.

`--add-dir` grants read and write together and the harness offers no read-only form, so the write
half is taken back per errand. `bin/reeve-dispatch` writes an `Edit(//<path>/**)` deny into the
errand's own copy of this office's settings, for each sibling holding it granted. Three details
are load bearing, all three measured against the installed harness rather than assumed:

- **Two leading slashes** is the absolute form. One slash anchors the pattern at the settings
  file's own directory, so the rule would match nothing and the grant would be a plain read-write
  handout.
- **`Edit(...)`, never `Write(...)` or `Glob(...)`.** Only `Edit(path)` and `Read(path)` rules are
  consulted. The others are accepted, never checked, and warned about at startup: a rule that
  looks like protection and is none.
- **`deny` beats `allow` and `defaultMode`**, in every scope, which is what makes this enforcement
  rather than a preference.

Bash is untouched by any of it, and always was. A hand has been able to write wherever a shell can
reach since the first errand, which is exactly why point 3 above exists. This closes the
tool-shaped route the grant itself opens, and claims nothing more.

## No signal by name or pattern

A warden ran `pkill -HUP -f 'zsh -i' -U $(id -u) -n`. macOS `pkill` stops reading options at the
first operand, so `-U`, `501` and `-n` became three more patterns, and SIGHUP reached every process
of the liege's whose arguments held any of them: the login wrapper behind each terminal window
(`--noprofile`), every hand (`--no-chrome`), browsers and games. Both terminal windows closed. The
office text now says to signal only a PID the hand started, and every office's settings enforce it
twice:

| Guard | Catches | Misses |
|---|---|---|
| `deny: Bash(pkill:*)`, `Bash(killall:*)` | `a && pkill x`, `(true; pkill x)`, `echo $(pkill x)`, `/usr/bin/pkill x`, `env pkill x`, `true \| pkill x` | `bash -c 'pkill x'`, `sh -c "pkill x"`, and every `kill` form |
| `PreToolUse` hook on Bash | any command containing `pkill` or `killall`; `kill` aimed at `-1` (`kill -9 -1`, `kill -1` alone); `kill` and `pgrep` in one pipeline; `xargs kill` (`ps \| grep \| awk \| xargs kill`, `lsof -ti :3000 \| xargs kill -9`); `kill` anywhere in a command that holds a search inside `$( )`, a process substitution `<( )` or an open backtick pair, after at most one level of nested `( )` within it (`kill $(ps ...)`, `kill $(lsof ...)`, `kill $(pidof ...)`, `kill $(fuser ...)`, `` kill `lsof -t -i:3000` ``, `kill $(cd "$(git rev-parse --show-toplevel)" && pgrep -f server)`, `pids=$( (true); pgrep -f zsh ); kill $pids`, and a search saved to a variable first: `pids=$(pgrep -f zsh); kill $pids`, `pids=$(lsof -ti:3000); kill $pids`, `` pids=`pgrep -f zsh`; kill $pids ``, `mapfile -t pids < <(pgrep -f zsh); kill "${pids[@]}"`, `read p < <(pgrep zsh); kill $p`, `select p in $(pgrep zsh); do kill $p; break; done`, split over lines too); `fuser -k`; a loop over a search that kills, in any shape: piped (`pgrep -f x \| while read p; do kill $p; done`, `ps aux \| grep \| awk \| while ...`, `lsof -ti:3000 \| while ...`, `\|&`, into `{ while ...; }` or `( while ... )`, split over lines too), fed (`done < <(pgrep zsh)`, `done <<< "$(pgrep -f zsh)"`), iterated (`for p in $(pgrep zsh); do kill $p; done`, backticks, `$(/usr/bin/pgrep ...)`, `$(command pgrep ...)`, `for p in $(lsof -t -i:3000); ...`) or `until`: a loop word, a search tool and `kill` anywhere in one command | a search saved to a file and read back by a later command (`pgrep x > f; kill $(cat f)`), a search inside `$( )` after a substitution nested two deep in it (`pids=$(cd "$(dirname "$(pwd)")" && lsof -ti :3000); kill $pids`), and any other spelling: the office text is the guard there |

Measured against claude 2.1.352 with `claude -p --settings`, a `cal` deny standing in for `pkill`
so the probe sent no signal; the hook was measured by refusing `echo pkill`. The hook is inline in
the settings, not a script, because dispatch copies the file verbatim and there is no path it could
name that holds on every clone. It reads the command field only, so a description or a working
directory that mentions pkill does not trip it, and it refuses when it cannot check (no `python3`,
unreadable input) rather than waving the command through. The price is that a command which merely
mentions these words is refused too: a commit message (`git commit -m '...'`), a heredoc body, an
`echo`. The refusal says the way through: write the text to a file with the file tool, never a
shell heredoc, and pass the file (`git commit -F <file>`). A search can spell the word as a regex
class (`grep 'pk[i]ll'`), which suits only a pattern, never text that has to read as written.

It reads each pipeline on its own, so `pgrep` in one command and `kill "$p"` in the next
(`pgrep -f x && kill "$p"`, `kill "$p"; sleep 1; pgrep -P $$`) pass. A loop is the exception: once a
command holds a loop word and a search tool, `kill` anywhere in it is refused, even as a later
command after the loop's `done` (`lsof -i :4321 | while read l; do echo "$l"; done; kill "$p"`),
so split that into two calls. A search inside `$( )`, `<( )` or an open backtick pair is the
other exception, when at most one level of nested `( )` comes before it within the substitution:
`kill` anywhere in that command is refused, so `pids=$(pgrep -f zsh); kill $pids` and
`mapfile -t pids < <(pgrep -f zsh); kill "${pids[@]}"` cannot slip past by saving the search to a
variable first. A search after a closed backtick pair (`` x=`date`; ps aux; kill "$p" ``) is not
in one and passes. For this exception `kill` counts only as a word of its own, so
`tmux kill-session` and `--kill-after` do not, and `ps` after a dot (`*.ps`) is a file name, not a
search. Accepted false refusals, all failing safe, each passing once the search and the `kill` go
in separate calls:
`for c in $(docker ps -q); do docker kill $c; done` and `docker kill $(docker ps -q)`, which
signal containers, not host processes; an own-PID kill sharing a command with an unrelated search
in a substitution, such as `kill "$p"; echo $(ps -p "$p" -o comm=)`,
`` kill "$p"; test -z "`pgrep -P $$`" ``, `n=$(lsof -ti :3000 | wc -l); kill "$p"` or
`diff <(ps aux) f; kill "$p"`. A substitution with no `kill` in its command passes
(`for p in $(pgrep -P $$); do echo $p; done`). A `-1` is refused only as a target: as the signal
before a PID (`kill -1 "$p"`, which is SIGHUP) it passes. `kill $(cat "$pidfile")` passes, since
a pid file is how a hand keeps a PID it started.
`tests/kill-guard.test.bash` holds both guards in every office, in a rendered errand's settings,
and the hook's verdicts.

Only claude reads these files. Every other harness launches on its own autonomy flag with no
settings file, so there the office text is the only guard.

## Folder trust

A directory claude has never seen raises a separate trust dialog, which no permission setting
suppresses. Claude keys trust to the git repository (the main working tree), so every worktree of a
trusted repository is covered, but a trusted ancestor directory is not honoured: the household
grants per repository, not per parent. A holding somewhere untrusted will stall every hand on its
first launch, so `bin/reeve-doctor` checks for this and says so. Roots the liege lists in
`config/trusted-roots` (absolute paths, one per line, whole-line `#` comments) let dispatch make
that per-repository grant itself for any repository under one, and refuse if the grant did not hold.
`/`, the home directory and its ancestors are refused as too broad; `reeve-trust --roots` and
`bin/reeve-doctor` name every skipped line and why. The same holds for every directory a hand is
given beside its copy (its errand directory in the reeve home, a sibling holding): one inside an
untrusted git repository stalls the hand at startup too, so dispatch checks, grants under a root,
or refuses for each of those as well, and `bin/reeve-doctor` reports the home's trust when the home
is kept under git.
