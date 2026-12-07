**Their words:**

> [pasted: a reply from Claude Code on their Mac saying solution/evals/ only has run.js (the Node eval), that it did not run it because it uses about 12 real claude -p sessions and can take long, and asking which run.js command to use, about 12 lines]

**What I did:**

- I checked GitHub: `main` has `solution/evals/run.sh` and no `run.js` (removed in the sh port). Their Mac has an older copy from before the port, so I told them to update it (git pull, or download the ZIP again), not to use run.js (it needs Node, which they do not have), and which command to give their local Claude Code. I agreed with its caution about quota and time and suggested starting with two jobs.

**Files changed:** none (this entry only)

**Where it stands:** Waiting for them to update their copy and run the eval.
