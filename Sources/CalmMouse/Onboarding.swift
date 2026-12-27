import AppKit
import SwiftUI
import CalmMouseCore

extension Notification.Name {
    /// Posted by the settings window's "welcome tour" button; AppDelegate listens.
    static let calmMouseShowOnboarding = Notification.Name("CalmMouseShowOnboarding")
}

// MARK: - Window

final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    /// Live count of scrolls CalmMouse has swallowed — the "try it" step shows it ticking.
    /// - Parameter startsAtPermission: CalmMouse relaunched itself on that page, so it goes on there.
    init(settings: Settings, startsAtPermission: Bool, blockedCount: @escaping () -> Int) {
        let root = OnboardingView(settings: settings, startsAtPermission: startsAtPermission, blockedCount: blockedCount)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = L("Welcome to CalmMouse")
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 680, height: 520))
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        hosting.rootView = OnboardingView(settings: settings, startsAtPermission: startsAtPermission, blockedCount: blockedCount,
                                          finish: { [weak self] in self?.close() })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Closing the window — by the Finish button or the red dot — counts as done.
    /// The tour must never nag someone who already dismissed it.
    func windowWillClose(_ notification: Notification) {
        // Quitting to relaunch for the permission closes it too, and then the tour goes on.
        guard !Settings.shared.relaunchedForPermission else { return }
        Settings.shared.onboardingCompleted = true
    }
}

// MARK: - Steps

private struct OnboardingView: View {
    @ObservedObject var settings: Settings
    let startsAtPermission: Bool
    let blockedCount: () -> Int
    var finish: () -> Void = {}

    @StateObject private var detector = DeviceDetector()
    @ObservedObject private var gamepad = GamepadController.shared
    /// The steps for what is connected, fixed when the person leaves the detection page.
    @State private var route = OnboardingRoute.steps(for: [])
    @State private var index = 0
    @State private var introPlayed = false
    @State private var permissionNeed = MousePermission.need

    private var step: OnboardingStep { route[index] }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .devices:    SupportedDevicesStep()
                case .detect:     DetectStep(detector: detector, introPlayed: $introPlayed)
                case .permission: PermissionStep(need: $permissionNeed, device: .main(in: detector.kinds))
                case .preset:     PresetStep(settings: settings)
                case .tryIt:      TryItStep(settings: settings, blockedCount: blockedCount)
                case .wheel:      WheelStep(settings: settings)
                case .controller: ControllerStep(settings: settings,
                                                 hasTouchpad: gamepad.controllers.contains(where: \.hasTouchpad))
                case .done:       DoneStep(hasMagicMouse: route.contains(.preset))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 36)
            .padding(.top, 28)

            footer
        }
        .frame(width: 680, height: 520)
        .onAppear {
            guard startsAtPermission else { return }
            detector.start()        // the detection page, which does this, was skipped
            index = route.firstIndex(of: .permission) ?? 0
        }
    }

    private var footer: some View {
        HStack {
            Button("Back") { move(-1) }
                .opacity(index == 0 ? 0 : 1)
                .disabled(index == 0)

            Spacer()
            HStack(spacing: 7) {
                ForEach(route.indices, id: \.self) { i in
                    Circle()
                        .fill(i == index ? Color.accentColor : Color.primary.opacity(0.18))
                        .frame(width: 7, height: 7)
                }
            }
            Spacer()

            if step == .done {
                Button("Start Using CalmMouse") { finish() }
                    .keyboardShortcut(.defaultAction)
            } else if step == .permission && permissionNeed != nil {
                // The page's own button is the one to press.
                Button("Later") { move(1) }
            } else {
                Button("Continue") { move(1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(.bar)
    }

    private func move(_ delta: Int) {
        // Leaving the detection page forwards fixes the route for what was found.
        if delta > 0 && (step == .detect || startsAtPermission && step == .permission) {
            route = OnboardingRoute.steps(for: detector.kinds)
            detector.stop()
        }
        let next = index + delta
        if route.indices.contains(next) { index = next }
    }
}

// MARK: Shared bits

private struct StepTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.title).fontWeight(.semibold)
            Text(subtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

struct StepNumber: View {
    static let size: CGFloat = 18
    let number: Int

    var body: some View {
        Text(verbatim: "\(number)")
            .font(.caption).bold().monospacedDigit()
            .frame(width: Self.size, height: Self.size)
            .background(Circle().fill(Color.accentColor.opacity(0.18)))
    }
}

// MARK: Permission

private struct PermissionStep: View {
    @Binding var need: PermissionNeed?
    let device: DeviceKind
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        PermissionPage(need: need, device: device)
            .onReceive(timer) { _ in need = MousePermission.need(after: need) }
    }
}

/// Why CalmMouse needs this, and one button. What to click after that is shown beside System
/// Settings (`PermissionGuideWindow`), where it is needed.
struct PermissionPage: View {
    let need: PermissionNeed?
    /// The reason is told for the device the person has.
    let device: DeviceKind

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: need == nil ? "checkmark.circle.fill" : "hand.raised.circle")
                .font(.system(size: 56)).foregroundStyle(need == nil ? Color.green : Color.accentColor)
            StepTitle(title: title, subtitle: subtitle)

            switch need {
            case .turnOn, .add, .widen:
                Button("Open System Settings") { PermissionGuideWindow.shared.open() }
                    .modifier(MainButton())
                Text("CalmMouse never sees what you type, and nothing leaves your Mac.").detailText()
            case .relaunch:
                Button("Relaunch CalmMouse") { MousePermission.relaunch() }
                    .modifier(MainButton())
            case nil:
                EmptyView()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var title: String {
        switch need {
        case .turnOn, .add:
            return device == .controller ? L("Allow CalmMouse to move the pointer") : L("Allow CalmMouse to see your mouse")
        case .widen: return L("Almost there")
        case .relaunch: return L("One last step")
        case nil: return L("You're all set")
        }
    }

    private var subtitle: String {
        switch need {
        case .turnOn, .add: return device.permissionReason
        case .widen: return L("CalmMouse is allowed in some apps only. It needs to work in all of them.")
        case .relaunch: return L("CalmMouse is allowed. Relaunch it to start.")
        case nil: return L("CalmMouse can start working now.")
        }
    }

    private struct MainButton: ViewModifier {
        func body(content: Content) -> some View {
            content.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }
}

extension DeviceKind {
    /// What CalmMouse does with the permission, in terms of what the person will notice.
    var permissionReason: String {
        switch self {
        case .magicMouse: return L("It has to notice your clicks to keep the page still while you click.")
        case .wheelMouse: return L("It has to notice your scrolling to change how it feels.")
        case .controller: return L("That's how your controller can work as a mouse.")
        }
    }
}

// MARK: Pick a preset

private struct PresetStep: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 14) {
            StepTitle(title: L("Pick a starting point"),
                      subtitle: L("One click sets everything up. You can tweak any single setting afterwards — and save your own presets in Settings → Devices."))

            VStack(spacing: 8) {
                ForEach(Preset.builtIn) { preset in
                    ChoiceCard(preset: preset,
                               selected: settings.currentPresetValues == preset.values,
                               choose: { settings.apply(preset) })
                }
            }
        }
    }
}

private struct ChoiceCard: View {
    let preset: Preset
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Image(systemName: preset.symbolName)
                    .font(.title2)
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(preset.name)).fontWeight(.semibold)
                    Text(LocalizedStringKey(preset.summary))
                        .font(.caption)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.white : Color.secondary.opacity(0.5))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? Color.accentColor : Color.primary.opacity(0.04)))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? Color.clear : Color.primary.opacity(0.12)))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Color.white : Color.primary)
    }
}

// MARK: Try it

private struct TryItStep: View {
    @ObservedObject var settings: Settings
    let blockedCount: () -> Int

    @State private var allowed = MousePermission.need == nil
    @State private var count = 0
    @State private var startCount: Int?
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var blockedHere: Int { max(0, count - (startCount ?? count)) }

    var body: some View {
        VStack(spacing: 18) {
            StepTitle(title: L("Try it"),
                      subtitle: L("Grab your Magic Mouse and put the cursor over any page you can scroll — this window's background works too."))

            VStack(alignment: .leading, spacing: 10) {
                tryRow(number: 1, text: L("Click and hold the mouse button."))
                tryRow(number: 2, text: L("Slide your finger along the surface, like a scroll."))
                tryRow(number: 3, text: L("The page stays put — that scroll was swallowed."))
                if settings.tapToClick {
                    tryRow(number: 4, text: L("Also try a light tap — no press needed. That's tap to click."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GroupBox {
                HStack(spacing: 10) {
                    if !allowed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("CalmMouse isn't allowed yet, so nothing is blocked. Go back to the permission step to finish.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if blockedHere > 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2).foregroundStyle(.green)
                        // LocalizedStringKey so the ** markdown still renders after translation.
                        Text(LocalizedStringKey(blockedHere == 1
                            ? L("It works! **1** accidental scroll calmed just now.")
                            : L("It works! **%ld** accidental scrolls calmed just now.", blockedHere)))
                            .font(.callout)
                    } else {
                        Image(systemName: "ellipsis.circle")
                            .font(.title2).foregroundStyle(.secondary)
                        Text("Waiting for a click-and-slide on the Magic Mouse…")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(6)
            }
        }
        .onReceive(timer) { _ in
            allowed = MousePermission.need == nil
            count = blockedCount()
            if startCount == nil { startCount = count }
        }
    }

    private func tryRow(number: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StepNumber(number: number)
            Text(text)
        }
    }
}

// MARK: Done

private struct DoneStep: View {
    let hasMagicMouse: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56)).foregroundStyle(.green)
            // Malik (2026-11-18): the old page, a long subtitle and three two-line tips, read as a wall
            // of text. One short line each, two tips.
            StepTitle(title: L("That's it"),
                      subtitle: L("CalmMouse keeps working from the menu bar."))

            VStack(alignment: .leading, spacing: 12) {
                tip(symbol: "magicmouse.fill", text: L("Quick switches are in the menu bar."))
                tip(symbol: "slider.horizontal.3",
                    text: hasMagicMouse ? L("Presets and each device's settings are in Settings → Devices.")
                                        : L("Every device has its own settings in Settings → Devices."))
            }
            .padding(.top, 6)
        }
        .frame(maxHeight: .infinity)    // centred: with this little text, top-aligned left half the page empty
    }

    private func tip(symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
