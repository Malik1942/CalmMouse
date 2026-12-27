import SwiftUI
import XCTest
import CalmMouseCore
@testable import CalmMouse

/// The small window that stays beside System Settings and shows where to click.
final class PermissionGuideTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1728, height: 1080)
    private let guide = CGSize(width: 320, height: 500)

    // MARK: Where it goes

    func testItSitsToTheRightOfSystemSettingsLevelWithItsTop() {
        let settings = CGRect(x: 427, y: 300, width: 723, height: 708)
        XCTAssertEqual(GuidePlacement.origin(for: guide, beside: settings, in: screen),
                       CGPoint(x: 1150 + 12, y: 1008 - 500))
    }

    func testItGoesToTheLeftWhenThereIsOnlyRoomThere() {
        let settings = CGRect(x: 1000, y: 300, width: 723, height: 708)
        XCTAssertEqual(GuidePlacement.origin(for: guide, beside: settings, in: screen).x, 1000 - 12 - 320)
    }

    func testItNeverCoversSystemSettingsOnASmallMacBook() {
        // 1440 points wide, with System Settings in the middle.
        let small = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let settings = CGRect(x: 358, y: 100, width: 723, height: 708)
        let origin = GuidePlacement.origin(for: guide, beside: settings, in: small)
        XCTAssertFalse(CGRect(origin: origin, size: guide).intersects(settings))
        XCTAssertTrue(small.contains(CGRect(origin: origin, size: guide)))
    }

    func testWithRoomOnNeitherSideItCoversTheSidebarAndNotTheSwitches() {
        // A MacBook set to "Larger Text" is 1280 or 1147 points wide. The switches and buttons to
        // click are at the right edge of System Settings; its sidebar is 215 points wide.
        for width in [1280.0, 1147] {
            let small = CGRect(x: 0, y: 0, width: width, height: 745)
            let settings = CGRect(x: (width - 723) / 2, y: 20, width: 723, height: 708)
            let frame = CGRect(origin: GuidePlacement.origin(for: guide, beside: settings, in: small), size: guide)
            XCTAssertTrue(small.contains(frame))
            XCTAssertLessThan(frame.maxX, settings.minX + 215)
        }
    }

    func testItStaysOnTheScreenWhenSystemSettingsSitsLow() {
        let settings = CGRect(x: 427, y: -400, width: 723, height: 708)
        let frame = CGRect(origin: GuidePlacement.origin(for: guide, beside: settings, in: screen), size: guide)
        XCTAssertTrue(screen.contains(frame))
    }

    func testWithoutSystemSettingsItWaitsAtTheRightEdge() {
        let frame = CGRect(origin: GuidePlacement.origin(for: guide, beside: nil, in: screen), size: guide)
        XCTAssertTrue(screen.contains(frame))
        XCTAssertEqual(frame.maxX, screen.maxX - 12)
    }

    func testWindowListFramesAreTurnedUpsideDown() {
        // The window list measures from the top of the first screen, AppKit from its bottom.
        XCTAssertEqual(GuidePlacement.appKitFrame(CGRect(x: 427, y: 56, width: 723, height: 708), primaryScreenHeight: 1117),
                       CGRect(x: 427, y: 353, width: 723, height: 708))
    }

    // MARK: What it shows

    func testEveryNeedThatIsMetInSystemSettingsHasSteps() {
        XCTAssertEqual(GuideStep.steps(for: .turnOn).map(\.picture), [.listSwitch])
        XCTAssertEqual(GuideStep.steps(for: .add).map(\.picture), [.addButton, .overrideButton, .warnings, .allowButton])
        XCTAssertEqual(GuideStep.steps(for: .widen).map(\.picture), [.listInfo, .wholeMacSwitch])
    }

    func testARelaunchIsNotDoneInSystemSettings() {
        XCTAssertEqual(GuideStep.steps(for: .relaunch).count, 0)
    }

    // MARK: One line each

    // Tests see the English texts, the longest ones.

    func testThePermissionRowInSettingsIsOneLine() {
        func height(_ row: some View) -> CGFloat {
            let form = Form { row }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
            return NSHostingView(rootView: form.frame(width: Theme.Size.paneWidth)).fittingSize.height
        }
        let oneLine = height(LabeledContent("Mouse") { Button("Open") {} })
        for need in [PermissionNeed.turnOn, .add, .widen, .relaunch] {
            XCTAssertEqual(height(PermissionRow(need: need)), oneLine, accuracy: 4, "\(need)")
        }
    }

    func testEveryTextInTheGuideIsOneLine() {
        func height(_ text: some View) -> CGFloat {
            NSHostingView(rootView: text.fixedSize(horizontal: false, vertical: true)
                .frame(width: PermissionGuideView.textWidth)).fittingSize.height
        }
        for step in [PermissionNeed.turnOn, .add, .widen].flatMap(GuideStep.steps) {
            XCTAssertEqual(height(Text(LocalizedStringKey(step.text))), height(Text(verbatim: "Click")), step.text)
            guard let detail = step.detail else { continue }
            XCTAssertEqual(height(Text(detail).detailText()), height(Text(verbatim: "Click").detailText()), detail)
        }
    }
}
