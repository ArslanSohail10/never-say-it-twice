**Their words:**

lets fix the bigdecimal thing before recording so the video is clean

**What I did:**

- In ~/AndroidStudioProjects/ProxifyHackathonDemo, I made the rates BigDecimal end to end, so a "never Double" rule doesn't clash with the existing code on camera:
  - CurrencyRateResponse.rates is now Map<String, BigDecimal>.
  - The simulated rates use an exact decimal jitter (Random.nextInt steps) instead of Random.nextDouble.
  - The repository uses the rate directly instead of `BigDecimal(rate)` from a Double.
  - CurrencyRepositoryImplTest builds its sample response with BigDecimal("0.92") and BigDecimal("0.78").
- No Double or Float is left in app/src. `assembleDebug` succeeds. The unit tests still fail to compile with exactly the same five errors as before (the old Resource mismatch in CurrencyRepositoryImplTest), which I left on purpose as the realistic failure for scenario 4.
- I committed it in the demo project as eafad38 "Rates are BigDecimal end to end, no floating point".
- The third trial that's still running in the background cloned the project before this change, so its BigDecimal results reflect the old code.

**Files changed:** in the demo project: app/src/main/.../data/CurrencyApiService.kt, app/src/main/.../data/CurrencyRepositoryImpl.kt, app/src/test/.../data/CurrencyRepositoryImplTest.kt (committed there). None in this repo.

**Where it stands:** done for the demo project. The trial 3 results are pending, and the plugin changes in this repo are still uncommitted.
