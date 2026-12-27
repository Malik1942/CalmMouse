import AppKit
import SwiftUI
import CalmMouseCore

/// Opens the right page of System Settings and keeps a small window beside it that shows, with
/// pictures of the controls to click, what to do there. System Settings opens on top of the
/// welcome tour, and a menu-bar app has no Dock icon to bring the tour back with, so steps
/// written in the tour would be gone the moment they're needed.
final class PermissionGuideWindow: NSObject {
    static let shared = PermissionGuideWindow()

    private var panel: NSPanel?
    private var timer: Timer?
    private var need: PermissionNeed?
    /// The window the person came from, brought back once CalmMouse is allowed.
    private weak var cameFrom: NSWindow?
    private var looksForSystemSettings = 0
    /// macOS's dialog is up: System Settings opens when the person answers it, or never.
    private var waitsForDialog = false

    func open() {
        let front = NSApp.keyWindow
        close()
        waitsForDialog = MousePermission.openSettings()
        guard let need = MousePermission.need, !GuideStep.steps(for: need).isEmpty else { return }
        self.need = need
        cameFrom = front
        looksForSystemSettings = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = MousePermission.need(after: need)
        // Only while the guide is open, so right after the person allowed it, and never in a loop.
        if now == .relaunch {
            close()
            MousePermission.relaunch()
            return
        }
        guard let now else {
            let back = cameFrom
            close()
            if let back, back.isVisible {
                NSApp.activate(ignoringOtherApps: true)
                back.makeKeyAndOrderFront(nil)
            }
            return
        }
        if panel == nil {
            looksForSystemSettings += 1
            if let settings = Self.systemSettingsFrame() {
                show(now, beside: settings)
            } else if waitsForDialog {
                if looksForSystemSettings > 240 { close() }     // two minutes: they said no, or left
            } else if looksForSystemSettings > 6 {
                show(now, beside: nil)      // three seconds is long enough for it to open
            }
        } else if !Self.systemSettingsIsOpen {
            close()
        } else if now != need {
            show(now, beside: Self.systemSettingsFrame())
        }
        need = now
    }

    private func show(_ need: PermissionNeed, beside settings: CGRect?) {
        let hosting = NSHostingController(rootView: PermissionGuideView(steps: GuideStep.steps(for: need)))
        let panel = self.panel ?? NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
        panel.title = L("Allow CalmMouse")
        panel.contentViewController = hosting
        panel.setContentSize(hosting.view.fittingSize)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let screen = NSScreen.screens.first { settings.map($0.frame.intersects) ?? false } ?? NSScreen.main
        if let screen {
            panel.setFrameOrigin(GuidePlacement.origin(for: panel.frame.size, beside: settings, in: screen.visibleFrame))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        panel?.delegate = nil
        panel?.close()
        panel = nil
        cameFrom = nil
    }

    // MARK: System Settings

    private static let systemSettings = "com.apple.systempreferences"

    private static var systemSettingsIsOpen: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: systemSettings).isEmpty
    }

    /// Where its window is. The window list gives frames without any permission.
    private static func systemSettingsFrame() -> CGRect? {
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: systemSettings).map(\.processIdentifier)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let frames = windows.compactMap { window -> CGRect? in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        // Its largest window: sheets and menus are windows of their own.
        guard let frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }),
              let primary = NSScreen.screens.first else { return nil }
        return GuidePlacement.appKitFrame(frame, primaryScreenHeight: primary.frame.height)
    }
}

extension PermissionGuideWindow: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { close() }
}

/// Where the guide goes: beside System Settings, never on top of what has to be clicked.
enum GuidePlacement {
    static let gap: CGFloat = 12

    static func origin(for size: CGSize, beside settings: CGRect?, in screen: CGRect) -> CGPoint {
        var x = screen.maxX - gap - size.width
        if let settings {
            if settings.maxX + gap + size.width <= screen.maxX {
                x = settings.maxX + gap
            } else if settings.minX - gap - size.width >= screen.minX {
                x = settings.minX - gap - size.width
            } else {
                x = screen.minX + gap       // over the sidebar: what to click is on the right
            }
        }
        let top = min(settings?.maxY ?? screen.maxY - gap, screen.maxY)
        return CGPoint(x: x, y: max(top - size.height, screen.minY))
    }

    /// The window list measures from the top of the primary screen, AppKit from its bottom.
    static func appKitFrame(_ frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

// MARK: - Steps

/// One thing to do in System Settings: a short sentence, and a picture of what to click.
struct GuideStep {
    enum Picture {
        case listSwitch, listInfo, addButton, overrideButton, warnings, allowButton, wholeMacSwitch
    }

    let picture: Picture
    /// The words between ** are what is written on the control.
    let text: String
    var detail: String?

    static func steps(for need: PermissionNeed) -> [GuideStep] {
        switch need {
        case .turnOn:
            return [GuideStep(picture: .listSwitch, text: L("Turn on the switch next to **CalmMouse**."),
                              detail: L("Not in the list? Click + to add it."))]
        case .add:
            return [
                GuideStep(picture: .addButton, text: L("Click **+**, then **CalmMouse**."),
                          detail: L("Not in the list? Find it in Applications.")),
                GuideStep(picture: .overrideButton, text: L("Click **Override System Protections**."),
                          detail: L("The blue button allows some apps only.")),
                GuideStep(picture: .warnings, text: L("Click **OK** on every line."),
                          detail: L("CalmMouse uses this for the mouse only.")),
                GuideStep(picture: .allowButton, text: L("Click **Allow**, then confirm it's you.")),
            ]
        case .widen:
            return [
                GuideStep(picture: .listInfo, text: L("Click **ⓘ** next to **CalmMouse**.")),
                GuideStep(picture: .wholeMacSwitch, text: L("Turn on **Control Your Entire Mac**.")),
            ]
        case .relaunch:
            return []
        }
    }
}

struct PermissionGuideView: View {
    static let width: CGFloat = 320
    static let padding: CGFloat = 20
    /// What is left beside the step numbers.
    static let textWidth = width - 2 * padding - StepNumber.size - Theme.Space.large

    let steps: [GuideStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: Theme.Space.large) {
                    if steps.count > 1 { StepNumber(number: i + 1) }
                    VStack(alignment: .leading, spacing: Theme.Space.medium) {
                        // LocalizedStringKey so the ** markdown still renders after translation.
                        Text(LocalizedStringKey(step.text))
                        GuidePicture(picture: step.picture)
                        if let detail = step.detail { Text(detail).detailText() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Self.padding)
        .frame(width: Self.width, alignment: .leading)
    }
}

/// A sketch of the control in System Settings, with a ring round the part to click.
private struct GuidePicture: View {
    let picture: GuideStep.Picture

    var body: some View {
        content
            .font(.callout)
            .padding(Theme.Space.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .accessibilityHidden(true)      // the sentence above says the same
    }

    @ViewBuilder private var content: some View {
        switch picture {
        case .listSwitch:
            HStack { app; Spacer(); switchOn.clickHere(Capsule()) }
        case .listInfo:
            HStack { app; Spacer(); Image(systemName: "info.circle").foregroundStyle(.secondary).clickHere(Circle()) }
        case .addButton:
            HStack(spacing: Theme.Space.large) {
                Image(systemName: "plus").frame(width: 22, height: 22).clickHere(RoundedRectangle(cornerRadius: 5))
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                app.padding(Theme.Space.small).clickHere(RoundedRectangle(cornerRadius: 5))
            }
        case .overrideButton:
            HStack(spacing: Theme.Space.large) {
                button(L("Override System Protections")).clickHere(Capsule())
                // Known by its color. Its words aren't needed to avoid it.
                Capsule().fill(Color.blue.opacity(0.45)).frame(height: 24)
            }
        case .warnings:
            VStack(spacing: Theme.Space.large) {
                ForEach([120.0, 88], id: \.self) { width in
                    HStack(spacing: Theme.Space.medium) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Capsule().fill(Color.primary.opacity(0.15)).frame(width: width, height: 6)
                        Spacer()
                        button(L("OK")).clickHere(Capsule())
                    }
                }
            }
        case .allowButton:
            HStack(spacing: Theme.Space.large) {
                button(L("Allow…")).clickHere(Capsule())
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Image(systemName: "touchid").font(.title2).foregroundStyle(.red)
            }
        case .wholeMacSwitch:
            HStack {
                Text(L("Control Your Entire Mac and All Apps")).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                switchOn.clickHere(Capsule())
            }
        }
    }

    private var app: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: Theme.Size.rowIcon, height: Theme.Size.rowIcon)
            Text(verbatim: "CalmMouse")
        }
    }

    private var switchOn: some View {
        Capsule().fill(Color.accentColor).frame(width: 30, height: 18)
            .overlay(alignment: .trailing) { Circle().fill(.white).padding(2) }
    }

    private func button(_ title: String) -> some View {
        Text(title).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(Color.primary.opacity(0.1)))
    }
}

private extension View {
    func clickHere(_ shape: some InsettableShape) -> some View {
        overlay(shape.strokeBorder(Color.accentColor, lineWidth: 2).padding(-3))
    }
}
