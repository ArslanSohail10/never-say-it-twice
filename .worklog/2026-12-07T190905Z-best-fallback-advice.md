**Their words:**

what is the best way to fallback for this?

**What I did:**

I gave my recommendation without running anything. To check the extensions now: use a temporary Node in the session scratch folder and run the existing test suite unchanged. It's the fastest, it covers all four extensions plus the job tests and the new job 6 test, it uses no Claude sessions, and it installs nothing. For the longer term: the plugin was ported to plain sh, but its tests still need Node. Porting the tests to sh would make them run anywhere the plugin runs, but it's the most work. A live eval for the extensions costs Claude sessions and is flakier.

**Files changed:** none

**Where it stands:** waiting for them to pick an option. The job 6 fix is still uncommitted.
