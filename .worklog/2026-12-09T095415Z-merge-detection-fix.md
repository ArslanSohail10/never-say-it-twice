**Their words:**

> yes push the fix and cointnue with video after

**What I did:** I committed and pushed the (?i) fix to main. Then I ran job 6 again for the video, but I had reset the demo project to the wrong commit, so that run does not count. That run showed a second plugin bug: the "until redesign is merged" rule was still active after the merge. Two causes: git reads a date-only --since as "from the current time of day", which skips that day's earlier commits; and a fast-forward merge leaves no merge commit. I fixed both in solution/lib/memory.sh and extended test 2b, which fails on the old code. 31 of 31 tests pass (sh, dash), and I ran job 2 of the live eval. The second fix is not committed yet. The new video is not made.

**Files changed:** solution/lib/common.sh and solution/test/scenarios.test.sh (pushed); solution/lib/memory.sh and solution/test/scenarios.test.sh (not committed)

**Where it stands:** waiting for their yes to push the second fix. The video is not made and the form is not submitted.
