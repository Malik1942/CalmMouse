import XCTest
import CalmMouseCore
@testable import CalmMouse

/// Asking macOS what CalmMouse is allowed to do.
final class MousePermissionTests: XCTestCase {

    func testOnlyMacOS273CanTellSomeAppsFromEveryApp() {
        // The question needs constants that are new in 27.3. Without them the answer is nil,
        // and `MouseAccess` falls back to the plain trusted check.
        if #available(macOS 27.3, *) {
            XCTAssertNotNil(MousePermission.trustedForEveryApp())
        } else {
            XCTAssertNil(MousePermission.trustedForEveryApp())
        }
    }

    func testMacOSIsAskedOnceAndOnlyWithoutAnyAccess() {
        // Its dialog names the permission but not the reason, so it waits for the person's click.
        XCTAssertTrue(MousePermission.shouldAskMacOS(pane: .accessibility, access: .none, alreadyAsked: false))
        XCTAssertFalse(MousePermission.shouldAskMacOS(pane: .accessibility, access: .none, alreadyAsked: true))
        XCTAssertFalse(MousePermission.shouldAskMacOS(pane: .accessibility, access: .everyApp, alreadyAsked: false))
    }

    func testFromMacOS273TheListIsOpenedDirectly() {
        // That macOS never shows the dialog, so waiting for it would leave the button dead.
        XCTAssertFalse(MousePermission.shouldAskMacOS(pane: .protectionOverride, access: .none, alreadyAsked: false))
    }

    func testClosingTheTourToRelaunchIsNotFinishingIt() {
        // Quitting closes its window. After a relaunch for the permission the tour has to go on.
        let settings = Settings.shared
        let before = (settings.onboardingCompleted, settings.relaunchedForPermission)
        defer { (settings.onboardingCompleted, settings.relaunchedForPermission) = before }
        let tour = OnboardingWindowController(settings: settings, startsAtPermission: false, blockedCount: { 0 })

        settings.onboardingCompleted = false
        settings.relaunchedForPermission = true
        tour.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertFalse(settings.onboardingCompleted)

        settings.relaunchedForPermission = false
        tour.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertTrue(settings.onboardingCompleted)
    }

    func testClosingTheTourStopsItsPages() {
        // Its last page can be one that keeps checking something. The controller outlives the window.
        let settings = Settings.shared
        let before = settings.onboardingCompleted
        defer { settings.onboardingCompleted = before }
        final class Token {}
        var token: Token? = Token()
        weak var held = token       // the pages hold it for as long as they are there
        let tour = OnboardingWindowController(settings: settings, startsAtPermission: true,
                                              blockedCount: { [token] in token == nil ? 0 : 1 })
        token = nil
        tour.showWindow(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNotNil(held)

        // At once: a closed window may not be updated again.
        autoreleasepool { tour.close() }
        XCTAssertNil(held)
    }

    func testResettingTheGrantClearsEveryRecordTheEventTapDependsOn() {
        // A stale PostEvent or ListenEvent record keeps a tap denied after Accessibility was
        // granted again (Mos issue 1107, macOS 27.3).
        XCTAssertEqual(MousePermission.resetArguments(bundleID: "com.example.app"), [
            ["reset", "Accessibility", "com.example.app"],
            ["reset", "PostEvent", "com.example.app"],
            ["reset", "ListenEvent", "com.example.app"],
        ])
    }
}
