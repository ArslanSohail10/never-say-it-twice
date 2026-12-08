**Their words:**

(none since the last entry; my usage limit reset and I continued the video work)

**What I did:**

- The fourth recording is clean. Sessions 1–6 are correct. In session 7, the first break went through because the person explicitly allowed it, and it was counted (violations 1). In session 8, the second break was blocked: R1 escalated to block after 2 breaks, Claude's attempt to change R1 was refused by the new guard, and Claude handed the decision to the person.
- The full live eval I started before the limit ran into the usage limit after job 1 (every later session made 0 tool calls), so its 6/14 says nothing about the plugin. I started the full eval again after the reset. It's still running.
- I built the video as a self-playing HTML slideshow (scratchpad never-say-it-twice-demo.html), 14 slides, 157 seconds. It has a title, what you see, each of the six jobs with its acceptance criterion, the real prompt and answer and the rule file, jobs 4 and 5 from the live eval, the extras (four extensions plus hardening), proof (tests, eval), and install commands. It waits for Space, then plays by itself with a progress bar. No ffmpeg or Python.
- I checked the layout with headless Chrome screenshots and fixed what I found: slides captured mid-fade, a command and its output on one line, too-small terminal text, a half-empty extras slide (bigger, plus a caption that the extensions are built and covered by tests), and the slide 11 wording, now matching the real error and output lines.

**Files changed:** scratchpad never-say-it-twice-demo.html and preview screenshots. No repo files in this step.

**Where it stands:** not finished. Waiting for the eval re-run so the "15/15" on the proof slide and the job 4/5 slide is true for the current plugin. Then the user records the slideshow with macOS screen recording. The plugin and README changes are still uncommitted.
