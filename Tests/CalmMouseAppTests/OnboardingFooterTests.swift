import SwiftUI
import XCTest
@testable import CalmMouse

final class OnboardingFooterTests: XCTestCase {

    @MainActor
    func testTheDotsStayInTheMiddleWhateverTheButtonSays() throws {
        for title in ["Later", "Continue", "Start Using CalmMouse"] {
            XCTAssertEqual(try middleOfTheDots(next: title), 340, accuracy: 1, title)
        }
    }

    /// Where the dots sit in a 680 point wide window, read from the pixels between the two buttons.
    @MainActor
    private func middleOfTheDots(next title: String) throws -> Double {
        let footer = OnboardingFooter(count: 3, index: 1, back: {}, next: { Text(verbatim: title) }).frame(width: 680)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: footer).cgImage))
        let row = bitmap.pixelsHigh / 2
        let empty = bitmap.colorAt(x: 150, y: row)
        let dots = (150..<480).filter { bitmap.colorAt(x: $0, y: row) != empty }
        return Double(try XCTUnwrap(dots.first) + XCTUnwrap(dots.last) + 1) / 2
    }
}
