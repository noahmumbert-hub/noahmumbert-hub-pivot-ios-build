# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.20.1 / build 100.475.1**, iOS 17.0+.

Open More → Florida ride profiles to see current interruptions across 14 parks in one list. Search 198 rides, check the estimated time and range, then tap a ride to see its closure log. Your selected park and alerts stay the same.

PIVOT now recognizes EPCOT rides with published early entry hours. Their reopening estimates can stay visible as regular hours begin. Estimates are rough when the start is uncertain or comparable rides supply most of the history.

The log keeps the first saved prediction even when a return is still unconfirmed. Check the daily Florida closure log from the same screen.

Update PIVOT in place to keep your favorites, plans and downloaded artwork.

SHA-256 `2a39de646fed3ed7dc3d7c0aa31105845c26a35550fff7dfb966a63cb8a48ddb`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49812217769).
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
