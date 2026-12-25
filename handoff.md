# Handoff: Recomikku for iOS

PR #2, branch `recom-for-you`. Android reference: irulune/recomikku, `app/src/main/java/eu/kanade/tachiyomi/ui/foryou/`.

## Owner’s prompts, in order
1. “Create an IOS version of recomikkon (my repo). use swiftui and uh for the sources ask me questions”
   Answers: same extensions (build on TachiyomiAzIOS); sideload (AltStore / SideStore); everything in the Android app.
2. “rebrand the app and work on these in a pr. commit everystep”
3. “do not check the build, go all out on building it then later we check it”
4. “port the rest. by the way before that actually, create handoff.md with prompts and missing features”

5. Missing features: “Do the same as android” for AniList; pull the lists; wire up cloud import; do tabs and layouts anyway; skip AltStore.

## Done (not build-checked)
Rebrand, For You (billboard, top shelf, preview, theme), Recom email sign-in, cloud library, finished-chapter sync, 1–10 ratings in the preview, Explore button (opens source search), genre picker, centered iPad width on For You, Explore with genre, origin and status filters, saved rating shown, dark theme with gold tint, CI runner moved to macos-15.
Also: page-level and series-completed sync, manual library sync, Explore sort, covers and paging.

## Added last
AniList web sign-in, full taste onboarding, cloud-to-app library import, four tabs, navy backgrounds, wider-screen layouts.

## Missing features
- AniList ids in sync and picks
- Navy and iPad layouts need checking on a device
- AltStore source (skipped by the owner)

## Prompts for the next session
- “Check the build on PR #2 and fix every compile and lint error. Commit each fix.”
- “Port the missing features in handoff.md from the Android code, one commit each.”
