import Combine
import XCTest
@testable import CalmMouse

/// What the welcome tour's pages keep looking at stops with its window. Its controller stays until
/// the next tour, and SwiftUI may keep the pages of a closed window too.
final class OnboardingChecksTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testNothingIsCheckedOnceTheyHaveStopped() {
        let checks = OnboardingChecks()
        var seen = 0
        let before = checks.every(0.01).sink { _ in seen += 1 }
        wait(0.2)
        XCTAssertGreaterThan(seen, 0)

        checks.stop()
        let atStop = seen
        // A page that is drawn again after that must not start over.
        let after = checks.every(0.01).sink { _ in seen += 1 }
        wait(0.2)
        XCTAssertEqual(seen, atStop)
        withExtendedLifetime((before, after)) {}
    }

    func testClosingTheTourStopsWhatItsPagesCheck() {
        let settings = Settings.shared
        let before = settings.onboardingCompleted
        defer { settings.onboardingCompleted = before }
        let tour = OnboardingWindowController(settings: settings, startsAtPermission: true, blockedCount: { 0 })
        tour.showWindow(nil)
        wait(0.1)
        XCTAssertTrue(tour.detector.isRunning)
        XCTAssertFalse(tour.checks.stopped)

        tour.close()
        XCTAssertFalse(tour.detector.isRunning)
        XCTAssertTrue(tour.checks.stopped)
    }
}
