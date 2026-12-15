# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.19.4 / build 100.470.1**, iOS 17.0+.

Down, Reopen Radar and ride details now show how many times the ride has been confirmed open again. The recent waits chart covers the past six hours. A ride can have an empty wait chart and still have a reopening history.

When there are too few similar closures or reopening times vary too much, PIVOT explains why it cannot give a reliable time. Temporary downtime and scheduled closures keep their separate labels.

Update PIVOT in place to keep your favorites, plans and downloaded artwork.

SHA-256 `8ef6de21e8c31453eca8d651a64b79636c2f7cad14c7585a4d60794c95fc15b4`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49457520047).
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
