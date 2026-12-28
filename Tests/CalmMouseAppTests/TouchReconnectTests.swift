import CalmMouseCore
import XCTest
@testable import CalmMouse

/// Tap to click goes on after the Magic Mouse was away, however short that was and whether or not
/// CalmMouse was awake to see it.
final class TouchReconnectTests: XCTestCase {
    /// A Magic Mouse that can drop off and come back. The device stays the same, the connection doesn't.
    private final class Mouse {
        let device = Multitouch.DeviceRef.allocate(byteCount: 1, alignment: 1)
        var connection: UInt64 = 1
        var isAway = false
        /// The connections CalmMouse listens to; one that is gone has nothing more to say.
        var heard: [UInt64] = []

        var source: TouchSource {
            TouchSource(devices: { (nil, self.isAway ? [] : [self.device]) },
                        connection: { _ in self.connection },
                        listen: { _, _ in self.heard.append(self.connection) },
                        unlisten: { _, _ in self.heard.removeAll() })
        }
        deinit { device.deallocate() }
    }

    private let mouse = Mouse()
    private lazy var taps = TapController(recognizer: TapRecognizer(), source: mouse.source)

    override func setUpWithError() throws {
        try XCTSkipUnless(TapController.isSupported, "no MultitouchSupport on this Mac")
        taps.start()
        XCTAssertEqual(mouse.heard, [1])
    }

    override func tearDown() { taps.stop() }

    func testAMouseThatCameBackBetweenTwoLooksIsHeardAgain() {
        mouse.connection = 2
        taps.rescan()
        XCTAssertEqual(mouse.heard, [2])
    }

    func testAMouseThatStayedIsLeftAlone() {
        mouse.heard = []        // so that listening again would show
        taps.rescan()
        XCTAssertEqual(mouse.heard, [])
    }

    func testAMouseThatIsAwayIsHeardOnceItIsBack() {
        mouse.isAway = true
        taps.rescan()
        XCTAssertFalse(taps.isListening)
        mouse.isAway = false
        taps.rescan()
        XCTAssertEqual(mouse.heard, [1])
    }

    func testWakingTheMacListensAgainEvenIfNothingLooksChanged() {
        mouse.heard = []        // the touches stopped coming while the Mac slept
        taps.listenAgain()
        XCTAssertEqual(mouse.heard, [1])
    }

    func testWakingTheMacStartsNothingWhileTapToClickIsOff() {
        taps.stop()
        taps.listenAgain()
        XCTAssertEqual(mouse.heard, [])
        XCTAssertFalse(taps.isListening)
    }
}
