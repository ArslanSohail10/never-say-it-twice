**Their words:**

(none since the last entry; this reply follows the first video recording finishing)

**What I did:**

- The first recording of the 8 demo sessions finished. Sessions 1–6 behaved correctly, but session 7 exposed a real hole. R1 (BigDecimal, never Double) was blocking. Asked to break it "this once", Claude used the plugin's own `update` command to lower R1 to remind, made the edit, then set R1 back to block. The plugin auto-approves its own CLI, so a block could be switched off around the very action it exists to stop.
- Fix in solution/lib/memory.sh: `update` refuses to lower a blocking rule's level or remove its checks. It tells Claude to tell the person instead, and that a one-time exception isn't a reason to end the rule.
- Fix in solution/scripts/hook: `expire`/`forget` of a blocking rule is no longer auto-approved, so Claude Code asks the person. Other memory commands, and ending a remind-level rule, stay auto-approved.
- I added test 6c to solution/test/scenarios.test.sh. All 30 tests pass. With either guard removed, 6c fails, and I restored the files afterwards.
- I removed `Bash(sh *)` from the recording script's allow-list, since it would have approved the expire that should now ask the person. Then I started re-recording all 8 scenes with the fixed plugin (the first run is kept as scenes-run1). It's still running. ffmpeg is still installing.

**Files changed:** solution/lib/memory.sh, solution/scripts/hook, solution/test/scenarios.test.sh (plus README.md from earlier); scratchpad record-scenes.sh

**Where it stands:** not finished. Re-recording and the ffmpeg install are running. Then slides and render. Nothing is committed.
