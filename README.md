# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.19.2 / build 100.463.1**, iOS 17.0+.

See the lowest predicted wait on your first visit. PIVOT now uses shared posted waits that it collects even when the app is closed. Each predicted hour needs readings from at least three previous days.

Expand Recent observed waits and choose Saved waits and reopenings. Tap a day to see its readings or open Reopenings for confirmed returns and their earlier forecasts. You can also check when PIVOT last collected data for the park. Forecasts can change as new observations come in.

Update in place to keep your favorites, plans and downloaded artwork. Includes Disneyland, Disney California Adventure and Universal Studios Hollywood.

SHA-256 `f65654f0b1e0163e2a14f39999239c84f924608cfad64e8a6de84c149378a142`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49220196375).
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
