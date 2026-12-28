import XCTest
@testable import CalmMouseCore

/// How much CalmMouse is allowed to see, where that is set, and when the event
/// tap has to be started, rebuilt or given up on until a relaunch.
final class MouseAccessTests: XCTestCase {

    // MARK: Access

    func testBeforePerAppAccessTrustedMeansEveryApp() {
        XCTAssertEqual(MouseAccess(trusted: true, trustedForEveryApp: nil), .everyApp)
        XCTAssertEqual(MouseAccess(trusted: false, trustedForEveryApp: nil), .none)
    }

    func testTrustedForOneAppIsNotAccessToEveryApp() {
        // macOS 27.3: AXIsProcessTrusted() is already true when a single app was allowed.
        XCTAssertEqual(MouseAccess(trusted: true, trustedForEveryApp: false), .chosenApps)
    }

    func testTrustedForEveryAppIsFullAccess() {
        XCTAssertEqual(MouseAccess(trusted: true, trustedForEveryApp: true), .everyApp)
        XCTAssertEqual(MouseAccess(trusted: false, trustedForEveryApp: true), .everyApp)
    }

    func testNotTrustedIsNoAccess() {
        XCTAssertEqual(MouseAccess(trusted: false, trustedForEveryApp: false), .none)
    }

    // MARK: Which list it is in

    func testTheListChangedInMacOS273() {
        XCTAssertEqual(PermissionPane(macOSMajor: 13, minor: 0), .accessibility)
        XCTAssertEqual(PermissionPane(macOSMajor: 26, minor: 6), .accessibility)
        XCTAssertEqual(PermissionPane(macOSMajor: 27, minor: 0), .accessibility)
        XCTAssertEqual(PermissionPane(macOSMajor: 27, minor: 2), .accessibility)
        XCTAssertEqual(PermissionPane(macOSMajor: 27, minor: 3), .protectionOverride)
        XCTAssertEqual(PermissionPane(macOSMajor: 28, minor: 0), .protectionOverride)
    }

    // MARK: Starting the tap

    func testStartsTheTapOnceAllowed() {
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .none, enabled: true, running: false), .wait)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: false), .start)
    }

    func testARunningTapIsLeftAlone() {
        var supervisor = TapSupervisor()
        _ = supervisor.next(access: .everyApp, enabled: true, running: false)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: true), .settled)
    }

    func testAPausedCalmMouseStopsTheTap() {
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: false, running: true), .stop)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: false, running: false), .settled)
    }

    func testAFailedStartIsTriedAgain() {
        // 1.4.1 tried once, ignored the answer and never looked again.
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: false), .start)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: false), .start)
    }

    func testATapMadeForChosenAppsIsRebuiltWhenEveryAppIsAllowed() {
        // A tap made with access to chosen apps gets no events, and widening the access
        // doesn't wake it up.
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .chosenApps, enabled: true, running: false), .start)
        XCTAssertEqual(supervisor.next(access: .chosenApps, enabled: true, running: true), .wait)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: true), .restart)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: true), .settled)
    }

    func testATapThatOutlivedItsPermissionIsRebuiltWhenItComesBack() {
        var supervisor = TapSupervisor()
        _ = supervisor.next(access: .everyApp, enabled: true, running: false)
        XCTAssertEqual(supervisor.next(access: .none, enabled: true, running: true), .wait)
        XCTAssertEqual(supervisor.next(access: .everyApp, enabled: true, running: true), .restart)
    }

    // MARK: Asking for a relaunch

    func testAsksForARelaunchAfterSeveralFailedStartsWithFullAccess() {
        var supervisor = TapSupervisor()
        for _ in 0..<TapSupervisor.failuresBeforeRelaunch {
            XCTAssertFalse(supervisor.needsRelaunch)
            _ = supervisor.next(access: .everyApp, enabled: true, running: false)
        }
        // The last attempt's result is only known at the next look.
        XCTAssertFalse(supervisor.needsRelaunch)
        _ = supervisor.next(access: .everyApp, enabled: true, running: false)
        XCTAssertTrue(supervisor.needsRelaunch)
    }

    func testMissingAccessIsNeverBlamedOnTheRunningApp() {
        // With no access, or with chosen apps only, the fix is in System Settings.
        var supervisor = TapSupervisor()
        for _ in 0..<20 { _ = supervisor.next(access: .chosenApps, enabled: true, running: false) }
        XCTAssertFalse(supervisor.needsRelaunch)
        for _ in 0..<20 { _ = supervisor.next(access: .none, enabled: true, running: false) }
        XCTAssertFalse(supervisor.needsRelaunch)
    }

    func testTheRelaunchHintGoesAwayOnceTheTapRunsOrCalmMouseIsPaused() {
        var supervisor = TapSupervisor()
        for _ in 0..<20 { _ = supervisor.next(access: .everyApp, enabled: true, running: false) }
        XCTAssertTrue(supervisor.needsRelaunch)
        _ = supervisor.next(access: .everyApp, enabled: true, running: true)
        XCTAssertFalse(supervisor.needsRelaunch)
        for _ in 0..<20 { _ = supervisor.next(access: .everyApp, enabled: true, running: false) }
        _ = supervisor.next(access: .everyApp, enabled: false, running: false)
        XCTAssertFalse(supervisor.needsRelaunch)
    }

    // MARK: Allowed while running, on macOS 27.3

    func testAccessGivenToARunningAppNeedsARelaunchUntilEventsArrive() {
        // The permission shows up at once, but events reach only a freshly opened app. The tap
        // can be made, so a running tap proves nothing.
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .none, eventAccess: false, enabled: true, running: false), .wait)
        XCTAssertFalse(supervisor.needsRelaunch)
        XCTAssertEqual(supervisor.next(access: .everyApp, eventAccess: false, enabled: true, running: false), .start)
        XCTAssertTrue(supervisor.needsRelaunch)
        XCTAssertEqual(supervisor.next(access: .everyApp, eventAccess: false, enabled: true, running: true), .wait)
        XCTAssertTrue(supervisor.needsRelaunch)
        // If events do start arriving, the tap made without them is rebuilt.
        XCTAssertEqual(supervisor.next(access: .everyApp, eventAccess: true, enabled: true, running: true), .restart)
        XCTAssertFalse(supervisor.needsRelaunch)
    }

    func testAnAppThatStartedWithFullAccessIsNeverAskedToRelaunchForIt() {
        // Also after the relaunch, or it would be asked again and again.
        var supervisor = TapSupervisor()
        XCTAssertEqual(supervisor.next(access: .everyApp, eventAccess: false, enabled: true, running: false), .start)
        XCTAssertEqual(supervisor.next(access: .everyApp, eventAccess: false, enabled: true, running: true), .settled)
        XCTAssertFalse(supervisor.needsRelaunch)
    }

    func testAPausedCalmMouseAsksForTheRelaunchWhenItIsTurnedOn() {
        var supervisor = TapSupervisor()
        _ = supervisor.next(access: .none, eventAccess: false, enabled: false, running: false)
        _ = supervisor.next(access: .everyApp, eventAccess: false, enabled: false, running: false)
        XCTAssertFalse(supervisor.needsRelaunch)
        _ = supervisor.next(access: .everyApp, eventAccess: false, enabled: true, running: false)
        XCTAssertTrue(supervisor.needsRelaunch)
    }
}

/// What the permission page has to ask for.
final class PermissionNeedTests: XCTestCase {
    func testNothingIsNeededWithFullAccess() {
        for pane in [PermissionPane.accessibility, .protectionOverride] {
            XCTAssertNil(PermissionNeed(pane: pane, access: .everyApp, needsRelaunch: false))
        }
    }

    func testBeforeMacOS273TheAppIsTurnedOnInAList() {
        XCTAssertEqual(PermissionNeed(pane: .accessibility, access: .none, needsRelaunch: false), .turnOn)
    }

    func testFromMacOS273TheAppIsAddedStepByStep() {
        XCTAssertEqual(PermissionNeed(pane: .protectionOverride, access: .none, needsRelaunch: false), .add)
    }

    func testWhatIsShownStaysUntilTheTapRunsOrNeedsARelaunch() {
        // Just allowed: "You're all set" has to wait until that is true.
        func next(_ access: MouseAccess, needsRelaunch: Bool = false, tapIsStarting: Bool) -> PermissionNeed? {
            .next(after: .turnOn, pane: .accessibility, access: access, needsRelaunch: needsRelaunch, tapIsStarting: tapIsStarting)
        }
        XCTAssertEqual(next(.everyApp, tapIsStarting: true), .turnOn)
        XCTAssertNil(next(.everyApp, tapIsStarting: false))
        XCTAssertEqual(next(.everyApp, needsRelaunch: true, tapIsStarting: true), .relaunch)
        XCTAssertEqual(next(.none, tapIsStarting: true), .turnOn)
    }

    func testAccessToSomeAppsHasToBeWidened() {
        XCTAssertEqual(PermissionNeed(pane: .protectionOverride, access: .chosenApps, needsRelaunch: false), .widen)
    }

    func testFullAccessThatDoesNotWorkYetNeedsARelaunch() {
        XCTAssertEqual(PermissionNeed(pane: .protectionOverride, access: .everyApp, needsRelaunch: true), .relaunch)
        XCTAssertEqual(PermissionNeed(pane: .accessibility, access: .everyApp, needsRelaunch: true), .relaunch)
    }

    // MARK: A permission that goes away while CalmMouse runs

    func testAPermissionGoingAwayIsNewsOnce() {
        var watch = PermissionWatch()
        XCTAssertFalse(watch.wentMissing(nil, enabled: true))
        XCTAssertTrue(watch.wentMissing(.turnOn, enabled: true))
        XCTAssertFalse(watch.wentMissing(.turnOn, enabled: true), "already said")
        XCTAssertFalse(watch.wentMissing(.widen, enabled: true), "still missing, in another way")
        XCTAssertFalse(watch.wentMissing(nil, enabled: true))
        XCTAssertTrue(watch.wentMissing(.widen, enabled: true), "gone again")
    }

    func testAPermissionMissingFromTheStartIsNoNews() {
        // Opening CalmMouse shows what is missing by itself.
        var watch = PermissionWatch()
        XCTAssertFalse(watch.wentMissing(.turnOn, enabled: true))
    }

    func testWhilePausedNothingIsMissed() {
        var watch = PermissionWatch()
        XCTAssertFalse(watch.wentMissing(nil, enabled: true))
        XCTAssertFalse(watch.wentMissing(.turnOn, enabled: false))
        XCTAssertTrue(watch.wentMissing(.turnOn, enabled: true), "turned back on, and it can't work")
    }
}
