**Their words:**

> can we add more extensions?
>
> * Turn a command that keeps failing into an instruction, not only what the person types.
> * Retire instructions that never matter.
> * Replay a corrected moment with and without an instruction, and keep it only if the outcome changes.
> * Back an instruction with a check, such as a test or a lint rule, where one fits.

**What I did:**

- Failing commands: I made a command that keeps failing with an environment-type error (missing script, tool, file, permission) become a lesson by itself, in a second session or the third time in one session, even when no fix was found. The earlier "failed in two sessions with a known fix" path now uses the same helper.
- Retiring: I added per-project session counting (local) and retire scoped rules that never came up in 12 sessions over 14+ days, and rules that pointed at missing code for 5 sessions. Added `restore R3`.
- Replay: I added `lib/replay.js`. When a rule is recorded in a turn where the person corrected Claude, the hook keeps the moment locally (earlier request, last action, correction, scrubbed) and starts a background replay: headless `claude -p` with read-only tools and the plugin switched off, in a throwaway git worktree, once with the rule and twice without (its CLAUDE.md line removed there too). Verdicts: kept, retired, enforced as a block, or inconclusive. Results reach Claude at the next message or session. Also `replay R3 "task"` on demand.
- Checks: I added a self-contained `scripts/verify.js` that the plugin copies to `.claude/memory/verify.js`, a marked block in `.git/hooks/pre-commit`, and `backcheck` / `verify` commands. Blocking rules are backed automatically; the plugin also detects ESLint, Biome, Ruff, detekt, ktlint, golangci-lint, RuboCop and CODEOWNERS and tells Claude which native rule would fit.
- I moved the test helpers into `test/helpers.js`, added `test/extensions.test.js` (7 tests) and a stand-in `test/fake-claude.js` for replay. All 17 tests pass, `./check` says "All good", and `claude plugin validate` passes. I updated the README (extensions, what it writes where, network calls: replay uses the installed claude CLI, off with NSIT_REPLAY=0) and the tidy skill.
- The replay against a real signed-in Claude is untested here; only the stand-in was used.

**Files changed:** README.md, solution/lib/{usage,ops,store,replay,backcheck}.js, solution/scripts/{hook,nsit,verify}.js, solution/skills/tidy/SKILL.md, solution/test/{helpers,scenarios.test,extensions.test,fake-claude}.js

**Where it stands:** Done and pushed to the private repo. A live try with ./try-plugin (including one real correction to see the replay) is still needed, plus the demo video and submission before Wed 9 Dec 09:00 CET.
