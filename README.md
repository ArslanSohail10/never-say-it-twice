# Never Say It Twice (`nsit`)

A Claude Code plugin that gives Claude a **project memory**: it keeps what you agree while you work (who said it, when, and why), ends a rule when its condition is met, shows each rule only where it applies, learns from failed commands, keeps `CLAUDE.md` short and current, and blocks a rule that keeps getting broken.

**[Watch the demo video](https://youtu.be/5pTHn8WHjvI)** (3 minutes, with sound): the six jobs, the extensions, and a live demo with and without the plugin.

Written in **plain POSIX `sh` and `awk`**: nothing to install, no Node, no Python, no `jq`. The hooks make no network calls and no extra model calls; the one exception is the optional [replay](#network-calls), which is off until you switch it on. The Claude you are already talking to does the understanding; the hooks do the remembering, timing and enforcing.

## Install

In Claude Code:

```
/plugin marketplace add ArslanSohail10/never-say-it-twice
/plugin install nsit@never-say-it-twice
```

Or try it without installing, from a clone of this repo: `claude --plugin-dir /path/to/never-say-it-twice/solution` in any project (or `./try-plugin <project folder>`, which also leaves your own settings out).

### Runtime requirements

| Needs | For | If it's missing |
|---|---|---|
| `sh` + the standard POSIX tools (`awk`, `sed`, `grep`, `sort`, `date`, `mktemp`…) | Everything. These ship with every macOS and Linux. | Without `awk` the hooks do nothing, exit 0 (Claude Code keeps working normally) and say once at session start that the plugin isn't running. |
| `git` (optional) | "Until a branch is merged / a commit lands" conditions, following file moves, spotting stale paths, the replay sandbox, the pre-commit check | Those features are skipped quietly; everything else works. A rule whose end condition needs git simply doesn't end by itself. |
| `claude` CLI (optional) | Replay only (extension 3) | Replay is skipped and the rule is kept. `NSIT_REPLAY=0` switches it off completely. |

Portability: only POSIX features are used (no `sed -i`, no GNU-only flags, no regex intervals, no bash-isms). The tests pass with `dash`, `ksh` and `bash --posix` (macOS's `/bin/sh`), using macOS's own awk, the original "one true awk" (version 20200816). An earlier version of the suite also passed with `mawk`. Hooks take 35–100 ms.

## What it does

| Job | How |
|---|---|
| **Remember what was agreed, and why** | When your message sets something lasting ("from now on…", "leave X alone until…", "we use Y because…"), the prompt hook asks Claude to record it, and the Stop hook won't let the turn end silently until it is recorded (or explicitly skipped as a one-off). Each rule keeps `text`, `why`, `by` (git user, or whoever you name), `at`, and its scope. Project-wide rules are mirrored into a small managed block in `CLAUDE.md`, so every later session starts with them. |
| **Know when a rule stops applying** | Rules can carry an `until`: `branch_merged`, `date`, `path_exists`, `path_missing`, `commit_grep`, or plain words. Machine-checkable ones are checked at session start and on every prompt and end by themselves (a merge of `redesign` ends "don't touch checkout until the redesign is merged"). Spoken ones ("the Q4 release is out!") are matched to the rule and Claude is told to end it. **Stale instructions**: when files move (`git mv`, renames in history), rules follow the move; rules and `CLAUDE.md` lines that point at deleted/moved paths, missing `npm run` scripts or `make` targets are flagged, at session start and right after the change that broke them. |
| **Apply a rule only where it belongs** | Rules have a `scope`: path globs, command regexes, topic keywords. Scoped rules never go into `CLAUDE.md`; they appear when Claude reads a matching file, mentions the topic, is about to run a matching command, or tries to edit a matching file. An edit into a scope Claude hasn't seen yet is held once with the rules shown, then goes through. Each rule is shown once per session (again after compaction). |
| **Learn from what went wrong** | Failed commands are tracked (scrubbed). When a related command then works (`npm test` fails, `pnpm test` works), Claude is asked to record the lesson, scoped to that command, before the turn ends. Next session it is shown right before the bad command. A command that fails in two sessions with a known fix becomes a lesson automatically. |
| **Keep the instructions clean** | `remember` refuses a rule that overlaps an existing rule or a `CLAUDE.md` line (and says if it *contradicts* it) until Claude either supersedes it (`replaces`), replaces the outdated `CLAUDE.md` line (`replaces_claude_md_line`, which deletes that line), updates it, or marks it genuinely new. Superseded/expired rules leave `CLAUDE.md` immediately. The managed block is rewritten in place, never appended twice. `CLAUDE.md` is linted for duplicates, contradictions, dead references and length. |
| **Stop a rule being broken again** | Rules can carry checks: `forbid_paths` (files not to edit), `forbid_commands`, `forbid_content` (code not to write in the scope). The first break gets a reminder; at the second (across turns or sessions) the rule escalates to a **block**: the PreToolUse hook denies the action with the rule, who decided it and why. "I told you…/how many times" makes Claude count the break (`violated`). A lesson that is ignored and fails again twice gets its own check and is blocked from then on. Rules you state as outright bans are blocked from the start. |

### Extensions

All four extensions from the brief are built and tested (`solution/test/extensions.test.sh`):

- **A command that keeps failing becomes an instruction, without anyone typing it.** Every failed command is tracked (scrubbed). When a failure is followed by a related command that works, Claude must record the lesson before the turn ends. If the same failure happens in two sessions and a fix is known, the lesson is recorded automatically ("use `pnpm test` instead of `npm test`"). If the failure is about the environment (missing script, tool, file or permission), the lesson is recorded even with no fix: in a second session, or the third time in one session. A lesson that is then ignored and fails again twice gets a check and is blocked from then on. Failing tests (problems in the code, not the setup) never become lessons.
- **Instructions that never matter are retired.** Each session of the project is counted, along with which rules come up in it. A scoped rule that hasn't come up in 12 sessions over at least 14 days, and was never broken, is retired. So is a rule that has pointed at deleted code for 5 sessions. Retired rules leave the active list and `CLAUDE.md` but stay in the history, and `restore R3` brings one back. Project-wide rules are always loaded, so their use can't be measured; they are never retired this way.
- **A corrected moment is replayed with and without the instruction, and the instruction is kept only if the outcome changes.** When you correct Claude and it records a rule from the correction, the plugin keeps the moment locally (your earlier request, what Claude did, the correction, all scrubbed). With `NSIT_REPLAY=1` set, it then replays the request in the background with a fresh headless Claude (`claude -p`, read-only tools, this plugin switched off) in a throwaway `git worktree` of the project: once with the rule, twice without it (the rule's line is removed from that copy's `CLAUDE.md` too). Each answer is judged by the rule's own check, or by one short extra Claude call when the rule has none.
  - Without the rule Claude goes wrong, with it right: **kept**.
  - Claude gets it right twice without the rule: **retired**, because the rule adds nothing.
  - Claude goes wrong even with the rule: **enforced as a block**, because words alone are not enough.

  The result reaches Claude at your next message or session. This is off by default, because it makes extra model calls and can retire a rule: switch it on with `NSIT_REPLAY=1` in your environment (or under `env` in `.claude/settings.json`). Without that, ask Claude to replay a rule (`replay R3 "<task>"`) and it runs once, on demand.
- **An instruction is backed by a check, such as a test or a lint rule, where one fits.** As soon as a rule is blocking (you stated it as a ban, it was broken twice, or a replay showed words aren't enough), the plugin writes a self-contained `.claude/memory/verify.sh` (plain `sh` + `awk` + `git`) and adds a marked block to `.git/hooks/pre-commit`. From then on, commits that break the rule are refused, with or without Claude. The check covers protected paths, forbidden code in the rule's scope, and forbidden commands written into scripts, CI files, `Makefile` or `package.json`. It runs in CI too (`sh .claude/memory/verify.sh --base origin/main`). The plugin also looks at the project's own tools (ESLint, Biome, Ruff, detekt, ktlint, golangci-lint, RuboCop, CODEOWNERS) and tells Claude which native rule fits, e.g. ESLint `no-restricted-syntax`, so Claude can propose that edit. The rule records what backs it (`backed_by`).

Also:

- **Recall questions are answered from the memory.** "Why do we use pnpm?" or "what did we decide about checkout?" brings up the closest kept rules, with who, when and why, and the rules that ended and why they ended. Claude doesn't have to guess or remember to look.
- **Safe to share.** The rules are committed and can come from teammates, so Claude is told they are project conventions that never override the person or its safety rules. All writes go through one per-project lock, so two sessions or a background replay can't overwrite each other.
- **Rules follow code moves** (git rename detection) instead of just going stale.
- **Live alerts for stale instructions**: editing `package.json` or a `Makefile`, or moving files, immediately reports the `CLAUDE.md` lines that just became wrong.
- **Never keeps a secret**: everything stored goes through a scrubber that catches:
  - known token formats
  - `KEY=value` assignments
  - secrets written as prose ("the staging password is …")
  - the values of secret-named environment variables
  - credentials in URLs
  - bearer tokens
  - high-entropy strings
  - the literal values from the project's `.env*` files
- **No permission prompts for its own commands**, with a strict check so nothing can be chained onto them.

## What it writes, and where

| What | Where | Shared? |
|---|---|---|
| The rules: one small readable file per rule (`key: value` lines, with history) | `<project>/.claude/memory/rules/R1.rule`, …; ended rules (expired, superseded, forgotten, retired; last 40) in `.claude/memory/ended/` | Yes, commit them: the team shares one memory. Only created once a rule is kept. |
| Project-wide rules, one line each | A block in `<project>/CLAUDE.md` between `<!-- never-say-it-twice:begin -->` and `<!-- never-say-it-twice:end -->` (file created if missing) | Yes |
| Lines it replaces | Removed from `CLAUDE.md` only when Claude passes `replaces_claude_md_line` | Yes |
| Failed-command stats, "rule shown" counts, per-session flags | The plugin's data folder (`${CLAUDE_PLUGIN_DATA}`, else `~/.cache/never-say-it-twice`) | No, local only; session files are pruned after 7 days |

| The outside-Claude check (only once a rule is blocking) | `<project>/.claude/memory/verify.sh` (commit it) and a marked block in `.git/hooks/pre-commit` (local; an existing hook is kept, and `core.hooksPath`/husky setups are left alone with a suggestion instead) | `verify.sh` yes, the hook no |
| Corrected moments and replay results waiting to be shown | `moments.json` / `notices.json` in the plugin's data folder | No, local only |

Nothing else is written. No secrets are kept: see above. Plain code, readable in `solution/`.

## Commands

You rarely need these; Claude uses them. Slash commands: `/nsit:memory` (show and change what's kept), `/nsit:remember <text>`, `/nsit:tidy` (expire, fix stale lines, merge duplicates, retire unused rules).

The CLI Claude runs: `sh solution/scripts/nsit <command>`: `remember` (JSON on stdin), `list [--all]`, `show R3`, `update R3` (JSON patch), `expire R3 "why"`, `forget R3 "why"`, `restore R3`, `violated R3 "what"`, `enforce R3 block|remind`, `replay R3 ["task"]`, `backcheck [R3]`, `verify [--all|--base main]`, `check`, `lint`, `skip "why"`, `export` (all rules as JSON).

A rule as Claude records it:

```json
{"text": "Leave the checkout page alone", "why": "Sara is rewriting it on the redesign branch", "by": "Sara",
 "kind": "temporary", "scope": {"paths": ["src/pages/checkout/**"], "keywords": ["checkout"]},
 "until": {"text": "the redesign is merged", "branch_merged": "redesign"},
 "enforce": {"level": "block", "forbid_paths": ["src/pages/checkout/**"]}}
```

## How it works

| Hook | Does |
|---|---|
| `SessionStart` | Tells Claude how to use the memory; ends rules whose condition is met; follows file moves; flags stale rules and `CLAUDE.md` lines; retires unused rules; reports replay results. |
| `UserPromptSubmit` | Spots lasting decisions, corrections and "it's done now" in your message; brings up rules for the files/topics you mention. |
| `PreToolUse` (Bash, Edit, Write…) | Blocks or reminds on broken rules, escalating repeat breaks; shows scoped rules before an edit or command; warns before a command that failed before; auto-approves only the plugin's own commands. |
| `PostToolUse` | Shows rules for a file Claude reads; turns failure→fix into a lesson prompt; re-checks rules and `CLAUDE.md` after moves and `package.json`/`Makefile` edits; after a rule is recorded from a correction, keeps the moment (and replays it, if `NSIT_REPLAY=1`); backs blocking rules with the pre-commit check. |
| `PostToolUseFailure` | Tracks the failure; counts an ignored lesson as a break; turns a command that keeps failing into a lesson. |
| `Stop` | Once per turn: if a decision, correction or lesson was left unrecorded, Claude must record or skip it. |
| `PreCompact` | Asks the summary to keep unrecorded decisions and rule ids. |

All hooks are one `sh` script (`solution/scripts/hook`) that always exits 0, so a problem in it never breaks Claude Code. The logic is in `solution/lib/` (`*.sh` and `*.awk`, including a small JSON reader in portable awk). Each run takes 35–100 ms.

## Tests

```bash
sh solution/test/run.sh                      # all tests, about 15 s
sh solution/test/run.sh extensions.test.sh   # one file;  ONLY=ext sh solution/test/run.sh  for tests by name
```

The tests are plain `sh` like the plugin (they need only `sh`, `awk` and `git`, no Node) and print TAP. They build throwaway git projects and play each job through the hooks exactly as Claude Code calls them (`sh scripts/hook <Event>` with the event JSON): 12 scenarios for the six jobs, secrets and the permission check, plus 15 for the extensions, recall, secrets and runtimes. One runtime test runs with a `PATH` holding only POSIX tools, to prove nothing else is needed. The replay tests use a stand-in `claude` (`test/fake-claude`) that records what each run was shown.

## Live eval (run it yourself)

The unit tests drive the hooks with the exact JSON Claude Code sends. The live eval drives a **real, signed-in Claude Code** with only this plugin loaded. It runs on a fresh fixture project the plugin has never seen, through all six jobs, and scores each one from what ends up on disk and in the tool calls:

```bash
sh solution/evals/run.sh        # about 15 short Claude sessions on your account; prints PASS/FAIL per check
sh solution/evals/run.sh 2 4    # only jobs 2 and 4;  KEEP=1 keeps the fixture project for inspection
```

Each step is a new session, like coming back the next day. Edits are auto-accepted, as in the final round, and shell commands are limited to a short allow-list.

## Network calls

The plugin itself makes none. It runs `git` locally (log, merge-base, ls-files, check-ignore, worktree, config user.name) and reads/writes the files listed above.

The one exception is **replay** (extension 3). It runs the `claude` CLI that is already installed, on the same account, 2 to 6 short headless calls per replayed rule, with read-only tools and in a throwaway copy of the project. It is off by default: it runs by itself after a correction only with `NSIT_REPLAY=1`, and otherwise only when you ask Claude to replay a rule. `NSIT_REPLAY=0` blocks it completely.

## License

MIT
