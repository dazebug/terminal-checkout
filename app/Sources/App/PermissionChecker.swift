import AppKit
import Core
import Foundation

enum AutomationStatus {
    case granted
    case denied
    case notDetermined
    case targetNotRunning
    case unknown(Int32)
}

enum PermissionChecker {
    /// The live TCC query is the default. Tests replace this function briefly to model the state
    /// transition that System Settings produces when the window becomes key again.
    static var accessibilityStatusProvider: () -> Bool = { accessibilityIsTrusted() }

    /// These providers keep setup-window state checks deterministic in tests; production defaults
    /// still read the installed applications, the selected terminal's live permission or socket,
    /// and the app's own socket.
    static var terminalInstallationStatusProvider: (Terminal) -> Bool = { terminal in
        switch terminal {
        case .iterm:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: iTermBundleID) != nil
        case .wezterm:
            return findWezTermCLI() != nil
        case .warp:
            return findWarpExecutable() != nil
        case .cmux:
            return findCmuxCLI(channel: .stable) != nil
        case .cmuxNightly:
            return findCmuxCLI(channel: .nightly) != nil
        case .rex:
            return findRexCLI() != nil
        }
    }
    static var iTermAutomationStatusProvider: () -> AutomationStatus = {
        Self.readITermAutomationStatus()
    }
    static var appSocketStatusProvider: () -> SetupWindowAppSocketStatus = {
        FileManager.default.fileExists(atPath: defaultSocketPath()) ? .listening : .unavailable
    }
    static var cmuxSocketStatusProvider: (CmuxChannel) -> CmuxSocketStatus = { channel in
        Self.readCmuxSocketStatus(channel: channel)
    }

    static var rexConnectionStatusProvider: () -> RexConnectionStatus = {
        Self.readRexConnectionStatus()
    }

    static var isITermInstalled: Bool {
        terminalInstallationStatusProvider(.iterm)
    }

    static var isWezTermInstalled: Bool {
        terminalInstallationStatusProvider(.wezterm)
    }

    /// Uses the same executable lookup Core uses — if detection and execution disagree, the result
    /// is "installed according to the settings, not found when run".
    static var isWarpInstalled: Bool {
        terminalInstallationStatusProvider(.warp)
    }

    /// Uses the same executable lookup Core uses for cmux execution — detection and execution must
    /// not disagree about whether the CLI is installed.
    static func isCmuxInstalled(channel: CmuxChannel = .stable) -> Bool {
        terminalInstallationStatusProvider(channel == .stable ? .cmux : .cmuxNightly)
    }

    /// Reads the channel's live socket state on every call. The result is intentionally not
    /// stored: cmux may reload its control mode while this window remains open, and the ping
    /// itself has no lockout. The ping is pinned to the channel's own socket when one exists —
    /// with two channels installed, an unpinned ping can answer PONG from the *other* channel's
    /// server (measured), which would paint a stopped channel as reachable.
    static func cmuxSocketStatus(channel: CmuxChannel) -> CmuxSocketStatus {
        cmuxSocketStatusProvider(channel)
    }

    static func rexConnectionStatus() -> RexConnectionStatus {
        rexConnectionStatusProvider()
    }

    private static func readRexConnectionStatus() -> RexConnectionStatus {
        guard let cliPath = findRexCLI() else { return classifyRexConnectionStatus(installed: false) }
        let rpc = RexRPC(cliPath: cliPath)
        let client = Result { try rexLocalMacClient(from: rpc.call(.clientList, timeout: 1)) }
        let control = (try? client.get()).map { client in
            Result<Void, Error> {
                _ = try rexClientPerformance(from: rpc.call(.clientPerform, parameters: [
                    "client_id": client.id, "action": "client.update.status",
                ], timeout: 1))
            }
        }
        return classifyRexConnectionStatus(installed: true, client: client, control: control)
    }

    private static func readCmuxSocketStatus(channel: CmuxChannel) -> CmuxSocketStatus {
        guard let cli = findCmuxCLI(channel: channel) else { return .notInstalled }
        let socketPin = cmuxSocketPin(channel: channel) {
            cmuxChannelSocketPath(channel: $0)
        }
        let socketPath: String?
        switch socketPin {
        case .pinned(let path):
            socketPath = path
        case .discover:
            socketPath = nil
        case .noLiveSocket:
            // Measured: the channel pointers exist while automation is on. We infer that a server
            // writes its pointer when it starts and that socket-control denial is determined when
            // we connect. If that inference is wrong, this misreports a denied live channel as
            // not running.
            return .notRunning
        }
        do {
            let result = try runProcess(
                cli, ["ping"], env: cmuxRPCEnvironment(socketPath: socketPath), timeout: 5
            )
            return classifyCmuxSocketStatus(
                socketExists: socketPath != nil,
                pingStatus: result.status,
                stdout: result.stdout,
                stderr: result.stderr
            )
        } catch {
            return classifyCmuxSocketStatus(
                socketExists: socketPath != nil,
                pingStatus: -1,
                stdout: "",
                stderr: errorMessage(error)
            )
        }
    }

    /// The Accessibility permission. It is a hard requirement for buttons that schedule claude input
    /// on Warp: without reading the screen there is no way to tell whether claude received the
    /// input, and a CR sent without that check submits an empty line while the input claude
    /// discarded is recorded as "delivered" (measured). Running a command needs none of this.
    static var isAccessibilityGranted: Bool {
        accessibilityStatusProvider()
    }

    /// Raises the prompt. Unlike the automation permission this one is not granted here — it only
    /// points at System Settings — so there is no success/failure callback and the result is read
    /// back by asking for the status again.
    static func requestAccessibility() {
        requestAccessibilityPrompt()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The state of the iTerm2 automation (Apple Events) permission — a query only, raising no prompt.
    static func iTermAutomationStatus() -> AutomationStatus {
        iTermAutomationStatusProvider()
    }

    private static func readITermAutomationStatus() -> AutomationStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: iTermBundleID)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notDetermined
        case OSStatus(procNotFound): return .targetNotRunning
        default: return .unknown(status)
        }
    }

    /// Launches iTerm2 first, then sends a harmless Apple Event to draw the permission prompt.
    /// The target is addressed by bundle id — it avoids the name-resolution failure (-1728) and
    /// leaves no doubt about which app is being asked for.
    static func requestITermAutomation(completion: @escaping (Result<Void, Error>) -> Void) {
        launchITerm { _ in
            DispatchQueue.global().async {
                // Wait for it to come up (10s at most; osascript launching it itself is the backstop)
                for _ in 0..<50 {
                    if !NSRunningApplication.runningApplications(withBundleIdentifier: iTermBundleID).isEmpty {
                        break
                    }
                    usleep(200_000)
                }
                do {
                    // `count windows`: a harmless query that is guaranteed to send an Apple Event —
                    // `version` and `name` can be answered locally and so raise no consent prompt
                    let result = try runAppleScript(
                        "tell application id \"\(iTermBundleID)\" to count windows",
                        timeout: 300 // waits for the user to answer the prompt
                    )
                    DispatchQueue.main.async {
                        if result.status == 0 {
                            completion(.success(()))
                        } else {
                            completion(.failure(TerminalError.appleScriptFailed(
                                result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                            )))
                        }
                    }
                } catch {
                    DispatchQueue.main.async { completion(.failure(error)) }
                }
            }
        }
    }

    private static func launchITerm(completion: @escaping (Bool) -> Void) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: iTermBundleID) else {
            completion(false)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async { completion(error == nil) }
        }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
