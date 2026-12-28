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

    /// Starts that fail in a row, with full access, before the running app is the likely problem.
    public static let failuresBeforeRelaunch = 4

    private var failedStarts = 0
    /// This copy has been running with less than full access.
    private var wasLimited = false
    /// Allowed while running, and macOS doesn't let events through to it.
    private var eventsWaitForRelaunch = false
    private var startPending = false
    /// The running tap was made, or kept, without access to every app: it gets no events, and
    /// widening the access doesn't wake it up.
    private var tapIsStale = false

    public init() {}

    public var needsRelaunch: Bool { eventsWaitForRelaunch || failedStarts >= Self.failuresBeforeRelaunch }

    /// - Parameter eventAccess: whether macOS lets this copy handle events. From macOS 27.3 a new
    ///   permission shows up in `access` at once, but events reach only a freshly opened app. The
    ///   tap can be made anyway, so a running tap doesn't tell.
    public mutating func next(access: MouseAccess, eventAccess: Bool = true, enabled: Bool, running: Bool) -> Action {
        if access != .everyApp { wasLimited = true }
        guard enabled else {
            let wasLimited = wasLimited
            self = TapSupervisor()
            self.wasLimited = wasLimited
            return running ? .stop : .settled
        }
        eventsWaitForRelaunch = access == .everyApp && wasLimited && !eventAccess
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
            if eventsWaitForRelaunch {
                tapIsStale = true
                return running ? .wait : .start
            }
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

    /// What to show next. Just allowed, it takes a moment to know whether this copy can use the
    /// permission; until then what was asked for stays, so nobody reads "You're all set" too early.
    public static func next(after shown: PermissionNeed?, pane: PermissionPane, access: MouseAccess,
                            needsRelaunch: Bool, tapIsStarting: Bool) -> PermissionNeed? {
        if access == .everyApp && tapIsStarting && !needsRelaunch { return shown }
        return PermissionNeed(pane: pane, access: access, needsRelaunch: needsRelaunch)
    }
}

/// Notices when something CalmMouse had goes missing while it runs, so that it can say so.
public struct PermissionWatch {
    private var wasMissing: Bool?

    public init() {}

    /// The first look is no news: opening CalmMouse shows what is missing anyway.
    public mutating func wentMissing(_ need: PermissionNeed?, enabled: Bool) -> Bool {
        let missing = enabled && need != nil
        defer { wasMissing = missing }
        return missing && wasMissing == false
    }
}
