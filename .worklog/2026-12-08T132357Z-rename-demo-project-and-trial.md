**Their words:**

yes lets rename and proceed further, i think picking something random and seeing if it gives the desired results matters the most and judge will perform similar operation

**What I did:**

- I checked that Android Studio no longer had the project open, then made a backup of the sources in a temp folder.
- I renamed ~/AndroidStudioProjects/RevolutInterviewSample to ProxifyHackathonDemo, including the package com.example.revolutinterviewsample → com.example.proxifyhackathondemo (source folders, package and import lines, namespace, applicationId), RevolutApp → DemoApp, the themes, app_name and rootProject.name. No "revolut" is left anywhere. I deleted the old build outputs.
- I built it with Android Studio's bundled JDK: `assembleDebug` succeeds and the APK's applicationId is com.example.proxifyhackathondemo. The unit tests don't compile, because CurrencyRepositoryImplTest expects a plain list where the code returns a Resource. The backup shows that was already broken before the rename (only the package line differs), so I left the project's code as it was.
- I set up git in the project, with a first commit of 67 files and no build outputs.
- I started a trial in the background, as a judge would run it: fresh headless Claude sessions with only the plugin loaded (same isolation as ./try-plugin), in a throwaway clone so the demo project stays clean. It covers a decision with its reason, recall in a later session, a rule that holds until a branch is merged, and a real failing test. The script is in the session scratchpad (android-trial.sh). It's still running.

**Files changed:** in ~/AndroidStudioProjects: the project renamed to ProxifyHackathonDemo (folder, package folders, 28 files edited, build outputs deleted, git set up). None in this repo.

**Where it stands:** not finished. The trial is running, and I'll show its results when it ends.
