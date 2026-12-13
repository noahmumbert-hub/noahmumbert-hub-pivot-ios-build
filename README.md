# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.19.0 / build 100.458.1**, iOS 17.0+.

Find parks by photo or search for a city. Waits, Plan, Shows and Map now share the same layout and controls.

Open a ride to see its current wait, recent wait history, ride stats and rider requirements. Tap the artwork to zoom, star a favorite for Plan or share the ride with a friend.

Update in place to keep your saved plans, favorites and downloaded artwork.

SHA-256 `274f59deb226076f61d8b1f21ea4f619e4b20467a6e7c69c4a082cf273b83dab`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49031370833).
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
