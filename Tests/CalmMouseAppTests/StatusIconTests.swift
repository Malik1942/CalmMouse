import AppKit
import XCTest
@testable import CalmMouse

/// The menu-bar icon carries its warning color itself. On macOS 26 a status item that gets one through
/// `contentTintColor` is drawn black, its text too.
final class StatusIconTests: XCTestCase {
    /// The color in the middle of the icon, where the mouse is filled.
    private func middle(of image: NSImage) throws -> NSColor {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
        return try XCTUnwrap(bitmap.colorAt(x: 20, y: 15))
    }

    func testAWarningIsInItsOwnColor() throws {
        let image = try XCTUnwrap(AppDelegate.icon(named: "magicmouse.fill", warning: .systemYellow))
        XCTAssertFalse(image.isTemplate, "the menu bar would paint over the color")
        let color = try middle(of: image)
        XCTAssertGreaterThan(color.redComponent, 0.8)
        XCTAssertGreaterThan(color.greenComponent, 0.6)
        XCTAssertLessThan(color.blueComponent, 0.5)
    }

    func testWithNothingToWarnAboutItFollowsTheMenuBar() throws {
        XCTAssertTrue(try XCTUnwrap(AppDelegate.icon(named: "magicmouse.fill")).isTemplate)
    }
}
