/// How much of the Mac CalmMouse may see and control.
public enum MouseAccess: String, Equatable, Sendable {
    case none
    /// macOS 27.3 and later: only the apps the person picked. An event tap needs all of them.
    case chosenApps
    case everyApp

    /// - Parameters:
    ///   - trusted: `AXIsProcessTrusted()`. From macOS 27.3 it can be true with a single app allowed.
    ///   - trustedForEveryApp: the same question asked about all apps, or nil on a macOS that
    ///     can't limit access to some of them.
    public init(trusted: Bool, trustedForEveryApp: Bool?) {
        if trustedForEveryApp ?? trusted {
            self = .everyApp
        } else {
            self = trusted ? .chosenApps : .none
        }
    }
}

/// The System Settings list CalmMouse is allowed in.
public enum PermissionPane: Equatable, Sendable {
    /// Accessibility, which macOS 27.0 to 27.2 calls Device Control and Data Access. One switch per app.
    case accessibility
    /// System & App Protection Override, from macOS 27.3. Apps are added with +, and the person
    /// chooses between some apps and the whole Mac.
    case protectionOverride

    public init(macOSMajor major: Int, minor: Int) {
        self = (major, minor) >= (27, 3) ? .protectionOverride : .accessibility
    }
}

/// Decides when the event tap has to be started or rebuilt, one look at a time. The app asks
/// again every moment or so until the answer is `.settled`.
public struct TapSupervisor {
    public enum Action: Equatable {
        case start, restart, stop
        /// Nothing to do now, but something is still missing: look again soon.
        case wait
        /// Nothing to do, and nothing missing.
        case settled
    }

    /// Starts that fail in a row, with full access, before the running app is the likely
    /// problem: macOS 27.3 may give a new permission only to a freshly opened app.
    public static let failuresBeforeRelaunch = 4

    private var failedStarts = 0
    private var startPending = false
    /// The running tap was made, or kept, without access to every app: it gets no events, and
    /// widening the access doesn't wake it up.
    private var tapIsStale = false

    public init() {}

    public var needsRelaunch: Bool { failedStarts >= Self.failuresBeforeRelaunch }

    public mutating func next(access: MouseAccess, enabled: Bool, running: Bool) -> Action {
        guard enabled else {
            self = TapSupervisor()
            return running ? .stop : .settled
        }
        // Only a start made with full access says anything about the running app.
        if running || access != .everyApp {
            failedStarts = 0
        } else if startPending {
            failedStarts += 1
        }
        startPending = false

        switch access {
        case .none:
            tapIsStale = running
            return .wait
        case .chosenApps:
            // Tried anyway, so nothing that worked before macOS 27.3 stops working.
            tapIsStale = true
            return running ? .wait : .start
        case .everyApp:
            if running && !tapIsStale { return .settled }
            tapIsStale = false
            startPending = true
            return running ? .restart : .start
        }
    }
}

/// What the person still has to do before CalmMouse can work. Nil when nothing is missing.
public enum PermissionNeed: Equatable, Sendable {
    /// Turn CalmMouse on in the list (before macOS 27.3).
    case turnOn
    /// Add CalmMouse and let it control the whole Mac (from macOS 27.3).
    case add
    /// CalmMouse is allowed in some apps only: allow it for the whole Mac.
    case widen
    /// Allowed, but this running copy can't use it.
    case relaunch

    public init?(pane: PermissionPane, access: MouseAccess, needsRelaunch: Bool) {
        switch access {
        case .none: self = pane == .protectionOverride ? .add : .turnOn
        case .chosenApps: self = .widen
        case .everyApp:
            guard needsRelaunch else { return nil }
            self = .relaunch
        }
    }
}
