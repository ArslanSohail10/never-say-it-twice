**Their words:**

> before we do that can we make sure this is correct?
>
> We didn’t fix a list of runtimes for the scoring machine. The safest choice is plain `sh`. If you use `python3`, `node` or `jq`, make your plugin check for it and fail gracefully. Also good to mention runtime requirements in your README.

**What I did:**

- I audited what the plugin needs at runtime: Node for all logic (hooks called `node` directly, so a machine without Node would have had every hook error), git optional (every call already degraded quietly), the claude CLI only for replay (already checked). No Python or jq.
- I added `solution/scripts/run.sh`, a plain POSIX sh launcher that every hook in hooks.json now goes through. Without `node` it drains stdin, exits 0, and only at SessionStart shows one message that the plugin needs Node.js 16+.
- I added `scripts/hook-entry.js` and turned `scripts/nsit.js` into a small entry (CLI body moved to `lib/cli.js`), both written in syntax any Node parses, so an old Node gets the same clear message instead of syntax errors.
- I guarded the git pre-commit block so it skips the check (never blocks a commit) without Node 16+. A test caught that my first version of that guard passed a boolean to process.exit and skipped the check on every Node; fixed.
- The tests now call hooks exactly as hooks.json does (through `sh run.sh`). I added tests for a machine without Node, with an old Node (stand-in reporting v12), and without git. 21/21 pass, ./check "All good", plugin validation passed, checked with dash as /bin/sh.
- I added a "Runtime requirements" table to the README.

**Files changed:** README.md, solution/hooks/hooks.json, solution/scripts/{run.sh,hook-entry.js,nsit.js,hook.js}, solution/lib/cli.js (moved from scripts/nsit.js), solution/lib/backcheck.js, solution/test/{helpers.js,extensions.test.js}

**Where it stands:** Done and pushed. Next: they run `node solution/evals/run.js` on their own machine with Claude Code signed in.
