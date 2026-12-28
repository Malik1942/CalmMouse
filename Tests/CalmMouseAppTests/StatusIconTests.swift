import AppKit
import XCTest
@testable import CalmMouse

/// The menu-bar icon: a mouse filled to its battery level. It carries its red itself, because on macOS 26 a
/// status item that gets a color through `contentTintColor` is drawn black, its text too.
final class StatusIconTests: XCTestCase {
    /// The icon at four pixels a point, in its own proportions.
    private func bitmap(of image: NSImage) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 4), pixelsHigh: Int(image.size.height * 4), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        return bitmap
    }

    /// The color halfway across the icon, at this share of its height from the top.
    private func color(of image: NSImage, at height: Double) throws -> NSColor {
        let bitmap = try bitmap(of: image)
        return try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: Int(Double(bitmap.pixelsHigh) * height)))
    }

    private func pixels(of image: NSImage) throws -> [NSColor] {
        let bitmap = try bitmap(of: image)
        return (0..<bitmap.pixelsHigh).flatMap { y in
            (0..<bitmap.pixelsWide).compactMap { bitmap.colorAt(x: $0, y: y) }
        }
    }

    /// How much of the icon is drawn, in pixels.
    private func ink(of image: NSImage?) throws -> CGFloat {
        try pixels(of: XCTUnwrap(image)).reduce(0) { $0 + $1.alphaComponent }
    }

    // MARK: What the icon says

    private func statusIcon(working: Bool = true, connected: Bool = true, percent: Int? = 60, low: Bool = false) throws -> NSImage {
        try XCTUnwrap(AppDelegate.statusIcon(working: working, connected: connected, percent: percent, low: low))
    }

    func testAConnectedMouseIsFilledToItsBattery() throws {
        XCTAssertEqual(try ink(of: statusIcon(percent: 60)), try ink(of: AppDelegate.icon(filledTo: 60)))
        XCTAssertEqual(try ink(of: statusIcon(percent: nil)), try ink(of: AppDelegate.icon(named: "magicmouse.fill")),
                       "a mouse that reports no level is the solid one")
    }

    func testWithNoMouseItIsHollow() throws {
        let hollow = try ink(of: AppDelegate.icon(named: "magicmouse"))
        XCTAssertEqual(try ink(of: statusIcon(connected: false, percent: nil)), hollow)
    }

    func testWhileCalmMouseCannotWorkItIsHollowAndPlain() throws {
        // Paused, or missing a permission. The menu bar dims it too.
        let icon = try statusIcon(working: false, percent: 9, low: true)
        XCTAssertEqual(try ink(of: icon), try ink(of: AppDelegate.icon(named: "magicmouse")))
        XCTAssertTrue(icon.isTemplate, "no color")
    }

    func testOnlyALowBatteryHasAColor() throws {
        XCTAssertTrue(try statusIcon(percent: 60).isTemplate)
        XCTAssertFalse(try statusIcon(percent: 9, low: true).isTemplate)
    }

    // MARK: The battery as the mouse's fill

    func testTheFillRisesWithTheBattery() throws {
        let hollow = try ink(of: AppDelegate.icon(named: "magicmouse"))
        let solid = try ink(of: AppDelegate.icon(named: "magicmouse.fill"))
        let levels = try stride(from: 0, through: 100, by: 10).map { try ink(of: AppDelegate.icon(filledTo: $0)) }

        XCTAssertEqual(levels[0], hollow, accuracy: 0.02 * (solid - hollow), "an empty battery is a hollow mouse")
        XCTAssertEqual(levels[10], solid, accuracy: 0.02 * (solid - hollow), "a full battery is the usual icon")
        XCTAssertEqual(levels[5], (hollow + solid) / 2, accuracy: 0.1 * (solid - hollow))
        for (lower, higher) in zip(levels, levels.dropFirst()) { XCTAssertLessThan(lower, higher) }
    }

    func testItFillsFromTheBottom() throws {
        let half = try XCTUnwrap(AppDelegate.icon(filledTo: 50))
        XCTAssertLessThan(try color(of: half, at: 0.4).alphaComponent, 0.1)
        XCTAssertGreaterThan(try color(of: half, at: 0.6).alphaComponent, 0.9)
    }

    func testALowMouseIsRedAllOver() throws {
        let image = try XCTUnwrap(AppDelegate.icon(filledTo: 9, warning: .systemRed))
        XCTAssertFalse(image.isTemplate, "the menu bar would paint over the color")
        for color in try pixels(of: image) where color.alphaComponent > 0.5 {
            XCTAssertGreaterThan(color.redComponent, 0.8)
            XCTAssertLessThan(color.greenComponent, 0.4)
        }
    }

    func testTheFillLooksLikeTheUsualIconOtherwise() throws {
        let usual = try XCTUnwrap(AppDelegate.icon(named: "magicmouse.fill"))
        let filled = try XCTUnwrap(AppDelegate.icon(filledTo: 60))
        XCTAssertTrue(filled.isTemplate, "it follows the menu bar's color")
        XCTAssertEqual(filled.size, usual.size)
        // The menu bar centers a system symbol by its size and every other image by its alignment rect.
        XCTAssertEqual(filled.alignmentRect, NSRect(origin: .zero, size: usual.size),
                       "it would jump by a pixel when the switch is turned on")
        XCTAssertEqual(filled.accessibilityDescription, usual.accessibilityDescription)
        XCTAssertEqual(try ink(of: AppDelegate.icon(filledTo: nil)), try ink(of: usual), "no level to show")
    }
}
