import XCTest
import CoreGraphics
import CalmMouseCore
@testable import CalmMouse

/// Decisions the app makes around the event tap: what a glide posts, when its frame clock has
/// stalled, which speed a mouse gets, when tap-to-click runs, and whose battery a line shows.
final class AppBehaviourTests: XCTestCase {

    // MARK: Smooth scrolling

    func testGlideFramesNeverCarryModifierKeys() {
        // A glide only starts from a tick with no ⌘, ⌃ or ⌥ (those are zoom notches and pass
        // through), and its Shift has already become sideways travel. Any of those keys held
        // now was pressed after the glide began and must not turn the rest of it into zoom.
        let live: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskAlphaShift]
        let flags = WheelSmoothDriver.glideFlags(from: live)
        XCTAssertFalse(flags.contains(.maskCommand))
        XCTAssertFalse(flags.contains(.maskControl))
        XCTAssertFalse(flags.contains(.maskAlternate))
        XCTAssertFalse(flags.contains(.maskShift))
        XCTAssertTrue(flags.contains(.maskAlphaShift), "keys that don't change scrolling are kept")
    }

    func testFrameClockCountsAsStalledOnlyAfterALongSilence() {
        // Frames arrive every 8–17 ms. A quarter of a second without one means the display
        // link has stopped (its display went away), and waiting for it would leave the wheel dead.
        XCTAssertFalse(WheelSmoothDriver.clockStalled(lastFrame: 10, now: 10.017))
        XCTAssertFalse(WheelSmoothDriver.clockStalled(lastFrame: 10, now: 10.2))
        XCTAssertTrue(WheelSmoothDriver.clockStalled(lastFrame: 10, now: 10.3))
    }

    // MARK: Tracking speed

    private let magicMouse = DeviceIdentifier.DeviceInfo(product: "Magic Mouse", vendorID: 0x004C,
                                                          productID: 0x0269, transport: "Bluetooth")
    private let otherMouse = DeviceIdentifier.DeviceInfo(product: "MCHOSE A7 Ultra", vendorID: 0x5D,
                                                          productID: 0x4762, transport: "Bluetooth Low Energy",
                                                          usages: [.mouse])

    private func speed(_ info: DeviceIdentifier.DeviceInfo, _ type: MouseTypeSetting) -> Double? {
        PointerSpeedController.speed(for: info, mouseType: type, magicMouse: 0.5, wheelMouse: -0.5)
    }

    func testAutomaticGivesEachMouseItsOwnSpeed() {
        XCTAssertEqual(speed(magicMouse, .automatic), 0.5)
        XCTAssertEqual(speed(otherMouse, .automatic), -0.5)
    }

    func testMagicMouseTypeGivesAMisdetectedMouseTheMagicMouseSpeed() {
        // Mouse type → Magic Mouse shows only the Magic Mouse pane, so its slider is the one
        // the user can move, and it has to reach the mouse they told us about.
        XCTAssertEqual(speed(otherMouse, .magicMouse), 0.5)
        XCTAssertEqual(speed(magicMouse, .magicMouse), 0.5)
    }

    func testWheelTypeLeavesTheMagicMouseAtItsNormalSpeed() {
        // The event tap leaves a Magic Mouse alone under this setting. A speed chosen for it
        // earlier would otherwise stay on it until it reconnects, so it goes back to normal.
        XCTAssertEqual(speed(magicMouse, .wheelMouse), 0)
        XCTAssertEqual(speed(otherMouse, .wheelMouse), -0.5)
        // Never chosen: never written.
        XCTAssertNil(PointerSpeedController.speed(for: magicMouse, mouseType: .wheelMouse,
                                                  magicMouse: nil, wheelMouse: -0.5))
    }

    func testEachConnectionHasItsOwnKeyAndTheNameIsShared() {
        // Measured 2026-11-15: the same MCHOSE A7 Ultra is 005D:4762 over Bluetooth LE and
        // 5253:0011 through its USB receiver.
        let receiver = DeviceIdentifier.DeviceInfo(product: "MCHOSE A7 Ultra", vendorID: 0x5253,
                                                   productID: 0x0011, transport: "USB", usages: [.mouse])
        XCTAssertEqual(otherMouse.settingsKey, "005D:4762:MCHOSE A7 Ultra")
        XCTAssertEqual(receiver.settingsKey, "5253:0011:MCHOSE A7 Ultra")
    }

    func testAMouseWithNoNameIsKeptApartByItsIDs() {
        let unnamed = DeviceIdentifier.DeviceInfo(product: "", vendorID: 0x046D, productID: 0xC077, transport: "USB")
        XCTAssertEqual(unnamed.settingsKey, "046D:C077:")
    }

    // MARK: Finding a device's own settings

    private func saved(_ name: String, speed: Double?, at seconds: TimeInterval) -> WheelDevice {
        WheelDevice(name: name, wheel: WheelSettings(), trackingSpeed: speed,
                    updatedAt: Date(timeIntervalSince1970: seconds))
    }

    func testItsOwnSettingsComeFirst() {
        var index = DeviceSettingsIndex()
        index.wheels["005D:4762:MCHOSE A7 Ultra"] = saved("MCHOSE A7 Ultra", speed: 0.5, at: 10)
        index.wheels["5253:0011:MCHOSE A7 Ultra"] = saved("MCHOSE A7 Ultra", speed: -0.5, at: 20)
        XCTAssertEqual(index.wheelDevice(key: "005D:4762:MCHOSE A7 Ultra", name: "MCHOSE A7 Ultra")?.trackingSpeed, 0.5)
    }

    func testANewConnectionStartsFromTheSameNamedMouseChangedLast() {
        var index = DeviceSettingsIndex()
        index.wheels["005D:4762:MCHOSE A7 Ultra"] = saved("MCHOSE A7 Ultra", speed: 0.5, at: 10)
        index.wheels["AAAA:0001:MCHOSE A7 Ultra"] = saved("MCHOSE A7 Ultra", speed: 0.25, at: 30)
        XCTAssertEqual(index.wheelDevice(key: "5253:0011:MCHOSE A7 Ultra", name: "MCHOSE A7 Ultra")?.trackingSpeed,
                       0.25, "the one changed most recently")
        XCTAssertNil(index.wheelDevice(key: "1234:0001:Other", name: "Other"))
    }

    func testAMouseWithNoNameInheritsNothing() {
        var index = DeviceSettingsIndex()
        index.wheels["046D:C077:"] = saved("", speed: 0.5, at: 10)
        XCTAssertNil(index.wheelDevice(key: "046D:C078:", name: ""))
    }

    func testTreatAsIsInheritedTheSameWay() {
        var index = DeviceSettingsIndex()
        index.overrides["005D:4762:MCHOSE A7 Ultra"] =
            TypeOverride(name: "MCHOSE A7 Ultra", type: .magicMouse, updatedAt: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(index.typeOverride(key: "5253:0011:MCHOSE A7 Ultra", name: "MCHOSE A7 Ultra"), .magicMouse)
        XCTAssertNil(index.typeOverride(key: "0001:0001:Other", name: "Other"))
    }

    private let officeMouse = DeviceIdentifier.DeviceInfo(product: "Office Mouse", vendorID: 0x046D,
                                                           productID: 0xB034, transport: "Bluetooth Low Energy",
                                                           usages: [.mouse])

    private func serviceSpeed(_ info: DeviceIdentifier.DeviceInfo, devices: DeviceSettingsIndex = .init(),
                              enabled: Bool = true) -> Double? {
        PointerSpeedController.speed(forService: info, legacyType: .automatic, devices: devices,
                                     enabled: enabled, magicMouse: 0.5, wheelTemplate: -0.5)
    }

    func testEachWheelMouseGetsItsOwnTrackingSpeed() {
        var devices = DeviceSettingsIndex()
        devices.wheels[otherMouse.settingsKey] = saved("MCHOSE A7 Ultra", speed: 0.75, at: 1)
        XCTAssertEqual(serviceSpeed(otherMouse, devices: devices), 0.75)
        XCTAssertEqual(serviceSpeed(officeMouse, devices: devices), -0.5, "no speed of its own: the template")
        XCTAssertEqual(serviceSpeed(otherMouse, devices: devices, enabled: false), 0, "paused: back to normal")
    }

    func testTreatAsChangesOnlyThatMouse() {
        var devices = DeviceSettingsIndex()
        devices.overrides[officeMouse.settingsKey] = TypeOverride(name: "Office Mouse", type: .magicMouse, updatedAt: Date())
        XCTAssertEqual(serviceSpeed(officeMouse, devices: devices), 0.5, "now a Magic Mouse")
        XCTAssertEqual(serviceSpeed(otherMouse, devices: devices), -0.5)
    }

    func testPausedCalmMouseRestoresNormalSpeedOnlyWhereItChangedIt() {
        XCTAssertEqual(PointerSpeedController.effectiveSpeed(chosen: 0.5, enabled: true), 0.5)
        XCTAssertEqual(PointerSpeedController.effectiveSpeed(chosen: 0.5, enabled: false), 0)
        // Never chosen: never written, paused or not.
        XCTAssertNil(PointerSpeedController.effectiveSpeed(chosen: nil, enabled: true))
        XCTAssertNil(PointerSpeedController.effectiveSpeed(chosen: nil, enabled: false))
    }

    // MARK: The device list in Settings

    private func connected(_ name: String, _ kind: MouseKind?, vendor: Int = 0x5D, product: Int = 0x4762)
        -> ConnectedMouse {
        ConnectedMouse(name: name, kind: kind,
                       info: .init(product: name, vendorID: vendor, productID: product, transport: "Bluetooth"))
    }

    private func list(_ mice: [ConnectedMouse], overrides: [String: MouseTypeSetting] = [:],
                      remembered: Bool = false) -> [String] {
        MouseEnvironment.deviceList(connected: mice, typeOverride: { key, _ in overrides[key] ?? .automatic },
                                    rememberedMagicMouse: remembered)
            .map { "\($0.name)|\($0.kind?.rawValue ?? "none")|\($0.connected ? "on" : "off")" }
    }

    func testWithNothingConnectedTheMagicMouseShows() {
        XCTAssertEqual(list([]), ["Magic Mouse|magicMouse|off"])
    }

    func testOnlyAWheelMouseShowsAlone() {
        XCTAssertEqual(list([connected("Zed Mouse", .wheelMouse)]), ["Zed Mouse|wheelMouse|on"])
    }

    func testARememberedMagicMouseStaysWhileAsleep() {
        XCTAssertEqual(list([connected("Zed Mouse", .wheelMouse)], remembered: true),
                       ["Magic Mouse|magicMouse|off", "Zed Mouse|wheelMouse|on"])
    }

    func testMagicMiceFirstThenWheelMiceByNameThenTheRest() {
        let mice = [connected("Zed Mouse", .wheelMouse), connected("Old Mouse", nil),
                    connected("Ann Mouse", .wheelMouse, product: 0x1), connected("My Magic Mouse", .magicMouse)]
        XCTAssertEqual(list(mice), ["My Magic Mouse|magicMouse|on", "Ann Mouse|wheelMouse|on",
                                    "Zed Mouse|wheelMouse|on", "Old Mouse|none|on"])
    }

    func testTreatAsMovesAMouseToItsNewKind() {
        let zed = connected("Zed Mouse", .wheelMouse)
        XCTAssertEqual(list([zed], overrides: [zed.info.settingsKey: .magicMouse], remembered: true),
                       ["Zed Mouse|magicMouse|on"], "it is the Magic Mouse now, so no stand-in")
    }

    func testAMagicMouseSetToWheelIsLeftAloneAndNotDuplicated() {
        let magic = connected("My Magic Mouse", .magicMouse, vendor: 0x4C, product: 0x269)
        XCTAssertEqual(list([magic], overrides: [magic.info.settingsKey: .wheelMouse], remembered: true),
                       ["My Magic Mouse|none|on"])
    }

    func testTwoDifferentMiceWithOneNameAreListedApart() {
        let wired = ConnectedMouse(name: "USB Optical Mouse", kind: .wheelMouse,
                                   info: .init(product: "USB Optical Mouse", vendorID: 0x1, productID: 0x2, transport: "USB"))
        let wireless = ConnectedMouse(name: "USB Optical Mouse", kind: .wheelMouse,
                                      info: .init(product: "USB Optical Mouse", vendorID: 0x3, productID: 0x4,
                                                  transport: "Bluetooth Low Energy"))
        let entries = MouseEnvironment.deviceList(connected: [wired, wireless], typeOverride: { _, _ in .automatic },
                                                  rememberedMagicMouse: false)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Set(entries.compactMap(\.detail)), ["USB", "Bluetooth"], "told apart by how they connect")
    }

    func testAUniqueNameNeedsNoConnectionShown() {
        let entries = MouseEnvironment.deviceList(connected: [connected("Zed Mouse", .wheelMouse)],
                                                  typeOverride: { _, _ in .automatic }, rememberedMagicMouse: false)
        XCTAssertNil(entries.first?.detail)
    }

    // MARK: Other mouse utilities

    func testCalmMouseIsBusyOnlyWhereItHasSomethingOn() {
        func areas(enabled: Bool = true, magic: Bool = false, wheels: [WheelSettings] = [],
                   speed: Bool = false) -> Set<MouseUtilityArea> {
            ConflictMonitor.activeAreas(enabled: enabled, hasMagicMouse: magic, wheels: wheels,
                                        trackingSpeedChosen: speed)
        }
        XCTAssertEqual(areas(magic: true), [.magicMouseScrolling])
        XCTAssertEqual(areas(wheels: [WheelSettings()]), [], "a wheel mouse with everything off")
        XCTAssertEqual(areas(wheels: [WheelSettings(), WheelSettings(smooth: true)]), [.wheelScrolling])
        XCTAssertEqual(areas(speed: true), [.pointerSpeed])
        XCTAssertEqual(areas(enabled: false, magic: true, wheels: [WheelSettings(reverse: true)], speed: true), [],
                       "paused: nothing to clash with")
    }

    // MARK: Tap to click

    func testTapToClickRunsOnlyWhereItsSwitchIsShown() {
        XCTAssertTrue(TapController.shouldRun(enabled: true, tapToClick: true, mouseType: .automatic))
        XCTAssertTrue(TapController.shouldRun(enabled: true, tapToClick: true, mouseType: .magicMouse))
        // Mouse type → Scroll Wheel hides the Magic Mouse pane and the menu item, so the
        // switch can't be reached; the Magic Mouse is left alone like everywhere else.
        XCTAssertFalse(TapController.shouldRun(enabled: true, tapToClick: true, mouseType: .wheelMouse))
        XCTAssertFalse(TapController.shouldRun(enabled: false, tapToClick: true, mouseType: .automatic))
        XCTAssertFalse(TapController.shouldRun(enabled: true, tapToClick: false, mouseType: .automatic))
    }

    // MARK: Battery

    private let home = BatteryMonitor.Reading(percent: 80, deviceName: "Home Magic Mouse")
    private let office = BatteryMonitor.Reading(percent: 12, deviceName: "Office Magic Mouse")

    func testEachMagicMouseShowsItsOwnBattery() {
        XCTAssertEqual(BatteryMonitor.percent(of: "Home Magic Mouse", in: [home, office]), 80)
        XCTAssertEqual(BatteryMonitor.percent(of: "Office Magic Mouse", in: [home, office]), 12)
        XCTAssertNil(BatteryMonitor.percent(of: "Someone Else's Mouse", in: [home, office]))
        // One Magic Mouse whose two registry names differ still gets its level.
        XCTAssertEqual(BatteryMonitor.percent(of: "Magic Mouse", in: [office]), 12)
    }

    func testEveryConnectedMouseWithALevelIsWatched() {
        let levels = ["MCHOSE A7 Ultra": 9, "Office Magic Mouse": 50]
        let all = BatteryMonitor.readings(magicMice: [home], otherMice: ["MCHOSE A7 Ultra", "Silent Mouse"],
                                          level: { levels[$0] })
        XCTAssertEqual(all.map(\.deviceName), ["Home Magic Mouse", "MCHOSE A7 Ultra"],
                       "a mouse that reports no level is skipped")
        XCTAssertEqual(BatteryMonitor.lowest(all)?.deviceName, "MCHOSE A7 Ultra")
    }

    func testAMagicMouseIsNotCountedTwice() {
        let all = BatteryMonitor.readings(magicMice: [home], otherMice: ["Home Magic Mouse"], level: { _ in 3 })
        XCTAssertEqual(all, [home], "its registry reading wins")
    }

    func testTheLowBatteryWarningWatchesTheEmptiestMouse() {
        XCTAssertEqual(BatteryMonitor.lowest([home, office]), office)
        XCTAssertNil(BatteryMonitor.lowest([]))
    }

    func testTheMenuBarShowsTheEmptiestMouseOnlyWhenAsked() {
        XCTAssertEqual(BatteryMonitor.menuBarText([home, office], shown: true), "12%")
        XCTAssertNil(BatteryMonitor.menuBarText([home, office], shown: false))
        XCTAssertNil(BatteryMonitor.menuBarText([], shown: true), "no mouse reports a level")
    }

    func testTheMenuBarShowsNoPercentageUntilItIsTurnedOn() {
        // What someone who never touched the switch has: the registered default.
        _ = Settings.shared
        let registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
        XCTAssertEqual(registered["batteryPercentageInMenuBar"] as? Bool, false)
    }

    /// A monitor that reads these levels, one after the other, instead of the mice of this Mac.
    private func monitor(reading levels: [Int?]) -> BatteryMonitor {
        var next = levels.makeIterator()
        let monitor = BatteryMonitor()
        monitor.magicMice = {
            guard let level = next.next() ?? nil else { return [] }
            return [BatteryMonitor.Reading(percent: level, deviceName: "Magic Mouse")]
        }
        return monitor
    }

    func testAMouseIsLowOnlyWhileItsBatteryIs() {
        let monitor = monitor(reading: [80, 9, 87])
        monitor.poll()
        XCTAssertFalse(monitor.isLow)
        monitor.poll()
        XCTAssertTrue(monitor.isLow)
        monitor.poll()
        XCTAssertFalse(monitor.isLow, "it was charged")
    }

    func testNoMouseIsLowOnceItIsGone() {
        let monitor = monitor(reading: [9, nil])
        monitor.poll()
        XCTAssertTrue(monitor.isLow)
        monitor.poll()
        XCTAssertFalse(monitor.isLow)
    }

    func testLowIsWhatSettingsSays() {
        let monitor = monitor(reading: [18])
        monitor.poll()
        XCTAssertFalse(monitor.isLow, "the warning starts at 15%")
        monitor.threshold = 20
        XCTAssertTrue(monitor.isLow)
        monitor.enabled = false
        XCTAssertFalse(monitor.isLow, "the warning is off")
    }
}
