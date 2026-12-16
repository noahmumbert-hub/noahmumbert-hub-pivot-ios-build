# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.20.0 / build 100.474.1**, iOS 17.0+.

Florida rides now show a reopening estimate and a range during unscheduled delays. PIVOT labels rough estimates when a ride has little history or a delay lasts longer than earlier closures. Fresh reports can update the estimate.

Open More → Florida ride profiles to search 198 rides across 14 parks. Tap a ride to see typical downtime, interruptions with no confirmed return and how the first prediction compared with the actual reopening. Maintenance notices and weather holds follow separate timelines.

Find LEGOLAND Florida, Peppa Pig Theme Park Florida, Disney’s Blizzard Beach and Disney’s Typhoon Lagoon in the park picker. Seasonal rides keep their profiles when live status is unavailable.

Update PIVOT in place to keep your favorites, plans and downloaded artwork.

SHA-256 `6be9e6c0f9a28bdc1e56647fe78254de80505a85761229bbe01f31acccc0b800`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49710161933).
The unsigned IPA preserves `com.noahmumbert.PIVOT` and its Live Activity extension.
Install as an update using the same signing identity. Keep the existing app installed to retain saved data.
Native unit and simulator UI tests passed for this build. Physical SideStore installation remains untested.
Backend updates are released separately.

This branch hosts downloads permanently, independently of expiring Actions artifacts.
The source URL stays the same. Each IPA URL points to an immutable Git commit.
The old 1.13.0 file is retained for history but is not listed in the source.

## Publish a future update

Build/test a newer native version with the existing Actions workflow, download its IPA and build-info.json,
then run `scripts/publish-sidestore.py` from the public source checkout with those files and a release-notes file.
Use `--publish` only when publishing is authorized. The helper verifies archive identity, app/extension versions,
checksum, successful build provenance and increasing versions before updating this branch.
No automatic publishing, workflow permission changes or signing credentials are configured.
