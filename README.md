# Never Say It Twice (`nsit`)

A Claude Code plugin that gives Claude a **project memory**: it keeps what you agree while you work (who said it, when, and why), ends a rule when its condition is met, shows each rule only where it applies, learns from failed commands, keeps `CLAUDE.md` short and current, and blocks a rule that keeps getting broken.

No dependencies (plain Node, which Claude Code already needs), no network calls, no extra model calls: the Claude you are already talking to does the understanding, the hooks do the remembering, timing and enforcing.

## Install

```
/plugin marketplace add ArslanSohail10/never-say-it-twice
/plugin install nsit@never-say-it-twice
```

Or try it without installing: `claude --plugin-dir /full/path/to/solution` (or `./try-plugin ~/some-project` from this repo). Restart Claude Code after installing.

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

- **A command that keeps failing turns itself into an instruction**: failing in two sessions with a known fix creates a lesson rule with no one having to type anything.
- **Rules that never matter are retired**: local usage counts; scoped rules never shown in 30 days are offered for removal at session start and by `/nsit:tidy`.
- **Instructions backed by a check**: every forbid rule is enforced by a hook; ignored lessons get their check generated from their scope; `/nsit:tidy` proposes a lint rule/test where one fits.
- **Rules follow code moves** (git rename detection) instead of just going stale.
- **Live stale-instruction alerts**: editing `package.json`/`Makefile` or moving files immediately reports `CLAUDE.md` lines that just became wrong.
- **Never keeps a secret**: everything stored goes through a scrubber (known token formats, `KEY=value` assignments, URL credentials, bearer tokens, high-entropy strings, and the literal values in the project's `.env*` files).
- **No permission prompts for its own commands**, with a strict check so nothing can be chained onto them.

## What it writes, and where

| What | Where | Shared? |
|---|---|---|
| The rules (active + last 40 ended, with history) | `<project>/.claude/memory/rules.json` | Yes, commit it: the team shares one memory. Only created once a rule is kept. |
| Project-wide rules, one line each | A block in `<project>/CLAUDE.md` between `<!-- never-say-it-twice:begin -->` and `<!-- never-say-it-twice:end -->` (file created if missing) | Yes |
| Lines it replaces | Removed from `CLAUDE.md` only when Claude passes `replaces_claude_md_line` | Yes |
| Failed-command stats, "rule shown" counts, per-session flags | The plugin's data folder (`${CLAUDE_PLUGIN_DATA}`, else `~/.cache/never-say-it-twice`) | No, local only; session files are pruned after 7 days |

Nothing else is written. No secrets are kept: see above. Plain code, readable in `solution/`.

## Commands

You rarely need these; Claude uses them. Slash commands: `/nsit:memory` (show and change what's kept), `/nsit:remember <text>`, `/nsit:tidy` (expire, fix stale lines, merge duplicates, retire unused rules).

The CLI Claude runs: `node solution/scripts/nsit.js <command>`: `remember` (JSON on stdin), `list [--all]`, `show R3`, `update R3` (JSON patch), `expire R3 "why"`, `forget R3 "why"`, `violated R3 "what"`, `enforce R3 block|remind`, `check`, `lint`, `skip "why"`.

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
| `SessionStart` | Tells Claude how to use the memory; ends rules whose condition is met; follows file moves; flags stale rules and `CLAUDE.md` lines; offers to retire unused rules. |
| `UserPromptSubmit` | Spots lasting decisions, corrections and "it's done now" in your message; brings up rules for the files/topics you mention. |
| `PreToolUse` (Bash, Edit, Write…) | Blocks or reminds on broken rules, escalating repeat breaks; shows scoped rules before an edit or command; warns before a command that failed before; auto-approves only the plugin's own commands. |
| `PostToolUse` | Shows rules for a file Claude reads; turns failure→fix into a lesson prompt; re-checks rules and `CLAUDE.md` after moves and `package.json`/`Makefile` edits. |
| `PostToolUseFailure` | Tracks the failure; counts an ignored lesson as a break. |
| `Stop` | Once per turn: if a decision, correction or lesson was left unrecorded, Claude must record or skip it. |
| `PreCompact` | Asks the summary to keep unrecorded decisions and rule ids. |

All hooks are one script (`solution/scripts/hook.js`) that never throws into Claude Code; internal errors go to `errors.log` in the plugin's data folder. Each run takes ~30–60 ms.

## Tests

```bash
node --test solution/test/*.test.js
```

Builds throwaway git projects and plays each job through the hooks exactly as Claude Code calls them (10 scenarios, including secrets and the permission check).

## Network calls

None. The plugin runs `git` locally (log, merge-base, ls-files, check-ignore, config user.name) and reads/writes the files listed above.

## License

MIT
