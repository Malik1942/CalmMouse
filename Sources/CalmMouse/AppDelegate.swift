import AppKit
import Combine
import ServiceManagement
import CalmMouseCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings.shared
    private let blocker = ScrollBlocker()
    private lazy var tap = EventTap(blocker: blocker)
    private let battery = BatteryMonitor()
    private let tapRecognizer = TapRecognizer()
    private lazy var tapToClick = TapController(recognizer: tapRecognizer)
    private let updater = UpdateChecker()
    private let mice = MouseEnvironment.shared
    private var miceChanges: AnyCancellable?
    private let pointerSpeed = PointerSpeedController()
    private let gamepad = GamepadController.shared

    private var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var tapSupervisor = TapSupervisor()
    private var permissionWatch = PermissionWatch()
    private var tapTimer: Timer?
    private var lastAccess: MouseAccess?

    // Menu items refreshed on open.
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// One line per connected mouse that reports its charge; rebuilt each time the menu opens.
    private var batteryLines: [NSMenuItem] = []
    private let permissionItem = NSMenuItem(title: L("Allow CalmMouse to See Your Mouse…"), action: #selector(openPermission), keyEquivalent: "")
    private let relaunchItem = NSMenuItem(title: L("Relaunch CalmMouse"), action: #selector(relaunch), keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "", action: #selector(openUpdate), keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: L("CalmMouse enabled"), action: #selector(toggleEnabled), keyEquivalent: "")
    private let perAppItem = NSMenuItem(title: L("Ignore scrolling in this app"), action: #selector(togglePerApp), keyEquivalent: "")
    private let controllerItem = NSMenuItem(title: L("Use controller as mouse"), action: #selector(toggleControllerPointer), keyEquivalent: "")
    private let starInviteItem = NSMenuItem(title: "", action: #selector(acceptStarInvite), keyEquivalent: "")
    /// How much of `tap.swallowedCount` is already in `settings.blockedScrollsTotal`.
    private var blockedScrollsSaved = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()

        // Tap-to-click context: physical Magic Mouse buttons and real scrolling both veto taps.
        tap.onMagicButton = { [weak self] isDown, t in self?.tapToClick.physicalButton(isDown: isDown, at: t) }
        tap.onMagicScroll = { [weak self] magnitude, t in self?.tapToClick.scrollActivity(deltaMagnitude: magnitude, at: t) }
        tapToClick.onDragPressChanged = { [weak self] clickState in self?.tap.syntheticDragClickState = clickState }
        // A device just sent its first event: a mouse was connected or woke up. Look again,
        // but not inside the tap callback, which the WindowServer is waiting on.
        tap.onNewDevice = { [weak self] in DispatchQueue.main.async { self?.mice.refresh() } }
        mice.refresh()
        // A mouse waking up or being connected with no window open.
        pointerSpeed.onMouseAppeared = { [weak self] in self?.mice.refresh() }
        mice.refreshWhenOneGoes()

        // Options + Create held on the controller: the same switch as the menu's.
        gamepad.onToggleRequested = { [weak self] in
            guard let self else { return }
            self.settings.controllerPointer.toggle()
            NSSound(named: self.settings.controllerPointer ? "Tink" : "Pop")?.play()
        }
        gamepad.start()

        applySettings()

        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: Settings.didChange, object: nil)
        // Per-app rules follow the frontmost app.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeAppChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(macWokeUp), name: NSWorkspace.didWakeNotification, object: nil)
        updateActiveApp()

        battery.onUpdate = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshStatusIcon() }
        }
        battery.otherMouseNames = { [weak self] in
            self?.mice.connected.filter { $0.kind != .magicMouse }.map(\.name) ?? []
        }
        battery.start()
        miceChanges = mice.$connected.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.miceChanged()
        }
        ConflictMonitor.shared.start(settings: settings, mice: mice)

        updater.onAvailabilityChanged = { [weak self] in self?.refreshMenu() }
        updater.start()

        superviseTap()

        NotificationCenter.default.addObserver(self, selector: #selector(sendFeedback),
                                               name: Feedback.sendRequested, object: nil)
        _ = settings.firstLaunchDate        // starts the invite's one-week clock
        NotificationCenter.default.addObserver(self, selector: #selector(openOnboarding),
                                               name: .calmMouseShowOnboarding, object: nil)

        // First run: the welcome tour walks through permission, presets and a try-out.
        // Later runs with permission revoked: don't sit silently in the menu bar doing
        // nothing — show the window that explains what's missing.
        let backForPermission = settings.relaunchedForPermission
        settings.relaunchedForPermission = false
        if !settings.onboardingCompleted {
            showOnboarding(atPermission: backForPermission)
        } else if MousePermission.need != nil || backForPermission {
            showSettings(on: .general)      // where the permission row is
        }

        // `CalmMouse --status` asks for a snapshot from outside the process.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(statusRequested),
            name: StatusReporter.refreshRequest, object: nil)
    }

    /// Re-opening the app from Finder/Spotlight while it's already running shows the settings
    /// window (a menu-bar app with no windows otherwise looks like nothing happened).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveBlockedScrolls()
        // Hand every mouse back at its normal speed; the next launch sets it again.
        applyPointerSpeeds(enabled: false)
        gamepad.setWanted(false)
        tap.stop()
        tapToClick.stop()
        battery.stop()
    }

    // MARK: Permission + tap lifecycle

    /// Starts, rebuilds or stops the event tap as `TapSupervisor` says, and keeps looking until
    /// nothing is missing: the permission can arrive, widen or go away at any time.
    private func superviseTap(settingsChanged: Bool = false) {
        let access = MousePermission.access
        let wasRunning = tap.isRunning
        let action = tapSupervisor.next(access: access, eventAccess: MousePermission.eventAccess,
                                        enabled: settings.enabled, running: wasRunning)
        switch action {
        case .start:
            tap.start()
        case .restart:
            tap.stop()
            tap.start()
        case .stop:
            tap.stop()
        case .wait, .settled:
            break
        }
        MousePermission.needsRelaunch = tapSupervisor.needsRelaunch
        MousePermission.tapIsStarting = settings.enabled && !(access == .everyApp && tap.isRunning)

        if action == .settled {
            tapTimer?.invalidate()
            tapTimer = nil
        } else if tapTimer == nil {
            tapTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                self?.superviseTap()
            }
        }

        if settingsChanged || access != lastAccess || tap.isRunning != wasRunning {
            lastAccess = access
            startWhatNeedsAccess()
        }
        refreshStatusIcon()

        // A dimmed icon doesn't tell why the mouse feels different all of a sudden. The tour shows it itself.
        if permissionWatch.wentMissing(MousePermission.need, enabled: settings.enabled), settings.onboardingCompleted {
            showSettings(on: .general)      // where the permission row is
        }
    }

    /// Posting the synthetic clicks and moving the pointer need the same grant as the event tap,
    /// so tap to click and the controller ride the same lifecycle.
    private func startWhatNeedsAccess() {
        let allowed = MousePermission.access != .none
        if allowed, TapController.shouldRun(enabled: settings.enabled, tapToClick: settings.tapToClick,
                                            mouseType: settings.mouseType) {
            tapToClick.start()
        } else {
            tapToClick.stop()
        }
        gamepad.setWanted(allowed && settings.enabled && settings.controllerPointer)
        writeStatusFile()
    }

    /// Every mouse's chosen speed, or its normal speed while CalmMouse is paused or quitting.
    private func applyPointerSpeeds(enabled: Bool) {
        let effective = { (chosen: Double?) in PointerSpeedController.effectiveSpeed(chosen: chosen, enabled: enabled) }
        pointerSpeed.mouseType = settings.mouseType
        pointerSpeed.devices = settings.index
        pointerSpeed.enabled = enabled
        pointerSpeed.magicMouseSpeed = effective(settings.chosenMagicMouseTrackingSpeed)
        pointerSpeed.wheelMouseSpeed = effective(settings.chosenWheelTrackingSpeed)
        pointerSpeed.apply()
    }

    private func applySettings() {
        blocker.rules = settings.ruleSet
        tapRecognizer.config = settings.tapConfig
        tap.treatUnknownContinuousAsMagicMouse = settings.treatUnknownContinuousAsMagicMouse
        tap.mouseType = settings.mouseType
        tap.devices = settings.index
        applyPointerSpeeds(enabled: settings.enabled)
        battery.enabled = settings.batteryWarningEnabled
        battery.threshold = settings.batteryWarningThreshold
        gamepad.update(config: settings.controllerConfig)
        gamepad.pauseInGames = settings.controllerPauseInGames
    }

    @objc private func settingsChanged() {
        applySettings()
        ConflictMonitor.shared.refresh()
        superviseTap(settingsChanged: true)
    }

    @objc private func activeAppChanged() {
        updateActiveApp()
        superviseTap()      // coming back from System Settings is when the permission changes
    }

    /// The mouse may have come and gone while CalmMouse wasn't running, and used some battery.
    @objc private func macWokeUp() {
        tapToClick.listenAgain()
        battery.poll()
    }

    /// The icon shows whether a mouse is connected and how full its battery is.
    private func miceChanged() {
        battery.poll()
        refreshStatusIcon()
        guard !mice.connected.isEmpty, battery.latest == nil else { return }
        // One that just connected may not have reported its level yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.battery.poll() }
    }

    private func updateActiveApp() {
        let app = NSWorkspace.shared.frontmostApplication
        blocker.setActiveApp(bundleID: app?.bundleIdentifier)
        refreshStatusIcon()
    }

    @objc private func statusRequested() { writeStatusFile() }

    // MARK: Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.icon(named: "magicmouse.fill")

        let menu = NSMenu()
        menu.delegate = self

        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(permissionItem)
        menu.addItem(relaunchItem)
        updateItem.isHidden = true
        menu.addItem(updateItem)
        starInviteItem.isHidden = true
        menu.addItem(starInviteItem)

        // Only what gets switched often lives here: everything set once is in Settings.
        menu.addItem(enabledItem)
        menu.addItem(perAppItem)
        menu.addItem(controllerItem)
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: L("Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: L("Send Feedback…"), action: #selector(sendFeedback), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L("Quit CalmMouse"), action: #selector(quit), keyEquivalent: "q"))

        for item in menu.items where item.action != nil { item.target = self }
        statusItem.menu = menu
    }

    /// - Parameter warning: the color of a low battery. It is part of the image: macOS 26 draws a status item
    ///   with a `contentTintColor` in black.
    static func icon(named name: String, warning: NSColor? = nil) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "CalmMouse")
        if let warning { return image?.withSymbolConfiguration(.init(paletteColors: [warning])) }
        image?.isTemplate = true
        return image
    }

    /// The mouse filled from the bottom up to its battery level and hollow above it, or solid with no
    /// level to show. All of it takes the warning color: at 9% there is hardly any fill to see it in.
    static func icon(filledTo percent: Int?, warning: NSColor? = nil) -> NSImage? {
        guard let solid = icon(named: "magicmouse.fill", warning: warning),
              let hollow = icon(named: "magicmouse", warning: warning) else { return nil }
        guard let percent else { return solid }

        // The space inside the outline, as shares of the symbol's height.
        let floor = 2.0 / 17, ceiling = 14.5 / 17
        let level = floor + (ceiling - floor) * Double(min(max(percent, 0), 100)) / 100
        let size = solid.size
        // On a half point, so the edge is sharp on a Retina display.
        let filled = NSRect(x: 0, y: 0, width: size.width, height: (size.height * level * 2).rounded() / 2)

        let image = NSImage(size: size, flipped: false) { bounds in
            hollow.draw(in: bounds)
            // In place of the hollow mouse, not over it: the logo is cut out of one and drawn in the other.
            solid.draw(in: filled, from: filled, operation: .copy, fraction: 1)
            return true
        }
        image.isTemplate = warning == nil
        image.accessibilityDescription = solid.accessibilityDescription
        return image
    }

    /// What the menu-bar icon says: hollow with no mouse connected, else the mouse filled to its battery
    /// level, red while that is low. Whenever CalmMouse can't work it is the hollow one, which the menu bar dims.
    static func statusIcon(working: Bool, connected: Bool, percent: Int?, low: Bool) -> NSImage? {
        guard working, connected else { return icon(named: "magicmouse") }
        return icon(filledTo: percent, warning: low ? .systemRed : nil)
    }

    private func refreshStatusIcon() {
        guard let button = statusItem.button else { return }
        let need = MousePermission.need
        let working = need == nil && settings.enabled && tap.isRunning

        // Always a Magic Mouse silhouette, so that in a crowded menu bar you can tell which app it is.
        button.image = Self.statusIcon(working: working, connected: !mice.connected.isEmpty,
                                       percent: battery.latest?.percent, low: battery.isLow)
        button.appearsDisabled = !working

        if let need {
            switch need {
            case .turnOn, .add: button.toolTip = L("CalmMouse isn't allowed to see the mouse yet")
            case .widen: button.toolTip = L("CalmMouse is allowed in some apps only")
            case .relaunch: button.toolTip = L("Relaunch CalmMouse to finish turning it on")
            }
        } else if !settings.enabled {
            button.toolTip = L("CalmMouse is paused")
        } else if !tap.isRunning {
            button.toolTip = L("CalmMouse couldn't start its event tap")
        } else if battery.isLow {
            button.toolTip = L("CalmMouse — active · Mouse battery low")
        } else {
            button.toolTip = L("CalmMouse — active")
        }

        // The percentage stands where macOS puts its own battery's: before the icon.
        let percentage = BatteryMonitor.menuBarText(battery.readings, shown: settings.batteryPercentageInMenuBar)
        button.title = percentage ?? ""
        button.imagePosition = percentage == nil ? .imageOnly : .imageTrailing
        statusItem.length = percentage == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
    }

    private func refreshMenu() {
        superviseTap()
        let need = MousePermission.need
        // The quick switches are all Magic Mouse ones; with only a wheel mouse around they
        // would do nothing, so they step aside.
        let hasMagicMouse = mice.devices(for: settings).contains { $0.kind == .magicMouse }
        // Words only when something is wrong. The switches below already say the rest.
        let tapFailed = need == nil && settings.enabled && !tap.isRunning
        statusLine.title = need == .widen ? L("⚠︎ Allowed in some apps only") : L("⚠︎ Event tap failed to start")
        statusLine.isHidden = !(tapFailed || need == .widen)
        permissionItem.isHidden = need == nil || need == .relaunch
        relaunchItem.isHidden = need != .relaunch

        if let release = updater.availableRelease {
            updateItem.title = L("Update available — CalmMouse %@…", release.version)
            updateItem.isHidden = false
        } else {
            updateItem.isHidden = true
        }

        refreshBatteryLines()
        refreshStarInvite()

        enabledItem.state = settings.enabled ? .on : .off
        // Only with a controller connected: everyone else never needs it.
        controllerItem.isHidden = gamepad.controllers.isEmpty
        controllerItem.state = settings.controllerPointer ? .on : .off
        // App rules are about Magic Mouse scrolling.
        perAppItem.isHidden = !hasMagicMouse

        if let app = NSWorkspace.shared.frontmostApplication,
           let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier {
            let name = app.localizedName ?? bundleID
            perAppItem.title = L("Ignore scrolling in %@", name)
            perAppItem.isEnabled = true
            perAppItem.state = (settings.rule(for: bundleID)?.disableScrollEntirely == true) ? .on : .off
            perAppItem.representedObject = [bundleID, name]
        } else {
            perAppItem.title = L("Ignore scrolling in this app")
            perAppItem.isEnabled = false
            perAppItem.state = .off
            perAppItem.representedObject = nil
        }

        refreshStatusIcon()
    }

    /// Adds this launch's newly blocked scrolls to the running total.
    private func saveBlockedScrolls() {
        let session = tap.swallowedCount
        guard session > blockedScrollsSaved else { return }
        settings.blockedScrollsTotal += session - blockedScrollsSaved
        blockedScrollsSaved = session
    }

    /// The one-time "Star on GitHub?" line (see `SupportInvite`).
    private func refreshStarInvite() {
        saveBlockedScrolls()
        let now = Date()
        let total = settings.blockedScrollsTotal
        let visible = SupportInvite.isVisible(
            blockedTotal: total, firstLaunch: settings.firstLaunchDate,
            firstShown: settings.starInviteFirstShown, done: settings.starInviteDone, now: now)
        if visible, settings.starInviteFirstShown == nil { settings.starInviteFirstShown = now }
        let count = NumberFormatter.localizedString(from: NSNumber(value: total), number: .decimal)
        starInviteItem.title = L("⭐ %@ accidental scrolls stopped. Star on GitHub?", count)
        starInviteItem.isHidden = !visible
    }

    @objc private func acceptStarInvite() {
        settings.starInviteDone = true
        NSWorkspace.shared.open(Feedback.repository)
    }

    /// "Malik's Magic Mouse 96%" at the top of the menu, for each mouse that reports one.
    private func refreshBatteryLines() {
        guard let menu = statusItem.menu else { return }
        batteryLines.forEach(menu.removeItem)
        batteryLines = mice.connected.compactMap { mouse in
            let percent = mouse.kind == .magicMouse
                ? BatteryMonitor.percent(of: mouse.name, in: battery.readings)
                : MouseBattery.percent(named: mouse.name)
            guard let percent else { return nil }
            let line = NSMenuItem(title: "\(mouse.name) \(percent)%", action: nil, keyEquivalent: "")
            line.isEnabled = false
            return line
        }
        batteryLines += gamepad.controllers.compactMap { controller in
            guard let percent = controller.battery else { return nil }
            let line = NSMenuItem(title: "\(controller.name) \(percent)%", action: nil, keyEquivalent: "")
            line.isEnabled = false
            return line
        }
        for (index, line) in batteryLines.enumerated() { menu.insertItem(line, at: index) }
    }

    private func writeStatusFile() {
        mice.refresh()
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier
        StatusReporter.write(.init(
            updatedAt: Date(),
            version: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev",
            accessibilityTrusted: AXIsProcessTrusted(),
            mouseAccess: MousePermission.access.rawValue,
            needsRelaunch: MousePermission.needsRelaunch,
            enabled: settings.enabled,
            tapRunning: tap.isRunning,
            lastSeenDevice: tap.lastSeenDevice,
            lastSeenDeviceID: tap.lastSeenDeviceID,
            lastSeenDeviceKind: tap.lastSeenDeviceKind?.rawValue,
            mouseType: settings.mouseType.rawValue,
            connectedMice: mice.connected.map(\.summary),
            otherDevicesSeen: tap.otherDevicesSeen,
            unidentifiedScrolls: tap.unidentifiedScrolls,
            trackingSpeedWrites: pointerSpeed.lastWrites,
            eventsSwallowed: tap.swallowedCount,
            activeApp: bundleID,
            activeRule: bundleID.flatMap { settings.rule(for: $0) }?.name,
            batteryPercent: battery.latest?.percent,
            blockScrollWhileClicked: blocker.config.blockScrollWhileClicked,
            releaseGraceMs: Int(blocker.config.releaseGrace * 1000),
            deadZone: blocker.config.deadZone,
            momentumEnabled: blocker.config.momentumEnabled,
            reverseWheelScroll: blocker.config.reverseWheelScroll,
            blockScrollWhileWheelPressed: blocker.config.blockScrollWhileWheelPressed,
            smoothWheelScroll: blocker.config.smoothWheelScroll,
            wheelScrollSpeed: blocker.config.wheelScrollSpeed,
            wheelTicksSmoothed: tap.wheelTicksSmoothed,
            smoothEventsPosted: tap.smoothEventsPosted,
            tapToClick: settings.tapToClick,
            tapToClickListening: tapToClick.isListening,
            tapsPosted: tapToClick.tapsPosted,
            tapRightClick: settings.tapRightClick,
            rightTapsPosted: tapToClick.rightTapsPosted,
            tapAndDrag: settings.tapAndDrag,
            dragsPosted: tapToClick.dragsPosted,
            tapFramesReceived: tapToClick.framesReceived,
            tapTouchesSeen: tapToClick.touchesSeen,
            tapLastRejection: tapRecognizer.lastRejection?.rawValue,
            tapLastRejectionAt: tapRecognizer.lastRejection == nil ? nil :
                String(format: "x=%.2f y=%.2f", tapRecognizer.lastRejectionX, tapRecognizer.lastRejectionY),
            tapRejections: tapRecognizer.rejectionCounts,
            settingsWindowOpen: settingsWindow?.window?.isVisible ?? false,
            scrollBlocker: blocker.debugSnapshot(at: MachTime.now()),
            dragConversionActive: tap.syntheticDragClickState != nil,
            otherMouseApps: ConflictMonitor.shared.conflicts.map(\.name),
            controllers: gamepad.controllers.map(\.summary),
            unsupportedControllers: gamepad.unsupported.map { "\($0.name) transport=\($0.transport)" },
            controllerPointer: settings.controllerPointer,
            controllerPointerActive: gamepad.isActive,
            controllerEventsPosted: gamepad.eventsPosted,
            controllerInputsReceived: gamepad.inputsReceived
        ))
    }

    // MARK: Actions

    @objc private func toggleEnabled() { settings.enabled.toggle() }

    @objc private func toggleControllerPointer() { settings.controllerPointer.toggle() }

    @objc private func togglePerApp(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        let (bundleID, name) = (pair[0], pair[1])
        let currentlyDisabled = settings.rule(for: bundleID)?.disableScrollEntirely == true
        settings.setScrollDisabled(!currentlyDisabled, forBundleID: bundleID, name: name)
    }

    /// Menu-bar entry for a pending update: open Settings on General, where the Updates
    /// section shows the notes and the Update Now button.
    @objc private func openUpdate() {
        showSettings(on: .general)
    }

    @objc private func openSettings() {
        showSettings(on: nil)
    }

    private func showSettings(on pane: SettingsPane?) {
        // Before the window exists, so it opens with the right pages.
        mice.refresh()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, updater: updater)
        }
        if let pane { settingsWindow?.select(pane) }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openOnboarding() { showOnboarding(atPermission: false) }

    private func showOnboarding(atPermission: Bool) {
        // A fresh controller per showing, so a re-run starts at the first step
        // instead of wherever the last tour was closed.
        if onboardingWindow?.window?.isVisible != true {
            onboardingWindow = OnboardingWindowController(
                settings: settings, startsAtPermission: atPermission,
                blockedCount: { [weak self] in self?.tap.swallowedCount ?? 0 })
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.showWindow(nil)
        onboardingWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openPermission() { PermissionGuideWindow.shared.open() }

    @objc private func relaunch() { MousePermission.relaunch() }

    /// A new GitHub issue on the bug form, with this Mac's details filled in (see `Feedback`).
    @objc private func sendFeedback() {
        mice.refresh()
        let info = Bundle.main.infoDictionary
        let details = Feedback.Details(
            version: (info?["CFBundleShortVersionString"] as? String) ?? "dev",
            build: (info?["CFBundleVersion"] as? String) ?? "dev",
            macOS: Feedback.macOSVersion,
            model: Feedback.macModel,
            access: MousePermission.access,
            enabled: settings.enabled,
            tapRunning: tap.isRunning,
            mouseType: settings.mouseType,
            tapToClick: settings.tapToClick,
            mice: mice.connected)
        NSWorkspace.shared.open(Feedback.issueURL(details))
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        battery.poll()
        mice.refresh()
        gamepad.refreshList()
        refreshMenu()
    }
}
