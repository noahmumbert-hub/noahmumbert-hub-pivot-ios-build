#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 scripts/validate-ride-illustrations.py
xcrun simctl list devices available -j > build/simulators.json
xcrun simctl list runtimes -j > build/simulator-runtimes.json
xcrun simctl list devicetypes -j > build/simulator-device-types.json
simulator_id="$(python3 - <<'PY'
import json
import os
import subprocess
with open('build/simulators.json') as f:
    devices = json.load(f)['devices']
with open('build/simulator-runtimes.json') as f:
    runtimes = json.load(f)['runtimes']
with open('build/simulator-device-types.json') as f:
    device_types = json.load(f)['devicetypes']
requested = os.environ.get('PIVOT_SIMULATOR_NAME', '').strip()
available_runtimes = sorted(
    (r for r in runtimes if r.get('isAvailable') and '.iOS-' in r['identifier']),
    key=lambda r: tuple(int(part) for part in r['version'].split('.')), reverse=True)
if os.environ.get('PIVOT_TEST_SCOPE') == 'ios17-check':
    # This check must never silently switch to a newer OS.
    available_runtimes = [r for r in available_runtimes if r['version'] == '17.5']
    if not available_runtimes:
        raise SystemExit('The compatibility check requires the iOS 17.5 simulator runtime')
selected = None
for runtime in available_runtimes:
    for device in devices.get(runtime['identifier'], []):
        if device.get('isAvailable') and (device['name'] == requested if requested else device['name'].startswith('iPhone')):
            selected = dict(device=device, runtime=runtime, created=False)
            break
    if selected:
        break
if selected is None and requested:
    device_type = next((d for d in device_types if d['name'] == requested), None)
    if device_type is None:
        raise SystemExit(f'Requested simulator device type is unavailable: {requested}')
    if not available_runtimes:
        raise SystemExit('No available iOS simulator runtime')
    runtime = available_runtimes[0]
    identifier = subprocess.check_output(
        ['xcrun', 'simctl', 'create', requested, device_type['identifier'], runtime['identifier']], text=True).strip()
    selected = dict(device=dict(name=requested, udid=identifier), runtime=runtime, created=True)
if selected is None:
    raise SystemExit('No available iPhone simulator')
record = dict(name=selected['device']['name'], identifier=selected['device']['udid'],
              runtime=selected['runtime']['name'], runtimeIdentifier=selected['runtime']['identifier'],
              created=selected['created'])
with open('build/simulator-selection.json', 'w') as f:
    json.dump(record, f, indent=2)
    f.write('\n')
print(record['identifier'])
PY
)"
cat build/simulator-selection.json
# Finish the selected simulator's OS boot before XCTest starts an app case.
# App launches and the existing per-case budgets remain unchanged.
xcrun simctl bootstatus "$simulator_id" -b
python3 - <<'READY'
import json
from pathlib import Path
path = Path('build/simulator-selection.json')
record = json.loads(path.read_text())
record['bootReady'] = True
path.write_text(json.dumps(record, indent=2) + '\n')
READY
test_options=(
  -parallel-testing-enabled NO
  -test-timeouts-enabled YES
  -default-test-execution-time-allowance 180
  -maximum-test-execution-time-allowance 240
)
case "${PIVOT_TEST_SCOPE:-all}" in
  all) ;;
  map-recovery)
    # Repeat the two run-281 failure paths with their diagnostic evidence and
    # retain the separate production automatic-polling journey.
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testMapSearchAndCategoryWorkWithBundledLocations
      -only-testing:PIVOTUITests/PIVOTUITests/testMapCategoryChangesAndInterruptedSearchRemainUsable
      -only-testing:PIVOTUITests/PIVOTUITests/testLiveMapRefreshReportsRealProviderStatus
      -only-testing:PIVOTUITests/PIVOTUITests/testMapNetworkAutoRefreshContinuesInFullScreenAndAfterForegroundReturn
      -test-iterations 3
    ) ;;
  release-recovery)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testMapSearchAndCategoryWorkWithBundledLocations
      -only-testing:PIVOTUITests/PIVOTUITests/testMapCategoryChangesAndInterruptedSearchRemainUsable
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeClustersZoomAndCoLocatedPlacesRemainSelectable
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceCardsKeepEachParksIdentityAndNativeTabs
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceEPCOTCardsSearchFiltersAndPhotoCredits
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRadar
      -test-iterations 3
    ) ;;
  map-search)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testBannerColdLaunchShowsParkAndSchedule
      -only-testing:PIVOTUITests/PIVOTUITests/testMapRefreshKeepsUnchangedProviderWaitOnActualMap
      -only-testing:PIVOTUITests/PIVOTUITests/testMapSearchAndCategoryWorkWithBundledLocations
      -only-testing:PIVOTUITests/PIVOTUITests/testMapCategoryChangesAndInterruptedSearchRemainUsable
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeClustersZoomAndCoLocatedPlacesRemainSelectable
      -test-iterations 3
    ) ;;
  park-banner)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testBannerColdLaunchShowsParkAndSchedule
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerIslandsIsSmallerAndKeepsScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerEPCOTIsSmallerAndKeepsScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerIslandsKeepsAccessibilityScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerEPCOTKeepsAccessibilityScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerIslandsKeepsLargestScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerEPCOTKeepsLargestScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutKeepsParkHoursAndHistoryTouchTarget
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutKeepsTwelveSampleControlSmall
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutAllowsAccessibilityTextToWrap
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutAllowsLargestAccessibilityTextToWrap
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceEPCOTCardsSearchFiltersAndPhotoCredits
      -only-testing:PIVOTUITests/PIVOTUITests/testExpandedParkCanBeFoundAndSelected
    ) ;;
  ride-design)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryCreditsRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTUITests/PIVOTUITests/testFavoriteRideSearchConnectsWaitsAndSupportsLargeText
      -only-testing:PIVOTUITests/PIVOTUITests/testInactiveParkAllowsBrowsingWithoutAnnouncingLiveWaits
      -only-testing:PIVOTTests/PIVOTTests/testRideDetailSeparatesRequirementsAndPreservesLongAndUnfamiliarValues
      -only-testing:PIVOTUITests/PIVOTUITests/testRideDetailSeparatesLiveWaitFactsAndRiderRequirements
      -only-testing:PIVOTUITests/PIVOTUITests/testRideFactsReflowAtLargestText
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryKeepsExcludedDraftAndPhotoFallbackTruthful
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDownloadsCorruptOriginalRequiresExplicitRetry
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeBrowseFocusesRideAndRootWaitDetailsStayCurrent
    ) ;;
  history-details)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepFirstThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepSecondThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepThirdThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepLastThreeLabelsReadable
      -test-iterations 3
    ) ;;
  chart-recovery)
    # Reproduce the failed row/forecast paths and the previously affected detail
    # path repeatedly. The real-provider observation remains a strict Live test.
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepLastThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepSecondThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepThirdThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepSecondThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsFirstTwoCompleteTimesAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testLiveMapRefreshReportsRealProviderStatus
      -test-iterations 3
    ) ;;
  refresh-visual)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testTopBrandAndParkSelectorAlignAcrossRepeatedTabNavigation
      -only-testing:PIVOTUITests/PIVOTUITests/testTopBrandAndParkSelectorFitAtLargestTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testRefreshButtonRetainsPlanRimAndGlyphAcrossTabs
      -only-testing:PIVOTUITests/PIVOTUITests/testRefreshButtonRetainsPlanRimAndGlyphAtLargestText
    ) ;;
  ios17-check)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testExpandedParkCanBeFoundAndSelected
      -only-testing:PIVOTUITests/PIVOTUITests/testRideDetailSeparatesLiveWaitFactsAndRiderRequirements
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardLargeTextRideActionScrollsWithinMapSheet
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewLight
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewDark
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewLargeType
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardWaitSearchAndClearTargets
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAnnouncementAndShowPlanning
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardStaleShowRemainsReadableWithoutCountdown
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardSheetPreservesSelectionZoomAndAttribution
    ) ;;
  layout-review)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests/testWaitRowsDistinguishDowntimeFromScheduledClosuresAndMissingData
      -only-testing:PIVOTTests/PIVOTTests/testNormalizedDowntimeAcrossWaitsMapAndPlanIsIndependentOfRawProviderWording
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupFollowsActiveAndNextPerformancesAcrossBoundaries
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupDoesNotInventARunningTimeWhenOnlyTheStartIsKnown
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupWithholdsCountdownAndPlanningForUnverifiedTimes
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupResolvesConflictingStartsOnceAndRespectsCapacity
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupRequiresAnActiveNightForAnAfterMidnightStart
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewLight
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewDark
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardReviewLargeType
      -only-testing:PIVOTUITests/PIVOTUITests/testShowsExpandedPerformanceFitsAtLargestTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset
      -only-testing:PIVOTUITests/PIVOTUITests/testSwitchParkWhileOldMapResponseIsHeld
      -only-testing:PIVOTUITests/PIVOTUITests/testMapNetworkRefreshRepeatFullScreenFailureRecoveryAndNavigation
      -only-testing:PIVOTUITests/PIVOTUITests/testTopBrandAndParkSelectorAlignAcrossRepeatedTabNavigation
      -only-testing:PIVOTUITests/PIVOTUITests/testTopBrandAndParkSelectorFitAtLargestTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutKeepsParkHoursAndHistoryTouchTarget
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutKeepsTwelveSampleControlSmall
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutAllowsAccessibilityTextToWrap
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsCompactLayoutAllowsLargestAccessibilityTextToWrap
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryHandlesSparseSamples
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepFirstThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsFirstTwoCompleteTimesAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedSampleTimesRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testMapFailedRefreshDoesNotPresentCachedWaitAsCurrent
    ) ;;
  artwork-downloads)
    test_options+=(
      -only-testing:PIVOTTests/RideArtworkDownloadTests
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsAreBundledBoundedAndAttributed
      -only-testing:PIVOTTests/PIVOTTests/testGlobalArtworkDeliveryMatchesAcceptedIDsAndKeepsBlockedFallbacks
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsRequireAnExactParkAndRideMatch
      -only-testing:PIVOTTests/PIVOTTests/testIllustrationCacheLoadsPackagedFilesAndHandlesMissingFiles
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDownloadsFreshOfflineUpgradeAndPersistentReuse
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDownloadsCorruptOriginalRequiresExplicitRetry
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDownloadsLowStorageKeepsLargestTextAndLiveDetailsUsable
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDownloadsPauseResumeAndSettingsOfflineInventory
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryCreditsRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryKeepsExcludedDraftAndPhotoFallbackTruthful
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -test-iterations 3
    ) ;;
  ride-search-timing)
    # Non-qualifying cold-start diagnostic. The original five-second Ride
    # search assertion and all downstream checks remain in this one method.
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -test-iterations 3
    ) ;;
  ride-search-control)
    # One fresh first-keyboard interaction on the isolated Debug control.
    # It cannot satisfy the normal 66-unit/21-UI qualification gate.
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
    ) ;;
  artwork-delivery)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsAreBundledBoundedAndAttributed
      -only-testing:PIVOTTests/PIVOTTests/testGlobalArtworkDeliveryMatchesAcceptedIDsAndKeepsBlockedFallbacks
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsRequireAnExactParkAndRideMatch
      -only-testing:PIVOTTests/PIVOTTests/testIllustrationCacheLoadsPackagedFilesAndHandlesMissingFiles
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup1
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup2
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup3
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup4
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup5
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup6
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup7
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup8
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup9
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup10
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup11
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup12
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup13
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup14
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup15
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup16
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryCreditsRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryKeepsExcludedDraftAndPhotoFallbackTruthful
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideWithReservedPhotoRightsKeepsAccurateCredits
    ) ;;
  artwork-credits)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsAreBundledBoundedAndAttributed
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsRequireAnExactParkAndRideMatch
      -only-testing:PIVOTTests/PIVOTTests/testGlobalArtworkDeliveryMatchesAcceptedIDsAndKeepsBlockedFallbacks
      -only-testing:PIVOTTests/PIVOTTests/testIllustrationCacheLoadsPackagedFilesAndHandlesMissingFiles
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup16
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryCreditsRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testRideFactsReflowAtLargestText
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideWithReservedPhotoRightsKeepsAccurateCredits
    ) ;;
  park-picker)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupFollowsActiveAndNextPerformancesAcrossBoundaries
      -only-testing:PIVOTTests/PIVOTTests/testShowLineupWithholdsCountdownAndPlanningForUnverifiedTimes
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardUsesTheNativeTabBarAndDestinations
      -only-testing:PIVOTTests/PIVOTTests/testParkGalleryHasEveryParkOnceWithItsOwnLocalCoverAndCredits
      -only-testing:PIVOTTests/PIVOTTests/testParkSearchFindsCityOperatorAndNamesWithPunctuation
      -only-testing:PIVOTUITests/PIVOTUITests/testExpandedParkCanBeFoundAndSelected
    ) ;;
  map-refresh)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests
      -only-testing:PIVOTUITests/PIVOTUITests/testMapRefreshKeepsUnchangedProviderWaitOnActualMap
      -only-testing:PIVOTUITests/PIVOTUITests/testMapNetworkRefreshRepeatFullScreenFailureRecoveryAndNavigation
      -only-testing:PIVOTUITests/PIVOTUITests/testMapNetworkAutoRefreshContinuesInFullScreenAndAfterForegroundReturn
      -only-testing:PIVOTUITests/PIVOTUITests/testLiveMapRefreshReportsRealProviderStatus
      -only-testing:PIVOTUITests/PIVOTUITests/testMapFailedRefreshDoesNotPresentCachedWaitAsCurrent
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset
    ) ;;
  map-attribution)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeBrowseFocusesRideAndRootWaitDetailsStayCurrent
      -test-iterations 3
    ) ;;
  wait-history)
    test_options+=(
      -only-testing:PIVOTTests/NativeParkExtrasTests
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedWaitDotsKeepEveryValueAndOpenLowestWaitForecast
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLabelsKeepTwelveRepeatedDotsInLightAppearance
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLabelsKeepTwelveRepeatedDotsInDarkAppearance
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryHandlesSingleSample
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryHandlesSparseSamples
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryWithholdsUnavailableSamples
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepFirstThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepSecondThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepThirdThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestRowsKeepLastThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepFirstThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepSecondThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepThirdThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedHistoryLargestDetailsKeepLastThreeLabelsReadable
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedSampleTimesRemainReadableAtLargestAccessibilitySize
    ) ;;
  lowest-waits)
    test_options+=(
      -only-testing:PIVOTTests/NativeWaitForecastTests
      -only-testing:PIVOTUITests/PIVOTUITests/testArchivedWaitsAndConfirmedReopeningsOpenWithoutDeviceHistory
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedWaitDotsKeepEveryValueAndOpenLowestWaitForecast
      -only-testing:PIVOTUITests/PIVOTUITests/testHistoryLowestWaitPredictionWithholdsMissingAndStaleEvidence
      -only-testing:PIVOTUITests/PIVOTUITests/testLowestWaitEvidenceAndHourlySheetStayConsistentAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testStaleLowestWaitHourlySheetWithholdsRecommendationAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsFirstTwoCompleteTimesAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsSecondTwoCompleteTimesAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsThirdTwoCompleteTimesAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testHourlyForecastShowsLastTwoCompleteTimesAtAccessibilityTextSize
    ) ;;
  reopening-accessibility)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRows
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRadar
    ) ;;
  reopening)
    test_options+=(
      -only-testing:PIVOTTests/PIVOTTests/testFloridaProfileCoversFirstReportsLongDelaysAndColdStarts
      -only-testing:PIVOTUITests/PIVOTUITests/testPooledReopeningShowsAnEstimateAndItsSource
      -only-testing:PIVOTTests/PIVOTTests/testReopeningLogSurvivesZeroWaitSamplesAndZeroComparables
      -only-testing:PIVOTTests/PIVOTTests/testRadarEvidenceDistinguishesMissingSparseStaleAndUnavailable
      -only-testing:PIVOTUITests/PIVOTUITests/testLongClosureKeepsConfirmedReopeningsSeparateFromWaitSamples
      -only-testing:PIVOTTests/PIVOTTests/testSparseReopeningHistoryCannotShowAnExactGuess
      -only-testing:PIVOTTests/PIVOTTests/testReopeningRangeNeedsHistoryAndPointNeedsScoredSameRideSupport
      -only-testing:PIVOTTests/PIVOTTests/testBestReopeningPredictionUsesForecastMedianAndParkLocalTime
      -only-testing:PIVOTTests/PIVOTTests/testBestReopeningPredictionMarksPassedPointWithinCurrentWindow
      -only-testing:PIVOTTests/PIVOTTests/testReopeningDisplayDisambiguatesDSTFallbackRangeAndBestPrediction
      -only-testing:PIVOTTests/PIVOTTests/testReopeningDisplayKeepsSameOffsetStringsUnchanged
      -only-testing:PIVOTTests/PIVOTTests/testBestReopeningPredictionUsesReleasedV3ForecastWithoutPromotingActivityGuidance
      -only-testing:PIVOTTests/PIVOTTests/testBestReopeningPredictionWithholdsUnavailableAndUnverifiedTimes
      -only-testing:PIVOTTests/PIVOTTests/testExpiredReopeningWindowCannotRemainUpcomingBetweenRefreshes
      -only-testing:PIVOTTests/PIVOTTests/testFailedExpiredAndFutureDataWithholdReopeningGuidance
      -only-testing:PIVOTTests/PIVOTTests/testOctober17FigmentRevisionWaitsForSameEpisodeObservation
      -only-testing:PIVOTTests/PIVOTTests/testActiveAndUnobservedLightningCannotPromiseAReopening
      -only-testing:PIVOTTests/PIVOTTests/testMappedClearanceNeedsCurrentSupportedRestartEvidence
      -only-testing:PIVOTTests/PIVOTTests/testLiveActivityRetainsRangeWithoutUnsupportedPointAndMarksItsContract
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningWindowShowsSupportedBestPredictionAndUnavailableStates
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningWindowWithholdsRangeOnlyStaleAndMissingPoints
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningWindowDistinguishesEndedFailedAndPassedPredictions
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRows
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRadar
    ) ;;
  reference-ui)
    test_options+=(
      -only-testing:PIVOTTests/NativeParkExtrasTests/testHistoryWithholdsConflictingAndImpossibleSampleValues
      -only-testing:PIVOTTests/NativeParkExtrasTests/testHistoryPreservesGapsAndSingleObservationAndSixHourBoundary
      -only-testing:PIVOTTests/NativeWaitForecastTests/testLowestWaitSummaryUsesSupportedWindowAndWithholdsUnavailableStates
      -only-testing:PIVOTTests/PIVOTTests/testReopeningRangeNeedsHistoryAndPointNeedsScoredSameRideSupport
      -only-testing:PIVOTTests/PIVOTTests/testFailedExpiredAndFutureDataWithholdReopeningGuidance
      -only-testing:PIVOTUITests/PIVOTUITests/testObservedWaitDotsKeepEveryValueAndOpenLowestWaitForecast
      -only-testing:PIVOTUITests/PIVOTUITests/testHistoryLowestWaitPredictionWithholdsMissingAndStaleEvidence
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningWindowShowsSupportedBestPredictionAndUnavailableStates
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchWaitsFollowLatestSnapshotAndOperatingStates
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchWithholdsStaleFailedMissingAndWrongParkWaits
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchRejectsContradictoryProviderStatusAndInvalidWaits
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchRetainsQueryAcrossLiveWaitUpdatesAndFailures
      -only-testing:PIVOTUITests/PIVOTUITests/testRideSearchKeepsHistoricalSizeAndCurrentWaits
      -only-testing:PIVOTUITests/PIVOTUITests/testFavoriteRideSearchConnectsWaitsAndSupportsLargeText
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchUsesFreshProviderSnapshotForUnchangedPostedWait
      -only-testing:PIVOTTests/PIVOTTests/testRideSearchUnchangedProviderWaitPreservesAvailabilityAndFreshnessGuards
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsSearchAndResultsShareOneNativeGroup
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsSearchAndResultsStayJoinedAtAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsSharedGroupKeepsUnchangedWaitFromFreshProvider
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsSharedGroupWithholdsWaitFromExpiredProviderFetch
      -only-testing:PIVOTUITests/PIVOTUITests/testLowestWaitEvidenceAndHourlySheetStayConsistentAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testStaleLowestWaitHourlySheetWithholdsRecommendationAtAccessibilityTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsAreBundledBoundedAndAttributed
      -only-testing:PIVOTTests/PIVOTTests/testGeneratedIllustrationsRequireAnExactParkAndRideMatch
      -only-testing:PIVOTTests/PIVOTTests/testIllustrationCacheLoadsPackagedFilesAndHandlesMissingFiles
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideIllustrationLoadsWithCreditsAndPreservesWaits
      -only-testing:PIVOTUITests/PIVOTUITests/testGeneratedRideWithReservedPhotoRightsKeepsAccurateCredits
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceEPCOTCardsSearchFiltersAndPhotoCredits
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceCardsKeepEachParksIdentityAndNativeTabs
      -only-testing:PIVOTUITests/PIVOTUITests/testAccentSettingsPersistAfterRelaunch
    ) ;;
  native-design)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceEPCOTCardsSearchFiltersAndPhotoCredits
      -only-testing:PIVOTUITests/PIVOTUITests/testReferenceCardsKeepEachParksIdentityAndNativeTabs
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeBrowseFocusesRideAndRootWaitDetailsStayCurrent
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeClustersZoomAndCoLocatedPlacesRemainSelectable
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeDarkAndLargeTextSurfacesRemainReachable
    ) ;;
  release-layout)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryCreditsRemainReadableAtLargestAccessibilitySize
      -only-testing:PIVOTUITests/PIVOTUITests/testArtworkDeliveryLoadsParkGroup1
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerIslandsKeepsLargestScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardDarkAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardSheetPreservesSelectionZoomAndAttribution
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardLargestMapTargetsAndFilters
      -only-testing:PIVOTUITests/PIVOTUITests/testWaitsSearchAndResultsStayJoinedAtAccessibilitySize
    ) ;;
  dashboard-audit)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardDarkAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testTopBrandAndParkSelectorFitAtLargestTextSize
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeDarkAndLargeTextSurfacesRemainReachable
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardUsesTheNativeTabBarAndDestinations
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTUITests/PIVOTUITests/testReopeningPredictionRemainsReadableAtAccessibilitySizeInRadar
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAnnouncementAndShowPlanning
    ) ;;
  large-text)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeDarkAndLargeTextSurfacesRemainReachable
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerEPCOTKeepsAccessibilityScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testCompactParkBannerEPCOTKeepsLargestScheduleAndActions
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardWaitSearchAndClearTargets
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardDarkAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardMapAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardDarkMapAccessibilityAudit
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardLargestMapTargetsAndFilters
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardAnnouncementAndShowPlanning
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardStaleShowRemainsReadableWithoutCountdown
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardSheetPreservesSelectionZoomAndAttribution
    ) ;;
  map-gestures)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testDashboardLargeTextRideActionScrollsWithinMapSheet
      -only-testing:PIVOTUITests/PIVOTUITests/testMapSearchAndCategoryWorkWithBundledLocations
      -only-testing:PIVOTUITests/PIVOTUITests/testMapCategoryChangesAndInterruptedSearchRemainUsable
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeBrowseFocusesRideAndRootWaitDetailsStayCurrent
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeClustersZoomAndCoLocatedPlacesRemainSelectable
    ) ;;
  map-gesture-diagnostic)
    test_options+=(-only-testing:PIVOTUITests/PIVOTUITests/testNativeMapFillsWindowAndSupportsPinchPanZoomWithoutCameraReset) ;;
  plan-next-stop)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanClosureKeepSwapAndUndo
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanChoiceIsReachableWithLargeText
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanWaitJumpPreservesPriorityAfterShow
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanLongWalkProtectsShow
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanWeakServiceKeepsSavedWait
      -only-testing:PIVOTTests
      -only-testing:PIVOTUITests/PIVOTUITests/testNativeSurfacesPreserveHoursShowsAlertsAndPlanProgress
      -only-testing:PIVOTUITests/PIVOTUITests/testPlanOwnsCrowdAndPredictedWaitControls
    ) ;;
  plan-forecast-diagnostic)
    test_options+=(-only-testing:PIVOTUITests/PIVOTUITests/testPlanOwnsCrowdAndPredictedWaitControls) ;;
  map-tab-diagnostic)
    test_options+=(
      -only-testing:PIVOTUITests/PIVOTUITests/testMapRefreshKeepsUnchangedProviderWaitOnActualMap
      -test-iterations 3
    ) ;;
  *)
    echo 'Unsupported PIVOT_TEST_SCOPE; use all, artwork-downloads, ride-search-timing, ride-search-control, map-recovery, release-recovery, map-search, ride-design, history-details, chart-recovery, artwork-delivery, artwork-credits, park-banner, refresh-visual, layout-review, ios17-check, map-attribution, wait-history, lowest-waits, reopening, reopening-accessibility, reference-ui, native-design, release-layout, dashboard-audit, large-text, map-gestures, map-gesture-diagnostic, map-tab-diagnostic, plan-forecast-diagnostic, plan-next-stop, map-refresh, or park-picker.' >&2
    exit 1 ;;
esac
python3 - <<'PY'
import json, os
scope = os.environ.get('PIVOT_TEST_SCOPE', 'all')
with open('build/test-scope.json', 'w') as f:
    json.dump(dict(scope=scope, completeRegression=scope == 'all'), f, indent=2)
    f.write('\n')
PY
startup_observer_pid=""
if [[ "${PIVOT_TEST_SCOPE:-all}" == "map-recovery" ]]; then
  rm -f build/map-startup-observer.stop
  python3 scripts/capture-map-startup.py "$simulator_id" &
  startup_observer_pid=$!
fi
test_exit=0
xcodebuild_args=(
  -project PIVOT.xcodeproj -scheme PIVOT
  -destination "platform=iOS Simulator,id=$simulator_id"
  -derivedDataPath build/TestDerivedData
  -resultBundlePath build/native-tests.xcresult
  "${test_options[@]}" -jobs 3
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=
)
if [[ "${PIVOT_TEST_SCOPE:-all}" == "ride-search-control" ]]; then
  xcodebuild_args+=("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG PIVOT_COLD_SEARCH_CONTROL")
fi
# Record only a manually requested planner diagnostic on the selected simulator.
test_command=(xcodebuild "${xcodebuild_args[@]}" test)
if [[ "${PIVOT_TEST_SCOPE:-all}" == "plan-next-stop" ]]; then
  test_command=(python3 scripts/record-plan-tests.py "$simulator_id" "${test_command[@]}")
fi
"${test_command[@]}" 2>&1 | tee build/native-tests.log || test_exit=$?
if [[ "${PIVOT_TEST_SCOPE:-all}" == "plan-next-stop" && "$test_exit" -eq 0 ]]; then
  # Xcode can ignore an unknown test selector when the other tests run.
  for selector in "${test_options[@]}"; do
    if [[ "$selector" == -only-testing:PIVOTUITests/* ]] &&
       ! grep -Fq " ${selector##*/}]' passed" build/native-tests.log; then
      echo "No passing result for ${selector##*/}" | tee -a build/native-tests.log
      test_exit=1
    fi
  done
fi
if [[ "${PIVOT_TEST_SCOPE:-all}" == "ride-search-control" ]] &&
   ! grep -Fq 'RIDE_SEARCH_CONTROL_ACTION' build/native-tests.log; then
  echo 'Cold Ride search control did not execute; diagnostic result is invalid.' | tee -a build/native-tests.log
  test_exit=1
fi
ride_search_gate=false
case "${PIVOT_TEST_SCOPE:-all}" in
  all|artwork-downloads|ride-search-timing|artwork-delivery|artwork-credits|reference-ui)
    ride_search_gate=true ;;
esac
if [[ "$ride_search_gate" == true || "${PIVOT_TEST_SCOPE:-all}" == "ride-search-control" ]]; then
  # The test and app report the same simulator uptime. Preserve only this
  # fixture's event names/timestamps so a first-use keyboard delay can be
  # separated from XCTest's post-tap idle wait without logging search text.
  printf 'ARTWORK_RIDE_SEARCH_APP_TIMING_BEGIN\n' | tee -a build/native-tests.log
  if ! xcrun simctl spawn "$simulator_id" log show --style compact --last 6h \
      --predicate 'subsystem == "com.noahmumbert.PIVOT" AND category == "ride-search-timing"' \
      2>&1 | tee -a build/native-tests.log; then
    printf 'ARTWORK_RIDE_SEARCH_APP_TIMING_COLLECTION_FAILED\n' | tee -a build/native-tests.log
    if [[ "$ride_search_gate" == true ]]; then test_exit=1; fi
  fi
  printf 'ARTWORK_RIDE_SEARCH_APP_TIMING_END\n' | tee -a build/native-tests.log
fi
if [[ "$ride_search_gate" == true && "$test_exit" -eq 0 ]]; then
  expected_search_runs=1
  if [[ "${PIVOT_TEST_SCOPE:-all}" == "artwork-downloads" || "${PIVOT_TEST_SCOPE:-all}" == "ride-search-timing" ]]; then
    expected_search_runs=3
  fi
  python3 scripts/validate-ride-search-timing.py build/native-tests.log "$expected_search_runs" \
    | tee -a build/native-tests.log || test_exit=$?
fi
if [[ -n "$startup_observer_pid" ]]; then
  touch build/map-startup-observer.stop
  wait "$startup_observer_pid" || true
fi
export_exit=0
if [[ -d build/native-tests.xcresult ]]; then
  xcrun xcresulttool export attachments --path build/native-tests.xcresult --output-path build/ui-screenshots || export_exit=$?
fi
if [[ "$test_exit" -ne 0 ]]; then
  exit "$test_exit"
fi
exit "$export_exit"
