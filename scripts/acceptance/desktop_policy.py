"""Keep the local Mac available. UI suites run on the isolated hosted desktop."""
import ctypes
import os
import math
import sys

# These tests exercise the native product code without using the general
# pasteboard, an active desktop, mic capture, or production profile. The voice
# suite also contains UI/audio tests, so admit only these audited methods.
BACKGROUND_SCOPES = (
    "NearpaneCoreTests", "WindowGeometryCoreTests",
    "CopyBetweenModulesTests", "ArchiveCopyFormatTests", "LaunchRecoveryTests", "QuickNotesShutdownTests",
    "CandidateProfileFirstRunTests/profileSwitchRetainsWriterUntilDraftAndPreferencesAreDurable",
    "ApplicationTerminationPreparationTests/finalCommitRejectsNewWritingAndLeavesTheNextAttemptIndependent",
    "VoiceArchiveTests/reviewedConflictMustStillMatchAndPreserveTheIndependentDraft",
    "VoiceArchiveTests/failedAutosaveCannotRetireAnIndependentDraft",
    "VoiceArchiveTests/failedDraftSettlementBelongsToItsEditor",
    "VoiceArchiveTests/revisionFailuresBelongToTheRecordingAndClearIndependently",
    "VoiceArchiveUndoTests",
    "VoiceArchiveTests/largeArchiveRetainsBoundedPagesAndCompleteParagraphCopy",
    "PublicBoundaryRecoveryTests/failedPreferenceSaveRemainsVisibleAcrossWindowUpdatesAndCanBeRetried",
    "SettingsPreferencePersistenceTests/failedCaptureDisableSurvivesReconnectAndModeChange",
    "SettingsPreferencePersistenceTests/failedPrivacyChangeSurvivesUnrelatedPreferencesUntilRetried",
    "SettingsPreferencePersistenceTests/failedPreferenceWritesPreserveTheEffectiveChoiceAndCanBeRetried",
    "ManualVoiceInsertionTests",
    "VoiceArchiveTests/ordinaryBoardEditingProtectsReplacedDrafts",
    "VoiceArchiveTests/adoptReviewedRevisionAfterRefusedDraftOnlyRetiresItsOwnVersion",
    "VoiceArchiveTests/adoptingSavedFragmentsRechecksTheReviewAndKeepsOtherCorrections",
    "VoiceArchiveTests/reviewedDecisionRequiresTheSameRevisionEvenWhenTextReturns",
    "VoiceArchiveTests/shutdownWaitsForADraftAdmittedDuringArchiveCommit",
    "VoiceArchiveTests/boardReviewBelongsToTheEditorThatRequestedIt",
    "VoiceArchiveTests/renewedReviewKeepsTheRescuedDraftWithItsEditor",
    "VoiceArchiveTests/sidebarRejectsUnreviewedHumanChangesEvenAfterDraftRecovery",
    "VoiceArchiveTests/inlineCorrectionsKeepOriginalOwnersAndRefuseConflictingHumanEdits",
    "VoiceTests/draftSaveAndDiscardSurviveStoreRetirementInUserOrder",
    "VoiceTests/realStoreProjectsOneCorrectedStreamProtectsEditsAndRestoresAfterShutdown",
    "ApplicationTerminationPreparationTests/aNoncooperativeSaveGetsABoundedRefusalAndCannotCommitAfterItCompletes",
    "ApplicationTerminationPreparationTests/independentWindowFailureCannotBeOverwrittenByAnOrdinaryRecovery",
    "ApplicationTerminationPreparationTests/aRealFailureNamesItsPhaseAndACommittedAttemptHasNoLateTimeout",
    "TrayDomainTests/futureScreenshotIndexRejectsBothOpenPathsAndPreservesTheOriginal",
    "ScreenshotTextRecognitionTests",
    "ScreenshotArchiveScrollTests/copyTextFromTheActualDetailKeepsOriginalAndRespectsCancellation",
    "PaneAppearanceTests",
    "PanelGlassSettingsTests",
    "HostedCaptureProofTests",
    "ProductPermissionsTests/revocationAndGrantAreLiveAndDoNotChangeModuleRequirements",
    "ProductPermissionsTests/liveGrantReusesPermissionEvenWhenButtonWasDrawnBeforeGrant",
    "ProductPermissionsTests/repeatedActionUsesSettingsInsteadOfRequestingSameGrantAgain",
    "ProductPermissionsTests/stoppingDuringPermissionReadCannotPresentNativePrompt",
    "SidebarVisualV2RenderTests/captureModesRetainAnInterruptedVoiceStopWithoutALiveMark",
    "SidebarVisualV2RenderTests/sidebarReadingPairKeepsTheSameScaleAndFrame",
    "SidebarVisualV2RenderTests/translationUsesTheSelectionDisplayAndForcedAppearance",
    "PublicBoundaryRecoveryTests/stopInvalidatesQueuedAndInFlightAdjustments",
    "PublicBoundaryRecoveryTests/stopDoesNotAwaitAnExternalWindowOrAcceptLateFeedback",
    "PublicBoundaryRecoveryTests/revocationRejectsAnOlderTrustedReportAndRegrantUsesOnlyCurrentDisplay",
    "PublicBoundaryRecoveryTests/aLaterSaveRefusalResumesOnlyTheCurrentBoundary",
    "UpdateRelaunchTests/anOrdinaryQuitAlreadySavingDoesNotAdoptALaterInstallerRequest",
    "UpdateRelaunchTests/refusedInstallationDoesNotMakeALaterOrdinaryQuitUseTheInstallBarrier",
    "UpdateRelaunchTests/expiredInstallRequestCannotCommitOrCancelItsReplacementAfterTheFinalSave",
    "TrayCaptureSessionTests/missingHostGrantUsesSharedGuideAndRefreshesWithoutRestart",
    "TrayCaptureSessionTests/revocationDuringConfirmedCaptureWithdrawsSelectorBeforeSharedGuide",
    "TrayCaptureSessionTests/passivePermissionRevocationDoesNotInterruptWithASecondGuide",
    "TrayCaptureSessionTests/passiveRevocationDuringExposurePreservesTheAdmittedImage",
    "TrayCaptureSessionTests/modePressAfterPermissionLossCannotDiscardAnEarlierExposure",
    "TrayCaptureSessionTests/passiveRevocationDuringCountdownWithdrawsUnexposedWork",
    "TrayCaptureSessionTests/compactModeChangeAfterPermissionLossClosesTheOldSelectorAndCanRetry",
    "SidebarVisualV2RenderTests/compactCaptureRailKeepsAllThreeKeysWhenPausingVoice",
    "TrayCaptureSessionTests/wholeBoardReplacesTheSelectedModeWithAFullSizeCancelTarget",
)
BACKGROUND = "|".join(BACKGROUND_SCOPES)
DEFERRED = 78


def shared_mac():
    return sys.platform == "darwin" and not (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
    )


def require_isolated():
    if shared_mac():
        print("NEARPANE_DISPLAY_DEFERRED: use an isolated hosted Mac for focus, Spaces and system input.",
              file=sys.stderr)
        raise SystemExit(DEFERRED)


def check_swift(args):
    if not shared_mac():
        return
    # Each --filter adds matches. Never let an additional UI filter ride along.
    filters = []
    it = iter(args)
    for arg in it:
        if arg in ("-Xswiftc", "-Xcc", "-Xcxx", "-Xlinker", "--skip", "--scratch-path", "--sdk", "--triple"):
            next(it, None)
        elif arg == "--":
            break
        elif arg in ("--filter", "--specifier"):
            filters.append(next(it, ""))
        elif arg.startswith(("--filter=", "--specifier=")):
            filters.append(arg.split("=", 1)[1])
        elif arg in ("--list-tests", "-l", "--help", "-h", "--version"):
            return
    if not filters or any(scope not in BACKGROUND_SCOPES for f in filters for scope in f.split("|")):
        require_isolated()


class SecondarySession:
    """Measure idle duration and display identity only. No events or pixels."""
    def __init__(self):
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        self.idle = cg.CGEventSourceSecondsSinceLastEventType
        self.idle.argtypes = [ctypes.c_int, ctypes.c_uint32]
        self.idle.restype = ctypes.c_double
        class Bounds(ctypes.Structure):
            _fields_ = [(key, ctypes.c_double) for key in ("x", "y", "width", "height")]

        self.displays = cg.CGGetActiveDisplayList
        self.bounds = cg.CGDisplayBounds
        self.bounds.argtypes = [ctypes.c_uint32]
        self.bounds.restype = Bounds
        self.mirrored = cg.CGDisplayIsInMirrorSet
        self.mirrored.argtypes = [ctypes.c_uint32]
        self.mirrored.restype = ctypes.c_uint32
        self.started = self.clock()
        self.layout = self.current()
        idle = self.idle(1, 0xffffffff)
        if len(self.layout) != 2 or not math.isfinite(idle) or idle < 5:
            print("NEARPANE_DISPLAY_DEFERRED: secondary display or idle session unavailable.", file=sys.stderr)
            raise SystemExit(DEFERRED)

    @staticmethod
    def clock():
        import time
        return time.monotonic()

    def current(self):
        ids = (ctypes.c_uint32 * 3)()
        count = ctypes.c_uint32()
        if self.displays(3, ids, ctypes.byref(count)):
            return ()
        if count.value != 2 or any(self.mirrored(i) for i in ids[:2]):
            return ()
        return tuple((i, bytes(self.bounds(i))) for i in ids[:2])

    def resumed(self):
        elapsed = self.clock() - self.started
        idle = self.idle(1, 0xffffffff)
        return self.current() != self.layout or not math.isfinite(idle) or idle < elapsed


if __name__ == "__main__":
    check_swift(sys.argv[1:])