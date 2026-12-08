**Their words:**

(none since the last entry; this reply follows the second video recording finishing)

**What I did:**

- The second recording (with the "can't loosen a block" fix) showed the `update` refusal working, but both breaks of R1 went through. I found two causes:
  - My recording script reset the code with `git checkout -- .`, which also reset the committed memory, so session 8 started with R1 unbroken. I changed it to reset only `app/`.
  - A real plugin bug: one break was counted twice in one turn, once by the hook when the edit landed and once when Claude ran `violated R1` for the same edit. That escalated R1 to a block after a single real break.
- Fix in solution/scripts/nsit: `violated` checks the hook's per-turn record (via NSIT_SESSION) and doesn't count a break the hook already counted in this turn ("Already counted…"). A break in a later turn still counts.
- I added test 6d to solution/test/scenarios.test.sh. All 31 tests pass and `./check` has no FAIL. 6d fails without the fix.
- I started a third recording of the 8 scenes (the earlier runs are kept as scenes-run1 and scenes-run2). It's still running. ffmpeg is still installing (Homebrew is building dependencies).

**Files changed:** solution/scripts/nsit, solution/test/scenarios.test.sh; scratchpad record-scenes.sh

**Where it stands:** not finished. Waiting for the third recording and ffmpeg, then slides and render. Nothing is committed.
