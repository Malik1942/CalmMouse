import XCTest
@testable import CalmMouseCore

final class OnboardingRouteTests: XCTestCase {
    private let head: [OnboardingStep] = [.devices, .detect, .permission]

    func testNothingFoundEndsWithThePermission() {
        // The page that says it is allowed also says goodbye: two pages with a green check were one too many.
        XCTAssertEqual(OnboardingRoute.steps(for: []), head)
    }

    func testMagicMouseKeepsPresetAndTryIt() {
        XCTAssertEqual(OnboardingRoute.steps(for: [.magicMouse]), head + [.preset, .tryIt])
    }

    func testWheelMouseGetsItsPage() {
        XCTAssertEqual(OnboardingRoute.steps(for: [.wheelMouse]), head + [.wheel])
    }

    func testControllerGetsItsPage() {
        XCTAssertEqual(OnboardingRoute.steps(for: [.controller]), head + [.controller])
    }

    func testSeveralKindsRunInAFixedOrder() {
        XCTAssertEqual(OnboardingRoute.steps(for: [.controller, .magicMouse]),
                       head + [.preset, .tryIt, .controller])
        XCTAssertEqual(OnboardingRoute.steps(for: Set(DeviceKind.allCases)),
                       head + [.preset, .tryIt, .wheel, .controller])
    }

    func testTheMainDeviceIsTheMagicMouseWheneverThereIsOne() {
        XCTAssertEqual(DeviceKind.main(in: [.controller, .wheelMouse, .magicMouse]), .magicMouse)
        XCTAssertEqual(DeviceKind.main(in: [.controller, .wheelMouse]), .wheelMouse)
        XCTAssertEqual(DeviceKind.main(in: [.controller]), .controller)
        XCTAssertEqual(DeviceKind.main(in: []), .magicMouse)
    }
}
