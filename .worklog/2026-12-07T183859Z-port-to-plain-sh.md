**Their words:**

> is it possible to do in plain sh?

> * A. Full port to `sh`: one version, runs anywhere. Best result if it lands, but riskiest on time.

**What I did:**

- I answered that it's possible with sh plus the standard POSIX tools (awk, sed, grep, git), explained the trade-offs, and offered three options; they chose the full port (A).
- I rewrote the plugin's runtime in POSIX sh and awk, keeping Claude's interface the same (same CLI commands, same JSON input, same hook behaviour):
  - `lib/json.awk`: a JSON reader in portable awk for hook input and the CLI's JSON.
  - `lib/lib.awk`: globs, word similarity, the secret scrubber (no regex intervals, which some awks mishandle), rule loading and descriptions.
  - `lib/common.sh`, `memory.sh`, `state.sh`, `extras.sh` plus small awk programs: storage, end conditions, staleness and CLAUDE.md lint, failures, retiring, replay, backcheck.
  - `scripts/hook`, `scripts/nsit`, `scripts/verify.sh`; hooks.json and the skills now call `sh`.
  - Storage changed from one JSON file to one readable `key: value` file per rule in `.claude/memory/rules/` (ended rules in `.claude/memory/ended/`); `nsit export` gives JSON.
- I deleted all Node runtime files. The tests stay in Node (development only) and now drive the sh engine; I adapted them to the new storage and POSIX regexes, and rewrote the runtime tests: one proves everything works with a PATH holding only POSIX tools, one covers a missing awk, one a missing git.
- Bugs found and fixed while porting: swapped arguments in a helper, an awk variable clashing with a function name, state paths set before the project was known (they wrote to `/usage.tsv` and `/failures.tsv` in my workspace; I deleted those), GNU-only `\|` in sed/grep, values passed with `awk -v` losing backslashes (now via ENVIRON), and one expression macOS's awk can't parse.
- To check macOS without a Mac, I built the One True Awk at the exact version macOS ships (20200816) from its GitHub source and ran the suite with it and with `bash --posix` as sh. 22/22 tests pass with dash+mawk and with bash+macOS awk. Hooks take 35-100 ms.
- I ported the live eval to `solution/evals/run.sh` (plain sh) so they can run it without Node; checked only against a stand-in claude.
- I accidentally edited two earlier work-log entries with a search-and-replace and reverted them before committing.
- Updated the README (runtime requirements, storage, commands), skills and plugin description. `./check` "All good", plugin validation passed.

**Files changed:** README.md, solution/.claude-plugin/plugin.json, solution/hooks/hooks.json, solution/skills/{memory,tidy}/SKILL.md, solution/scripts/{hook,nsit,verify.sh} (new; Node scripts removed), solution/lib/*.sh and *.awk (new; lib/*.js removed), solution/evals/run.sh (new; run.js removed), solution/test/{helpers.js,scenarios.test.js,extensions.test.js}

**Where it stands:** Done and pushed. Not yet run against a real signed-in Claude: they should run `sh solution/evals/run.sh` on their Mac (no Node needed now).
