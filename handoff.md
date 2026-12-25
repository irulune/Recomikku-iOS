# Handoff: Recomikku for iOS

PR #2, branch `recom-for-you`. Android reference: irulune/recomikku, `app/src/main/java/eu/kanade/tachiyomi/ui/foryou/`.

## Owner’s prompts, in order
1. “Create an IOS version of recomikkon (my repo). use swiftui and uh for the sources ask me questions”
   Answers: same extensions (build on TachiyomiAzIOS); sideload (AltStore / SideStore); everything in the Android app.
2. “rebrand the app and work on these in a pr. commit everystep”
3. “do not check the build, go all out on building it then later we check it”
4. “port the rest. by the way before that actually, create handoff.md with prompts and missing features”

## Done (not build-checked)
Rebrand, For You (billboard, top shelf, preview, theme), Recom email sign-in, cloud library, finished-chapter sync, CI runner moved to macos-15.

## Missing features
- AniList sign-in
- Ratings
- Guided taste setup, storage and permission onboarding
- Explore
- Page-level and series-completed sync, sync of the existing library, AniList ids in sync and picks
- Adding cloud titles to the app library on an exact source match
- Four-tab layout, iPad layouts, app-wide theme
- AltStore source for this fork (the README link still points to upstream)

## Prompts for the next session
- “Check the build on PR #2 and fix every compile and lint error. Commit each fix.”
- “Port the missing features in handoff.md from the Android code, one commit each.”
- “Set up an AltStore source and release workflow for irulune/TachiyomiAzIOS.”
