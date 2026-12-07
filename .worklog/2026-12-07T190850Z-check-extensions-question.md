**Their words:**

no can we check extensions as well?

**What I did:**

I looked at how the four extensions are tested. Only solution/test/extensions.test.js covers them, it needs Node, and this Mac has none. The live eval run.sh doesn't cover them. I asked how to check them (a temporary Node in the scratch folder, brew install node, live eval scenarios, or porting the tests to sh). They closed the question to clarify first. I ran nothing and changed nothing.

**Files changed:** none

**Where it stands:** waiting for them to clarify what they want checked and how. The job 6 fix is still uncommitted, as they said not yet.
