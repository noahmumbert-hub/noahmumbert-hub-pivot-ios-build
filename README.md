# PIVOT SideStore updates

In SideStore, open Sources, tap **+** and add this URL.

https://raw.githubusercontent.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/ipa-builds/source.json

**1.19.3 / build 100.468.1**, iOS 17.0+.

Waits now shows Down when a ride temporarily stops, including during a weather hold. Scheduled closures and refurbishments still show Closed. If the live feed is missing or out of date, Waits shows Data unavailable.

Ride details, Map, favorites, Plan, Reopen Radar and alerts now use consistent wording for downtime. Tap Down in Waits to see the affected rides and any available reopening estimates.

Update PIVOT in place to keep your favorites, plans and downloaded artwork.

SHA-256 `ff0e7aa1d4b558aed45063aa160764b9fac5b85442a374576ee5c0c5f13b2333`. [Tested build](https://github.com/noahmumbert-hub/noahmumbert-hub-pivot-ios-build/actions/runs/49447315904).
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
