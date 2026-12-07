**Their words:**

> zsh: command not found: node

**What I did:**

- They tried to run the live eval and their Mac has no Node.js. That also means a scoring machine might not have it, in which case the plugin only fails gracefully and does nothing.
- I checked whether the native `claude` binary (built with Bun) could run the plugin's JavaScript without Node using `BUN_BE_BUN=1`: it can't, it just starts Claude Code. So there is no zero-install way to run it.
- No code changed. I gave them the commands to install Node so they can run the eval, and suggested asking the organizers whether Node will be on the scoring machine.

**Files changed:** none (this entry only)

**Where it stands:** Waiting for them: install Node and run `node solution/evals/run.js`; ask the organizers about Node on the scoring machine.
