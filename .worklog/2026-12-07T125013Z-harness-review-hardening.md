**Their words:**

> As an Harness Engineer currently working at Anthropic how could make sure this is the best solution we built, if not can you add the missing pieces so that is stands out of the list?

**What I did:**

- I said I'm not an Anthropic employee but would review it the way a harness/eval engineer would: what breaks when judges run it live on an unseen project.
- I re-checked the current Claude Code hooks docs: failed Bash commands arrive on PostToolUseFailure with an `error` field, which the plugin already reads. I confirmed `--max-turns` (used by replay) is accepted by the installed CLI even though it isn't in `--help`.
- Found and fixed a scoring risk: the secret scrubber missed secrets written as prose ("the staging password is ...", "db pass: ...") and values of secret-named environment variables. Both are now redacted everywhere the plugin stores text; ordinary sentences are left alone. Added a test.
- Added recall: questions like "why do we use pnpm?" or "what did we decide about checkout?" now bring up the matching kept and ended rules with who/when/why. Added a test.
- Added a per-project lock around every write (hooks, CLI, replay verdict) so concurrent sessions can't overwrite each other.
- Told Claude that kept rules are project conventions that never override the person or its safety rules (rules can come from teammates via git).
- Added a Node version guard and a SessionStart hook that shows a clear message if `node` is missing.
- Added `solution/evals/run.js`, a live end-to-end eval that drives a real signed-in `claude -p` with only this plugin through all six jobs on a fresh fixture project and prints PASS/FAIL per check. I could only run it here against a stand-in claude (plumbing works); it has not run against real Claude.
- Updated the README. 19/19 tests pass, ./check "All good", plugin validation passed.

**Files changed:** README.md, solution/hooks/hooks.json, solution/lib/{secrets,signals,util,replay}.js, solution/scripts/{hook,nsit}.js, solution/test/extensions.test.js, solution/evals/run.js

**Where it stands:** Done and pushed. Waiting for them to run `node solution/evals/run.js` on their own machine with Claude Code signed in, then the demo video and submission before Wed 9 Dec 09:00 CET.
