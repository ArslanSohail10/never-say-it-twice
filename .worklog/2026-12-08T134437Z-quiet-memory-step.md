**Their words:**

yes tone it down and rerun the trial

**What I did:**

- I found why the memory step leaked into answers in the Android trial. The Stop hook told Claude to "keep your reply short", so Claude wrote a new message about memory. Both nudges in the trial were also false alarms.
- solution/scripts/hook:
  - Commands refused by Claude Code (needs approval, denied, sandbox-blocked, the person said no) are no longer recorded as failures. They never ran, so there's no lesson.
  - The Stop reason now says to do the memory step quietly: no "nothing recorded", no summary, and one short line only if a rule was saved.
- solution/lib/signals.awk: request-only phrases ("do not change any code", "don't change anything,", "no changes") no longer count as a lasting rule. Rules like "don't touch anything in src/api" and "do not change any code in the payments module" still do. I checked these against 7 messages.
- I added tests 4c (a permission refusal isn't a lesson) and 1b (a request-only phrase isn't a rule, and the Stop reason is quiet) to solution/test/scenarios.test.sh. All 29 tests pass, and `./check` has no FAIL. With each fix removed, its new test fails, and I restored the files afterwards.
- I started the Android trial again on a fresh clone, in the background. It's still running.

**Files changed:** solution/scripts/hook, solution/lib/signals.awk, solution/test/scenarios.test.sh

**Where it stands:** not finished. The trial is running. Nothing is committed.
