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
