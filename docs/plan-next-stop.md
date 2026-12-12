# Reviewing a changed ride in Plan

The native Plan tab saves the first displayed ride order for each park day. Live updates recalculate timing in that order. A confirmed closure or a posted wait at least **15 minutes above the saved wait** opens a comparison for the first affected remaining ride. The threshold lives in `NativePlanReview.waitJumpMinutes`.

- **Keep my plan** leaves the order alone. **Review change** brings the comparison back.
- **Swap next stop** rechecks the current park, visit, route, waits, walks, and fixed stops before saving. A stale or changed offer needs a new review. A wait increase can move a ride into the other ride’s position. An optional ride without a new position stays in Favorites, off the route. A closed must-do blocks the swap because its reopening is uncertain.
- **Undo** restores the preceding order, even after relaunch or a failed refresh. It preserves progress, including any new completions. Editing the visit or applying another order replaces that undo point. Offline day packs change only on an explicit pack save.

## Timing and data

Candidates come from the guest’s remaining favorites and must-dos. Earlier rides and the relative order of other rides stay fixed. The check includes the last completed ride or chosen starting point, every walk, posted wait and ride duration, and every future show, lunch, return window and arrival buffer. The displayed margin includes any intervening rides. Departure is the deadline for finishing the last activity. Walks use the planner’s 1.35 path adjustment at 3 mph, with a 15-minute allowance for missing coordinates. These are estimates.

Plan uses the dashboard and individual ride freshness checks. The comparison excludes missing waits, stale observations, duplicate IDs, pending reopenings and unselected rides. A confirmed zero-minute wait is valid. If the park refresh fails, the saved order and saved waits remain visible with their timestamp. Refreshing can restore live timing without applying a swap. If the check fails, Plan explains the conflict and withholds the swap button.

## Reproduce on iOS Simulator

Run from this checkout on a Mac with Xcode 26.3 and an iOS Simulator runtime.

```sh
PIVOT_TEST_SCOPE=plan-next-stop PIVOT_SIMULATOR_NAME='iPhone 16 Pro Max' bash scripts/test-native.sh
```

The same `plan-next-stop` diagnostic scope is available through the repository workflow. It runs the unit test target, two existing Plan journeys and five focused UI tests. It records the selected Simulator to `build/plan-next-stop.mp4` and exports screenshots and the native log. The diagnostic skips the archive and IPA jobs.

Each scenario uses an isolated debug-only park day with Astro Orbiter completed, a Castle show, lunch, and a departure. The tests open the real Plan tab and tap Refresh with controlled park observations. To inspect one by hand, launch the Debug app with `--apple-ui-test --apple-ui-fixtures --plan-scenario=closure`, replacing the final value as needed.

| Scenario | Expected behavior |
| --- | --- |
| `closure` | Space Mountain closes. Compare, Keep, review again, swap to Tomorrowland Speedway and undo. Haunted Mansion remains a must-do. The large-text test repeats the actions in dark mode. |
| `waitJump` | Space Mountain changes from 10 to 35 minutes. A swap moves this must-do after the show and preserves lunch and departure. |
| `longWalk` | A 9-minute walk to Pirates of the Caribbean, its 20-minute posted wait, the ride and a 6-minute walk back miss the show. Explain the missed start and buffer without offering a swap. |
| `weakService` | A failed refresh leaves a saved 10-minute wait. No swap appears. Tap Refresh waits to recover live readings in the same order. |
