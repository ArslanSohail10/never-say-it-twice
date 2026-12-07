**Their words:**

what is the best way to fallback for this?

i think lets convert to sh now it will be more generic?

**What I did:**

- I ported the Node test suite to plain sh, which needs only sh, awk and git. The new files are solution/test/run.sh (a runner that prints TAP), lib.sh (helpers that run the hooks and CLI exactly as Claude Code does and read JSON with the plugin's json.awk), fake-claude (the stand-in claude for replay, in sh), scenarios.test.sh and extensions.test.sh. I removed the four JS test files.
- Every JS test has an sh version with the same assertions. I split "ext 3" into its four replay cases (3a to 3d) so each runs in a clean environment. I also added "4b" for the silent-failure fix from earlier, which had no test. The job 6 preference test is now "6b". That makes 27 tests, all passing in about 15 s.
- I hit one bug of my own on the way. The hook helper's `_s` variable overwrote a test loop variable of the same name, because sh has no local variables. That made ext 2 fail. I renamed the helpers' variables with a `__` prefix (with perl, because macOS sed has no `\b`).
- To show the tests can fail, I broke the plugin four ways (empty error text, no tool-preference check, never escalate, the old Stop message). Each time the matching tests failed, and I restored the files afterwards.
- The suite passes under dash, ksh and bash. Under zsh, 2 tests fail, because zsh doesn't split unquoted words by default. zsh isn't a POSIX sh, so I left it.
- I updated README.md: how to run the tests, the test counts, and the file names. `./check` has no FAIL.

**Files changed:** solution/test/{run.sh,lib.sh,fake-claude,scenarios.test.sh,extensions.test.sh} (new), solution/test/{helpers.js,scenarios.test.js,extensions.test.js,fake-claude.js} (removed), README.md. Still uncommitted from before: solution/lib/memory.sh, solution/lib/state.sh, solution/scripts/hook.

**Where it stands:** done. I'm waiting for them to say whether to commit. Nothing is committed or pushed.
