# PIVOT SideStore updates

Add this source in SideStore → Sources → +:

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

Current update: **1.18.14 / build 100.411.1**, iOS 17.0+.

If a ride closes or its posted wait rises at least 15 minutes above your saved wait, Plan lets you compare waits, walking time and the impact on your next fixed stop. Choose Keep my plan or tap Swap next stop. Undo restores the previous order without losing new completions.

Plan protects your must-dos, lunch, shows, return windows and departure time. If no swap fits, it explains why. When service drops, saved waits are labeled and your ride order stays put.

IPA SHA-256: `e35d4ff7a17063437a5afe9bc5e8e6a54209609e3806a1e6147814a3ff105a82`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/48914170653).
The unsigned IPA preserves `com.noahmumbert.PIVOT` and its Live Activity extension.
Install as an update using the same signing identity; keep the existing app installed to retain saved data.
Native unit and simulator UI tests passed for this build. Physical SideStore installation remains untested.
This update contains native changes; installing it does not deploy backend fixes.

This branch hosts downloads permanently, independently of expiring Actions artifacts.
The source URL remains constant; IPA URLs are pinned to immutable Git commits.
The old 1.13.0 file is retained for history but is not listed in the source.

## Publish a future update

Build/test a newer native version with the existing Actions workflow, download its IPA and build-info.json,
then run `scripts/publish-sidestore.py` from the public source checkout with those files and a release-notes file.
Use `--publish` only when publishing is authorized. The helper verifies archive identity, app/extension versions,
checksum, successful build provenance and increasing versions before updating this branch.
No automatic publishing, workflow permission changes or signing credentials are configured.
