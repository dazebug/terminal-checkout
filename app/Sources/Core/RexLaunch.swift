import Foundation

public func runInRex(_ command: String, activation: TabActivation) throws -> TerminalSessionHandle {
    guard let cliPath = findRexCLI() else { throw TerminalError.rexNotFound }
    return try runInRex(
        command, activation: activation, rpc: RexRPC(cliPath: cliPath),
        open: { path, arguments in
            let result = try runProcess(path, arguments, timeout: 5)
            guard result.status == 0 else {
                throw RexControlError.commandFailed(result.status, result.stderr)
            }
        },
        now: { ProcessInfo.processInfo.systemUptime }, sleep: Thread.sleep(forTimeInterval:)
    )
}

func runInRex(
    _ command: String, activation: TabActivation, rpc: RexRPC,
    open: (String, [String]) throws -> Void,
    now: () -> TimeInterval, sleep: (TimeInterval) -> Void
) throws -> TerminalSessionHandle {
    func openApp() throws {
        try open("/usr/bin/open", ["-b", rexBundleID])
    }

    let client = try rexLaunchClient(
        rpc: rpc, activation: activation, openApp: openApp, now: now, sleep: sleep
    )
    if activation == .foreground {
        // Asked before anything is created: a refusal found afterwards would leave a tab behind.
        do {
            _ = try rexClientPerformance(from: rpc.call(.clientPerform, parameters: [
                "client_id": client.id, "action": "client.update.status",
            ]))
        } catch RexControlError.remoteControlOff {
            throw TerminalError.rexRemoteControlOff
        } catch {
            throw TerminalError.rexRPCFailed("client.update.status: \(errorMessage(error))")
        }
    } else if client.selectedSessionID == nil {
        throw TerminalError.backgroundNeedsARunningTerminal("Rex")
    }

    let target = try createRexLaunchTarget(rpc: rpc, client: client, activation: activation)
    if activation == .foreground {
        do {
            _ = try rexClientPerformance(from: rpc.call(.clientPerform, parameters: [
                "client_id": client.id, "action": "session.select",
                "args": ["session_id": target.sessionID, "window_id": target.window.windowID],
            ]))
        } catch {
            checkoutLog("Rex created the tab, but session.select failed: \(errorMessage(error))")
        }
        do {
            try openApp()
        } catch {
            checkoutLog("Rex created the tab, but app activation failed: \(errorMessage(error))")
        }
    }

    let payload = command + claudeSubmitKey
    let gate = awaitShellReading(payloadByteCount: payload.utf8.count, now: now, sleep: sleep) {
        guard let response = try? rpc.call(
            .inputMode, sessionID: target.sessionID, blockID: target.window.blockID, timeout: 1
        ), let canonical = try? rexCanonicalMode(from: response) else { return nil }
        return !canonical
    }
    switch gate {
    case .send, .sendDespiteCanonical:
        break
    case .refuseTooLong:
        throw TerminalError.rexRPCFailed(
            "The Rex tab was left open. Its shell did not confirm raw mode within "
                + "\(Int(shellReadingWaitTimeout))s, so the \(payload.utf8.count)-byte command was not sent "
                + "(the canonical line limit is \(darwinCanonicalLineLimit) bytes)."
        )
    case .waitLonger:
        throw TerminalError.rexRPCFailed("The Rex tab was left open. The shell-reading wait did not finish.")
    }

    do {
        let response = try rpc.call(
            .write, sessionID: target.sessionID, blockID: target.window.blockID,
            parameters: ["data": payload]
        )
        try rexValidateWrite(from: response, text: payload)
    } catch {
        throw TerminalError.rexRPCFailed("The Rex tab was left open after a command write failure: \(errorMessage(error))")
    }
    return .rex(sessionID: target.sessionID, blockID: target.window.blockID, cliPath: rpc.cliPath)
}

private func rexLaunchClient(
    rpc: RexRPC, activation: TabActivation, openApp: () throws -> Void,
    now: () -> TimeInterval, sleep: (TimeInterval) -> Void
) throws -> RexLocalMacClient {
    func observe(timeout: TimeInterval = 5) throws -> RexLocalMacClient? {
        do {
            return try rexLocalMacClient(from: rpc.call(.clientList, timeout: timeout))
        } catch RexControlError.serverNotRunning {
            return nil
        } catch {
            throw TerminalError.rexNotReachable("client.list: \(errorMessage(error))")
        }
    }

    if let client = try observe() { return client }
    guard activation == .foreground else { throw TerminalError.backgroundNeedsARunningTerminal("Rex") }
    do {
        try openApp()
    } catch {
        throw TerminalError.rexNotReachable("Could not open Rex: \(errorMessage(error))")
    }

    // The bound is a guess: Rex's cold start has not been timed (docs/context/rex-integration.md).
    let deadline = now() + 20
    while true {
        let remaining = deadline - now()
        guard remaining > 0 else { break }
        if let client = try observe(timeout: min(5, remaining)) { return client }
        let delay = min(0.2, deadline - now())
        if delay > 0 { sleep(delay) }
    }
    throw TerminalError.rexNotReachable("No local Rex app client appeared within 20 seconds.")
}

private func createRexLaunchTarget(
    rpc: RexRPC, client: RexLocalMacClient, activation: TabActivation
) throws -> (sessionID: String, window: RexWindowTarget) {
    let layout = ["block": ["flavor": "com.superlogical.terminal.shell"]]
    let key = UUID().uuidString
    let method: RexAPIMethod
    let parameters: [String: Any]
    if let session = client.selectedSessionID {
        method = .newWindow
        parameters = [
            "session_id": session, "focus": activation == .foreground,
            "idempotency_key": key, "layout": layout,
        ]
    } else {
        method = .createSession
        parameters = ["idempotency_key": key, "initial_windows": [["layout": layout]]]
    }

    do {
        let response: String
        do {
            response = try rpc.call(method, parameters: parameters)
        } catch RexControlError.subprocessFailed, RexControlError.replyLost {
            // The request may already have created the tab. Retry immediately with the same key.
            response = try rpc.call(method, parameters: parameters)
        }
        if let session = client.selectedSessionID {
            return (session, try rexNewWindow(from: response))
        }
        let object = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
        guard let session = object?["session_id"] as? String,
              let first = (object?["initial_windows"] as? [Any])?.first as? [String: Any] else {
            throw RexControlError.invalidResponse(method.rawValue)
        }
        let data = try JSONSerialization.data(withJSONObject: first)
        let window = try rexNewWindow(from: String(decoding: data, as: UTF8.self))
        // Validate the new session ID against the same argument contract used by the write.
        _ = try rexBlockArguments(.write, sessionID: session, blockID: window.blockID)
        return (session, window)
    } catch {
        throw TerminalError.rexRPCFailed("\(method.rawValue): \(errorMessage(error))")
    }
}
