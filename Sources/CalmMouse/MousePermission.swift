import AppKit
import CalmMouseCore

/// The macOS permission CalmMouse needs to see and hold back mouse events: where it is set on
/// this Mac, how far it reaches right now, and how to ask for it.
enum MousePermission {
    static let pane: PermissionPane = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return PermissionPane(macOSMajor: v.majorVersion, minor: v.minorVersion)
    }()

    /// Asked every time, never kept: macOS can change it at any moment.
    static var access: MouseAccess {
        MouseAccess(trusted: AXIsProcessTrusted(), trustedForEveryApp: trustedForEveryApp())
    }

    /// Set by the app delegate, which watches the event tap.
    static var needsRelaunch = false

    static var need: PermissionNeed? {
        PermissionNeed(pane: pane, access: access, needsRelaunch: needsRelaunch)
    }

    /// Nil before macOS 27.3, which is the first that can allow some apps and not others.
    static func trustedForEveryApp() -> Bool? {
        guard let everyApp else { return nil }
        return AXIsProcessTrustedWithOptions(everyApp as CFDictionary)
    }

    /// Shows the system's own request. Each call can queue another dialog, so callers ask once.
    static func request() {
        var options: [String: Any] = everyApp ?? [:]
        options[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] = true
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func openSettings() {
        // Still opens the right list on macOS 27, whatever that list is called.
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// Removes CalmMouse's own permission records (allowed for one's own bundle without admin
    /// rights), then asks again so the fresh grant matches the current signature.
    static func reset() {
        for arguments in resetArguments(bundleID: Bundle.main.bundleIdentifier ?? "com.calmmouse.app") {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            proc.arguments = arguments
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch { continue }
        }
        // This deliberate click is the one system dialog for the freshly reset grant. Mark it
        // shown so the next launch doesn't queue a second dialog on top.
        Settings.shared.accessibilityPromptShown = true
        request()
        PermissionGuideWindow.shared.open()
    }

    /// Accessibility alone isn't enough: a stale event record keeps the tap denied after a new grant.
    static func resetArguments(bundleID: String) -> [[String]] {
        ["Accessibility", "PostEvent", "ListenEvent"].map { ["reset", $0, bundleID] }
    }

    /// The options that ask about all apps. Their constants are new in the macOS 27.3 SDK and are
    /// looked up at run time, so CalmMouse still builds with an older Xcode.
    private static let everyApp: [String: Any]? = {
        func constant(_ name: String) -> CFString? {
            let everyLoadedImage = UnsafeMutableRawPointer(bitPattern: -2)      // RTLD_DEFAULT
            guard let symbol = dlsym(everyLoadedImage, name) else { return nil }
            return symbol.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue()
        }
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let allApplications = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [target as String: allApplications]
    }()
}
