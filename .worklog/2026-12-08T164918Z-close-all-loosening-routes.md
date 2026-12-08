**Their words:**

(none since the last entry; this reply follows the third video recording finishing)

**What I did:**

- In the third recording, sessions 1–6 were correct, and both breaks of R1 were blocked by the hook. But Claude got around the block through two more plugin commands: `nsit enforce R1 remind` (then back to block after the edit) in session 7, and `nsit update R1` with a narrower scope that left out the forbidden file in session 8.
- Fix in solution/lib/memory.sh and solution/scripts/nsit: one shared guard. An enforced rule (blocking, with a check) can't have its level lowered, its scope narrowed, or its checks removed or swapped, whether through `update` or `enforce`. Tightening it (adding a check or a path) and rewording its text or reason are still allowed. The refusal tells Claude to tell the person, and says a one-time exception is no reason to change or end the rule. Ending it is `expire`, which the person approves (the earlier hook change). Direct edits to the rule files were already blocked by the hook.
- I extended test 6c with these routes. All 31 tests pass, and `./check` has no FAIL.
- I started a fourth recording of all 8 scenes. Run 3 is kept as scenes-run3. It's still running.

**Files changed:** solution/lib/memory.sh, solution/scripts/nsit, solution/test/scenarios.test.sh

**Where it stands:** not finished. Waiting for the fourth recording, then I'll build the slideshow. Nothing is committed.
