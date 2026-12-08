**Their words:**

(none since the last entry; this reply follows the second Android trial finishing)

**What I did:**

- Second trial results: all four scenarios still behave correctly. Session 4 now shows the full test report, and the "needs approval" leak is gone. One line still leaked. After the merge, a reply began "Fine — nothing memory-worthy here anyway."
- Using the session's transcript and the plugin's session state, I found the cause. No nudge fired. Claude ran the plugin's `skip` on its own, called the CLI directly as `"…/nsit" skip …` without `sh`, got "This command requires approval", and mentioned it in its reply.
- Fixes in solution/scripts/hook:
  - The guide now says `skip` is only for when the plugin asks, never on Claude's own initiative, and never mentioned to the person.
  - The auto-approval of the plugin's own CLI also accepts the script called directly, quoted or not. The same safety checks still apply. I added tests for this to the permission test: a direct call is allowed, chained commands and a lookalike script name are not. All 29 tests pass.
- Also seen in this trial: Claude made the BigDecimal rule blocking, with a check on `Map<String, Double>`, which the existing API code already has. So a commit that touches that file would be refused until the code is converted. Claude said so in its reply. That's its judgement for a "never" rule, and I didn't change it.
- I started a third trial in the background. It's still running.

**Files changed:** solution/scripts/hook, solution/test/scenarios.test.sh (plus the earlier uncommitted changes to solution/lib/signals.awk)

**Where it stands:** not finished. The third trial is running. Nothing is committed.
