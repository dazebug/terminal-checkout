import Foundation
import XCTest
@testable import Core

final class RexLaunchTests: XCTestCase {
    private let session = "session:123"
    private let block = "block:456"
    private let window = "window:abc"
    private let client = "client:123"
    private let command = "printf '한글'"

    private final class Calls {
        struct Entry {
            let method: String
            let params: [String: Any]
        }

        var entries: [Entry] = []
        var time: TimeInterval = 0
        var methods: [String] { entries.map(\.method) }
        var overrides: ((String) throws -> (Int32, String, String)?)?

        func run(_ path: String, _ args: [String], _ input: String, _ timeout: TimeInterval) throws -> (Int32, String, String) {
            XCTAssertEqual(path, "/test/rex")
            XCTAssertGreaterThan(timeout, 0)
            let method = args[1] == "api" ? args[3] : args[7]
            let params = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
            if args[1] == "block" {
                XCTAssertEqual(Array(args[3...6]), ["-s", "session:123", "-b", "block:456"])
            }
            entries.append(Entry(method: method, params: params))
            if let response = try overrides?(method) { return response }
            switch method {
            case "client.list":
                return (0, #"{"clients":[{"client_id":"client:123","info":{"kind":"app","platform":"macos"},"principal":{"kind":"peer"},"connection_state":"connected","session_ids":["session:111","session:123"]}]}"#, "")
            case "client.perform":
                return (0, #"{"performed_by":"client:123"}"#, "")
            case "session.new_window":
                return (0, #"{"window_id":"window:abc","block_ids":["block:456"],"revision":2}"#, "")
            case "session.create":
                return (0, #"{"session_id":"session:123","initial_windows":[{"window_id":"window:abc","block_ids":["block:456"]}]}"#, "")
            case "input_mode":
                return (0, #"{"echo":false,"canonical":false,"signals":false}"#, "")
            case "write":
                let data = try XCTUnwrap(params["data"] as? String)
                return (0, #"{"bytes_written":\#(data.utf8.count)}"#, "")
            default:
                XCTFail("Unexpected method \(method)")
                return (1, "", "unexpected method")
            }
        }

        func open(_ path: String, _ args: [String]) throws {
            XCTAssertEqual(path, "/usr/bin/open")
            XCTAssertEqual(args, ["-b", "com.superlogical.rex"])
            entries.append(Entry(method: "open", params: [:]))
        }
    }

    private func launch(
        _ calls: Calls, activation: TabActivation, command: String? = nil
    ) throws -> TerminalSessionHandle {
        try runInRex(
            command ?? self.command, activation: activation,
            rpc: RexRPC(cliPath: "/test/rex", run: calls.run),
            open: calls.open, now: { calls.time }, sleep: { calls.time += $0 }
        )
    }

    func testForegroundRefusalCreatesNothing() {
        let calls = Calls()
        calls.overrides = { method in
            guard method == "client.perform" else { return nil }
            return (1, "", #"Error: stream response "control-1" failed: Rex.app is not accepting actions. Turn on Remote Control in its Settings under General. (status=403 code=refused)"#)
        }
        XCTAssertThrowsError(try launch(calls, activation: .foreground)) {
            guard case TerminalError.rexRemoteControlOff = $0 else { return XCTFail("Wrong error: \($0)") }
        }
        XCTAssertEqual(calls.methods, ["client.list", "client.perform"])
        XCTAssertEqual(calls.entries.last?.params["action"] as? String, "client.update.status")
    }

    func testBackgroundNeverUsesClientActionsOrAppActivation() throws {
        let calls = Calls()
        let handle = try launch(calls, activation: .background)
        guard case .rex(let actualSession, let actualBlock, let cli) = handle else {
            return XCTFail("Expected a Rex session handle")
        }
        XCTAssertEqual(actualSession, session)
        XCTAssertEqual(actualBlock, block)
        XCTAssertEqual(cli, "/test/rex")
        XCTAssertEqual(calls.methods, ["client.list", "session.new_window", RexBlockMethod.inputMode.rawValue, RexBlockMethod.write.rawValue])
        let create = try XCTUnwrap(calls.entries.first { $0.method == "session.new_window" })
        XCTAssertEqual(create.params["focus"] as? Bool, false)
        XCTAssertEqual(create.params["session_id"] as? String, session)
    }

    func testForegroundChecksCreatesSelectsActivatesAndWritesInOrder() throws {
        let calls = Calls()
        _ = try launch(calls, activation: .foreground)
        XCTAssertEqual(calls.methods, [
            "client.list", "client.perform", "session.new_window", "client.perform", "open",
            RexBlockMethod.inputMode.rawValue, RexBlockMethod.write.rawValue,
        ])
        XCTAssertEqual(calls.entries.first { $0.method == "client.perform" }?.params["action"] as? String, "client.update.status")
        let create = try XCTUnwrap(calls.entries.first { $0.method == "session.new_window" }?.params)
        XCTAssertEqual(create["focus"] as? Bool, true)
        XCTAssertEqual(create["session_id"] as? String, session)
        XCTAssertNotNil(UUID(uuidString: create["idempotency_key"] as? String ?? ""))
        let layout = try XCTUnwrap(create["layout"] as? [String: [String: String]])
        XCTAssertEqual(layout, ["block": ["flavor": "com.superlogical.terminal.shell"]])
        let selection = try XCTUnwrap(calls.entries.last { $0.method == "client.perform" }?.params)
        XCTAssertEqual(selection["client_id"] as? String, client)
        XCTAssertEqual(selection["action"] as? String, "session.select")
        XCTAssertEqual(selection["args"] as? [String: String], ["session_id": session, "window_id": window])
        XCTAssertEqual(calls.entries.last?.params["data"] as? String, command + "\r")
    }

    func testBackgroundWithoutClientOrServerRefusesBeforeAnySideEffect() {
        for result: (Int32, String, String) in [
            (0, #"{"clients":[]}"#, ""),
            (4, "", "Error: no Rex server is running at /tmp/rex.sock, and autostart is disabled"),
        ] {
            let calls = Calls()
            calls.overrides = { $0 == "client.list" ? result : nil }
            XCTAssertThrowsError(try launch(calls, activation: .background)) {
                guard case TerminalError.backgroundNeedsARunningTerminal("Rex") = $0 else {
                    return XCTFail("Wrong error: \($0)")
                }
            }
            XCTAssertEqual(calls.methods, ["client.list"])
        }
    }

    func testForegroundStartsOnceAndPollsUntilClientAppears() throws {
        let calls = Calls()
        var reads = 0
        calls.overrides = { method in
            guard method == "client.list" else { return nil }
            reads += 1
            if reads == 1 { return (0, #"{"clients":[]}"#, "") }
            if reads == 2 { return (4, "", "Error: no Rex server is running at /tmp/rex.sock, and autostart is disabled") }
            return nil
        }
        _ = try launch(calls, activation: .foreground)
        XCTAssertEqual(Array(calls.methods.prefix(5)), ["client.list", "open", "client.list", "client.list", "client.perform"])
        XCTAssertEqual(calls.methods.filter { $0 == "open" }.count, 2)
        XCTAssertGreaterThan(calls.time, 0)
    }

    func testCreationRetriesASubprocessFailureOnceWithTheSameKeyButNotARejection() throws {
        for shouldRetry in [true, false] {
            let calls = Calls()
            var failures = 0
            calls.overrides = { method in
                guard method == "session.new_window", failures < 2 else { return nil }
                failures += 1
                if shouldRetry { throw CocoaError(.fileReadUnknown) }
                // Measured for a session Rex does not have.
                return (3, "", #"Error: stream response "control-1" failed: session session:123 not found (status=404 code=session_not_found)"#)
            }
            XCTAssertThrowsError(try launch(calls, activation: .background)) {
                guard case TerminalError.rexRPCFailed = $0 else { return XCTFail("Wrong error: \($0)") }
            }
            let requests = calls.entries.filter { $0.method == "session.new_window" }
            XCTAssertEqual(requests.count, shouldRetry ? 2 : 1)
            let key = requests.first?.params["idempotency_key"] as? String
            XCTAssertNotNil(UUID(uuidString: key ?? ""))
            XCTAssertTrue(requests.allSatisfy { $0.params["idempotency_key"] as? String == key })
        }
    }

    func testCreationRetriesALostReplyOnceWithTheSameKey() throws {
        // Measured from the bundled CLI when the connection closed after Rex had created the tab.
        let lost = "Error: reading API control: reading control message: failed to get reader: failed to read frame header: EOF"
        for retryIsAnswered in [true, false] {
            let calls = Calls()
            var attempts = 0
            calls.overrides = { method in
                guard method == "session.new_window" else { return nil }
                attempts += 1
                return attempts == 1 || !retryIsAnswered ? (1, "", lost) : nil
            }
            if retryIsAnswered {
                guard case .rex(_, let actualBlock, _) = try launch(calls, activation: .background) else {
                    return XCTFail("Expected a Rex session handle")
                }
                XCTAssertEqual(actualBlock, block)
            } else {
                XCTAssertThrowsError(try launch(calls, activation: .background)) {
                    guard case TerminalError.rexRPCFailed(let message) = $0 else { return XCTFail("Wrong error: \($0)") }
                    XCTAssertTrue(message.contains(lost), message)
                }
            }
            let requests = calls.entries.filter { $0.method == "session.new_window" }
            XCTAssertEqual(requests.count, 2)
            let key = requests.first?.params["idempotency_key"] as? String
            XCTAssertNotNil(UUID(uuidString: key ?? ""))
            XCTAssertTrue(requests.allSatisfy { $0.params["idempotency_key"] as? String == key })
            XCTAssertEqual(
                calls.methods.filter { $0 == RexBlockMethod.write.rawValue }.count, retryIsAnswered ? 1 : 0
            )
        }
    }

    func testOversizedPayloadNeverWritesWhenCanonicalPersists() {
        let calls = Calls()
        calls.overrides = { $0 == RexBlockMethod.inputMode.rawValue ? (0, #"{"canonical":true}"#, "") : nil }
        XCTAssertThrowsError(try launch(calls, activation: .background, command: String(repeating: "x", count: 1024))) {
            guard case TerminalError.rexRPCFailed(let message) = $0 else { return XCTFail("Wrong error: \($0)") }
            XCTAssertTrue(message.contains("1025"))
        }
        XCTAssertGreaterThanOrEqual(calls.time, 10)
        XCTAssertGreaterThan(calls.methods.filter { $0 == RexBlockMethod.inputMode.rawValue }.count, 1)
        XCTAssertFalse(calls.methods.contains(RexBlockMethod.write.rawValue))
    }

    func testSessionlessClientCreatesInitialWindowOnlyInForeground() throws {
        for activation: TabActivation in [.foreground, .background] {
            let calls = Calls()
            calls.overrides = { method in
                guard method == "client.list" else { return nil }
                return (0, #"{"clients":[{"client_id":"client:123","info":{"kind":"app","platform":"macos"},"principal":{"kind":"peer"},"session_ids":[]}]}"#, "")
            }
            if activation == .background {
                XCTAssertThrowsError(try launch(calls, activation: activation)) {
                    guard case TerminalError.backgroundNeedsARunningTerminal("Rex") = $0 else {
                        return XCTFail("Wrong error: \($0)")
                    }
                }
                XCTAssertEqual(calls.methods, ["client.list"])
                continue
            }
            _ = try launch(calls, activation: activation)
            XCTAssertEqual(Array(calls.methods.prefix(5)), ["client.list", "client.perform", "session.create", "client.perform", "open"])
            let create = try XCTUnwrap(calls.entries.first { $0.method == "session.create" }?.params)
            XCTAssertNotNil(UUID(uuidString: create["idempotency_key"] as? String ?? ""))
            XCTAssertEqual(create["initial_windows"] as? [[String: [String: [String: String]]]], [
                ["layout": ["block": ["flavor": "com.superlogical.terminal.shell"]]],
            ])
            let selection = calls.entries.last { $0.method == "client.perform" }
            XCTAssertEqual(selection?.params["args"] as? [String: String], ["session_id": session, "window_id": window])
        }
    }
}
