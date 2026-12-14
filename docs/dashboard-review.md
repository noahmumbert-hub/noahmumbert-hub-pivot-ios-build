# PIVOT dashboard review

PIVOT 1.19.0 integrates the 1.18.12 dashboard review with the 1.18.14 Plan and Radar updates. The capture harness at `f45230b` uses the original screen layouts. Both the project and widget still target iOS 17.0.

## Interaction rules

- Search for a park or city, browse the gallery, or switch to Park hours in the picker. Park photo credits are below the gallery.
- Waits keeps the wait at the trailing edge. A live zero means walk-on. During park hours, a temporary outage reads Down and a scheduled closure reads Closed. Missing, stale and failed observations read Data unavailable. Open the Down filter, Radar or the ride to see reopening evidence.
- Ride details use the same view from Waits and Map. Tap the picture to zoom, star a favorite for Plan or share the ride link. Ride statistics and rider requirements are separate. At larger text sizes, history uses scrollable labeled readings.
- Shows uses the selected park’s clock. Now includes confirmed performances underway. A start without a published duration stays in Now only for its start minute. Next covers starts within 60 minutes. Later covers remaining verified starts. Show schedules expire 15 minutes after the fetch. Stale, ambiguous or untimed listings have no countdown. Adding a time rechecks its availability and saves a fixed stop to the park day. For an unknown duration, Plan reserves 30 minutes.
- Map has a single sheet above the native tab bar. Tap the filter, browse control or a map pin to open it. Drag the header down to peek or up to expand. Collapse preserves selection. The close control clears it. VoiceOver users can activate the named buttons without dragging. Show whole park restores the park fit.

## Repeat a comparison

Use the simulator-only diagnostic scopes in `scripts/test-native.sh`. For each pass select `iPhone SE (3rd generation)` and `iPhone 17 Pro` on the same iOS runtime. The app needs the matching branch’s Debug configuration.

| Scope | Checks |
| --- | --- |
| `ride-design` | Ride status, statistics, restrictions, favorites, artwork and history |
| `park-picker` | Park selection, search, photography and navigation |
| `layout-review` | Dashboard captures, layout, selected ride updates, text wrapping, schedule and wait logic |
| `refresh-visual` | Pixel checks of the refresh rim and arrow against Plan, idle and animating, at standard and largest text |
| `release-layout` | Park and ride credits, large-text search, safe map hit targets and the dashboard in both appearances |
| `dashboard-audit` | Light and dark audits of the four dashboard tabs, wordmark scaling and More controls |
| `large-text` | Accessibility audit, announcement labels, target sizes, planning, stale schedules and sheet gestures |
| `reopening` | Down filter, ride details and Radar with current, expired and missing reopening evidence |
| `map-gestures` | Search, filters, pinch, pan, zoom, clusters, full screen, selection, large-text scrolling inside the sheet and the native Legal link |
| `ios17-check` | Check park selection, ride information, dashboard captures, planning, stale schedules and scrolling inside the map sheet on iPhone SE (3rd generation) running iOS 17.5 |

On a Mac with Xcode and the matching simulator runtime, run a focused pass from the project root.

```sh
PIVOT_SIMULATOR_NAME='iPhone SE (3rd generation)' PIVOT_TEST_SCOPE=layout-review bash scripts/test-native.sh
```

Use a clean build directory for each pass. The `ios17-check` workflow selects the SE and downloads iOS 17.5 if needed. The local script requires it already installed. It fails explicitly if that runtime is missing.

The capture tests use an offline EPCOT fixture with a 1 PM park-local entertainment schedule. Ride freshness is relative to launch. The tests keep original screenshots as XCTest attachments named `Dashboard-<appearance>-<screen>`. Compare the same name on the same device. Timestamps, live map tiles and the scroll offset needed to reveal a row can differ.

The large-text selection capture checks the whole wait before scrolling. For longer names on compact screens, compare it with `Large text map ride action` to see the complete Ride details control. The test scrolls only the body of the sheet if needed, checks that the target fits, opens the ride and returns to the selected pin.

## VoiceOver walkthrough

The `large-text` checks inspect accessibility labels, traits, frames, hit regions and supported text sizes in both appearances. Review the `DASHBOARD_REVIEW` lines alongside the matching Accessibility screenshots. These include the system Legal link and cluster numerals drawn by MapKit, any contrast regions reported without an element, and measurements where the native estimate differs from rendered pixels.

For a spoken pass on a device, enable VoiceOver, visit Waits and confirm the ride name, wait and land form one action with history as a separate control. In Shows, navigate by headings, expand a performance, add it and confirm the saved state in Plan. On Map, open filters, select a ride, collapse and reopen the selection, then follow the Apple attribution link.
