**Their words:**

Do you want me to fix it the same way as job 4: find the proper fix, check it locally, then re-run job 6 live

**What I did:**

They quoted my question back to me, and I took it as a yes.
- I found the cause in the plugin. Breaks of a rule are only counted when the rule has a `forbid_command` pattern, and the guidance asks for one only when something is "forbidden outright" (level block). "Use pnpm instead of npm" was saved as a preference with no check, so `npm install` was never linked to it and never escalated. The missing npm on this Mac only made each command fail afterwards. It didn't decide the result.
- Fix in solution/lib/memory.sh: when a rule prefers one tool over another of the same family ("use X instead of / rather than / over / not Y", "never Y"), `remember` now adds a `forbid_command` for Y. It keeps the rule's level, so a break is reminded first and blocked after 2. The pattern only matches Y when it's run as a command, not when it's just mentioned. A note in the save output says so.
- solution/lib/state.sh: I moved the tool-family list into one shared `TOOL_FAMILIES` variable, used both here and by `cmd_related`.
- solution/scripts/hook: I added a guidance sentence asking Claude to add a remind-level check for "use X instead of Y" rules the parser can't catch.
- I made a mistake on the way: an apostrophe in an awk comment broke the shell quoting. I caught it with `sh -n` and fixed it.
- I checked it locally: 14 phrasings, including the 2 job 4 lessons and a plain "Use pnpm for installs", all inferred correctly. The command pattern matched npm/`sudo npm`/`&& npm` and didn't match pnpm, npx, npm-check or "npm" inside a commit message. An end-to-end hook simulation went break #1 → reminded, break #2 → denied with level block, and pnpm stayed allowed. `./check` has no FAIL.
- I added a regression test to solution/test/scenarios.test.js. I couldn't run it because there's no Node on this Mac. I replayed its steps in shell and they behave as it expects.
- I started the live re-run of job 6 in the background. It's still running.

**Files changed:** solution/lib/memory.sh, solution/lib/state.sh, solution/scripts/hook, solution/test/scenarios.test.js

**Where it stands:** not finished. I'm waiting for the live job 6 run. Nothing is committed yet.
