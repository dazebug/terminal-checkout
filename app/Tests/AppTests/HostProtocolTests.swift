import Core
import Darwin
import TestSupport
import XCTest
@testable import App

let rejectedCommandProbe: [String: Any] = [
    "command_template": "z {repo}", "variables": ["evil": "x"],
]

/// What the retained response oracle does: keep trying the path until something is there, send one
/// request, and wait for the answer. Its two facts are read from the test's thread under a lock.
final class RelayAtTheDoor {
    private let lock = NSLock()
    private var asked_ = false
    private var answer_: [String: Any]?

    var asked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return asked_
    }

    var answer: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return answer_
    }

    func connectAndAsk(_ request: [String: Any], at path: String, givingUp seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        Thread.detachNewThread { [self] in
            var connection: Int32?
            while connection == nil, Date() < deadline {
                connection = connectToUnixSocket(path: path)
                if connection == nil { usleep(2_000) }
            }
            guard let connection else { return }
            defer { close(connection) }
            guard let payload = try? JSONSerialization.data(withJSONObject: request),
                  writeFramedMessage(payload, toFD: connection)
            else { return }
            lock.lock()
            asked_ = true
            lock.unlock()

            guard let data = readFramedMessage(fromFD: connection),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { return }
            lock.lock()
            answer_ = json
            lock.unlock()
        }
    }
}

/// The request path has no protocol branch left between JSON decoding and Core's response.
final class HostProtocolTests: XCTestCase {
    /// `#filePath` and not `Bundle`: the sources are what this asserts about, and a bundle would
    /// answer with whatever the build happened to copy.
    private var hostServerSourcePath: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // AppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // app
            .appendingPathComponent("Sources/App/HostServer.swift")
            .path
    }

    private var previousTerminal: String?
    private var previousPlacementIdentity: Any?
    private var previousPlacementFixedName: Any?
    private var previousPlacementArrangement: Any?

    override func setUpWithError() throws {
        try super.setUpWithError()
        previousTerminal = UserDefaults.standard.string(forKey: "terminal")
        previousPlacementIdentity = UserDefaults.standard.object(forKey: CmuxPlacementStorageKey.identityMode)
        previousPlacementFixedName = UserDefaults.standard.object(forKey: CmuxPlacementStorageKey.fixedName)
        previousPlacementArrangement = UserDefaults.standard.object(forKey: CmuxPlacementStorageKey.arrangement)
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        if let previousTerminal {
            UserDefaults.standard.set(previousTerminal, forKey: "terminal")
        } else {
            UserDefaults.standard.removeObject(forKey: "terminal")
        }
        restore(previousPlacementIdentity, forKey: CmuxPlacementStorageKey.identityMode)
        restore(previousPlacementFixedName, forKey: CmuxPlacementStorageKey.fixedName)
        restore(previousPlacementArrangement, forKey: CmuxPlacementStorageKey.arrangement)
    }

    private func restore(_ value: Any?, forKey key: String) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// The socket response is Core's response exactly. The source assertions pin the request-path
    /// shape — direct `handleRequest`, no decoded-payload inspection, and only the cmux-plus-items
    /// dispatch condition — while the live socket assertion below compares the complete response, so a wrapper that adds
    /// a field fails even when it preserves the call spelling.
    /// The installation record is a separate invariant: it is stamped for every framed message
    /// before parsing, so malformed input counts too (CLAUDE.md:45).
    func testServeUsesHandleRequestOutputAndRecordsBeforeParsing() throws {
        let source = try auditSource(hostServerSourcePath, claim: .sourceStructure).text
        let requestPathStart = try XCTUnwrap(source.range(of: "let response = execQueue.sync {")).lowerBound
        let responseEncoding = try XCTUnwrap(source.range(of: "let payload =")).lowerBound
        let requestPath = String(source[requestPathStart..<responseEncoding])
        XCTAssertTrue(
            requestPath.contains("handleRequest(json: json, baseDirectory: Settings.baseDirectory"),
            "the socket path no longer returns handleRequest's response directly"
        )
        XCTAssertTrue(
            requestPath.contains("json[\"items\"]"),
            "cmux grouped dispatch must be selected from the items[] request shape"
        )
        XCTAssertFalse(
            requestPath.contains("json[\"command_template\"]")
                || requestPath.contains("json[\"variables\"]")
                || requestPath.contains("json[\"claude_inputs\"]"),
            "the socket path must not inspect per-item request fields"
        )
        XCTAssertFalse(requestPath.contains("query"), "the socket path special-cases a request shape")

        let record = try XCTUnwrap(source.range(of: "Settings.recordRequestEvidence()")).lowerBound
        let parse = try XCTUnwrap(source.range(of: "let json = ((try? JSONSerialization.jsonObject")).lowerBound
        let recordOffset = source.distance(from: source.startIndex, to: record)
        let parseOffset = source.distance(from: source.startIndex, to: parse)
        XCTAssertLessThan(recordOffset, parseOffset, "the install record moved after JSON parsing")

        let expected = handleRequest(
            json: rejectedCommandProbe, baseDirectory: Settings.baseDirectory
        ) { _ in }
        let directory = "/tmp/tc-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        let server = HostServer(socketPath: path)
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(rejectedCommandProbe, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer, "the server did not answer the command")
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "the socket response differs from handleRequest's complete output"
        )
    }

    /// **The internal-error literal is the one response that stays bare, and not by omission.**
    ///
    /// `serve` builds it when `JSONSerialization` could not turn the Core response into bytes. The
    /// app emits it as a transport fallback, not as a second protocol response to decorate.
    ///
    /// The fallback has no locale claim — a response that could not be composed says nothing about
    /// the language.
    func testTheInternalErrorLiteralIsNotComposedAndCarriesNothing() throws {
        let literal = #"{"success":false,"error":"internal error"}"#
        let parsed = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(literal.utf8)) as? [String: Any]
        )
        XCTAssertEqual(parsed.count, 2, "the internal-error literal grew a protocol field")
        XCTAssertEqual(parsed["success"] as? Bool, false)
        XCTAssertEqual(parsed["error"] as? String, "internal error")
        // and the source still emits exactly that literal — a lint, because the branch needs a
        // failed serialisation to reach
        let source = try auditSource(hostServerSourcePath, claim: .sourceLiteral).text
        XCTAssertTrue(
            source.contains(#"Data(#"{"success":false,"error":"internal error"}"#),
            "the fallback literal moved; decide again whether it may claim a locale"
        )
    }

    /// A legacy request snapshots the settings terminal only after it reaches the serial launch queue.
    func testLegacyTerminalSnapshotOccursAfterExecQueueAdmission() throws {
        let request: [String: Any] = ["command_template": "echo terminal-snapshot"]
        let directory = "/tmp/tc-terminal-snapshot-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let firstRunnerEntered = DispatchSemaphore(value: 0)
        let releaseFirstRunner = DispatchSemaphore(value: 0)
        let secondBeforeQueue = DispatchSemaphore(value: 0)
        let releaseSecondBeforeQueue = DispatchSemaphore(value: 0)
        let admissionLock = NSLock()
        var admissionCount = 0
        let lock = NSLock()
        var terminals: [Terminal] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, terminal, _, _ in
                lock.lock()
                let index = terminals.count
                terminals.append(terminal)
                lock.unlock()
                if index == 0 {
                    firstRunnerEntered.signal()
                    releaseFirstRunner.wait()
                }
                return .none
            },
            beforeExecQueueAdmission: {
                admissionLock.lock()
                admissionCount += 1
                let index = admissionCount
                admissionLock.unlock()
                if index == 2 {
                    secondBeforeQueue.signal()
                    releaseSecondBeforeQueue.wait()
                }
            }
        )
        try server.start()
        defer {
            releaseFirstRunner.signal()
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let first = RelayAtTheDoor()
        first.connectAndAsk(request, at: path, givingUp: 10)
        XCTAssertEqual(
            firstRunnerEntered.wait(timeout: .now() + 2), .success,
            "the first request did not reach the injected runner"
        )

        let second = RelayAtTheDoor()
        second.connectAndAsk(request, at: path, givingUp: 10)
        XCTAssertEqual(
            secondBeforeQueue.wait(timeout: .now() + 2), .success,
            "the server did not hold the second request before queue admission"
        )

        UserDefaults.standard.set(Terminal.warp.rawValue, forKey: "terminal")
        releaseSecondBeforeQueue.signal()
        releaseFirstRunner.signal()

        let answerDeadline = Date().addingTimeInterval(10)
        while (first.answer == nil || second.answer == nil), Date() < answerDeadline {
            Thread.sleep(forTimeInterval: 0.01)
        }

        lock.lock()
        let observed = terminals
        lock.unlock()
        XCTAssertEqual(observed, [.iterm, .warp])
    }

    /// A batch stops launching at the response budget and marks the remaining items as unlaunched.
    func testBatchLaunchesStopBeforeResponseDeadline() throws {
        let request: [String: Any] = [
            "command": "echo deadline",
            "items": (1...8).map { ["variables": ["repo": "repo\($0)"]] },
        ]
        let directory = "/tmp/tc-batch-deadline-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let clockLock = NSLock()
        var fakeNow = Date(timeIntervalSince1970: 0)
        var fakeMonotonicNow: TimeInterval = 0
        var launches = 0
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                launches += 1
                fakeNow = fakeNow.addingTimeInterval(30)
                fakeMonotonicNow += 30
                clockLock.unlock()
                return .none
            },
            now: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeNow
            },
            monotonicNow: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeMonotonicNow
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        XCTAssertEqual(actual["success"] as? Bool, false)
        XCTAssertEqual(actual["error"] as? String, "3 of 8 items failed")

        let results = try XCTUnwrap(actual["items"] as? [[String: Any]])
        XCTAssertEqual(results.count, 8)
        clockLock.lock()
        let observedLaunches = launches
        clockLock.unlock()
        XCTAssertEqual(observedLaunches, 5, "the sixth item reaches the 150-second budget and is not launched")
        for result in results.prefix(5) {
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result["success"] as? Bool, true)
        }
        for result in results.suffix(3) {
            XCTAssertEqual(result["success"] as? Bool, false)
            XCTAssertEqual(
                result["error"] as? String,
                "not launched — response deadline exceeded"
            )
        }
    }

    /// A deadline-cut item still owns a labeled timeline and records why it was not launched.
    func testDeadlineCutBatchItemEmitsItsNotLaunchedTimelineStep() throws {
        let request: [String: Any] = [
            "command": "echo cut-timeline",
            "items": (1...8).map { ["variables": ["repo": "repo\($0)"]] },
        ]
        let directory = "/tmp/tc-batch-cut-timeline-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let clockLock = NSLock()
        var fakeMonotonicNow: TimeInterval = 0
        var launches = 0
        var linesByItem: [String: [String]] = [:]
        let linesLock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                launches += 1
                fakeMonotonicNow += 150
                clockLock.unlock()
                return .none
            },
            timelineFactory: { _, label in
                let itemLabel = label ?? "legacy"
                return DeliveryTimeline(
                    emit: { message in
                        linesLock.lock()
                        linesByItem[itemLabel, default: []].append(message)
                        linesLock.unlock()
                    },
                    label: label
                )
            },
            monotonicNow: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeMonotonicNow
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        _ = try XCTUnwrap(relay.answer)

        linesLock.lock()
        let cutItemLines = linesByItem["item 2/8"] ?? []
        linesLock.unlock()
        XCTAssertEqual(launches, 1)
        XCTAssertEqual(cutItemLines.count, 1, "a cut item must still emit one timeline step")
        XCTAssertTrue(
            cutItemLines.first?.hasPrefix(
                "[item 2/8] not launched — response deadline exceeded"
            ) == true,
            "the cut item's timeline must identify the deadline rejection"
        )
    }

    /// Issue #72: two launches can each fit under 180 seconds while their aggregate crosses it.
    /// This characterizes the accepted v1 boundary rather than changing the synchronous launcher.
    func testIssue72AllowsTwoSubDeadlineLaunchesAcrossAggregateRelayWindow() throws {
        let request: [String: Any] = [
            "command": "echo issue-72",
            "items": [
                ["variables": ["repo": "first"]],
                ["variables": ["repo": "second"]],
            ],
        ]
        let directory = "/tmp/tc-issue-72-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let clockLock = NSLock()
        var fakeMonotonicNow: TimeInterval = 0
        var launches = 0
        var launchDurations: [TimeInterval] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                let start = fakeMonotonicNow
                let duration: TimeInterval = launches == 0 ? 149 : 32
                launches += 1
                fakeMonotonicNow += duration
                launchDurations.append(fakeMonotonicNow - start)
                clockLock.unlock()
                return .none
            },
            monotonicNow: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeMonotonicNow
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        XCTAssertEqual(actual["success"] as? Bool, true)
        let results = try XCTUnwrap(actual["items"] as? [[String: Any]])
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { result in
            result.count == 1 && result["success"] as? Bool == true
        })

        clockLock.lock()
        let observedLaunches = launches
        let observedDurations = launchDurations
        clockLock.unlock()
        XCTAssertEqual(observedLaunches, 2)
        XCTAssertEqual(observedDurations, [149, 32])
        XCTAssertTrue(observedDurations.allSatisfy { $0 < 180 })
    }

    /// The response budget uses monotonic elapsed time even when the wall clock moves backward.
    func testBatchLaunchBudgetUsesMonotonicElapsedTimeWhenWallClockMovesBackward() throws {
        let request: [String: Any] = [
            "command": "echo monotonic-deadline",
            "items": (1...8).map { ["variables": ["repo": "repo\($0)"]] },
        ]
        let directory = "/tmp/tc-batch-monotonic-deadline-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let clockLock = NSLock()
        var fakeWallClock = Date(timeIntervalSince1970: 0)
        var fakeMonotonicNow: TimeInterval = 0
        var launches = 0
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                launches += 1
                fakeMonotonicNow += 40
                if launches == 1 {
                    fakeWallClock = fakeWallClock.addingTimeInterval(-3600)
                }
                clockLock.unlock()
                return .none
            },
            now: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeWallClock
            },
            monotonicNow: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeMonotonicNow
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        XCTAssertEqual(actual["success"] as? Bool, false)
        XCTAssertEqual(actual["error"] as? String, "4 of 8 items failed")

        let results = try XCTUnwrap(actual["items"] as? [[String: Any]])
        XCTAssertEqual(results.count, 8)
        clockLock.lock()
        let observedLaunches = launches
        clockLock.unlock()
        XCTAssertEqual(observedLaunches, 4, "the fifth item reaches 160 monotonic seconds")
        for result in results.prefix(4) {
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result["success"] as? Bool, true)
        }
        for result in results.suffix(4) {
            XCTAssertEqual(result["success"] as? Bool, false)
            XCTAssertEqual(
                result["error"] as? String,
                "not launched — response deadline exceeded"
            )
        }
    }

    /// A one-item typed batch still emits the batch-level Warp warning exactly once.
    func testServeLogsOneWarpWarningForOneItemTypedBatch() throws {
        let request: [String: Any] = [
            "command": "claude",
            "claude_inputs": ["/review"],
            "items": [["variables": [String: Any]()]],
        ]
        let warningNeedle =
            "a Warp batch of 1 item(s) schedules typed claude input (first at item 1) — delivery needs the Accessibility permission and each tab watched"

        let directory = "/tmp/tc-batch-warp-one-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )
        let logsLock = NSLock()
        var logs: [String] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in .none },
            log: { message in
                logsLock.lock()
                logs.append(message)
                logsLock.unlock()
            }
        )
        try server.start()
        let previousToolExecutables = Settings.toolExecutables
        Settings.toolExecutables = ["claude": true]
        defer {
            Settings.toolExecutables = previousToolExecutables
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.warp.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        _ = try XCTUnwrap(relay.answer)

        logsLock.lock()
        let warnings = logs.filter { $0.contains(warningNeedle) }
        logsLock.unlock()
        XCTAssertEqual(warnings.count, 1, "one-item typed batches should emit one Warp warning")
    }

    /// A typed item cut by the response budget must not emit a Warp warning before it is prepared.
    func testServeDoesNotWarnForTypedItemCutByResponseDeadline() throws {
        let request: [String: Any] = [
            "command": "claude",
            "claude_inputs": ["{number}"],
            "items": [
                ["variables": ["number": "plain"]],
                ["variables": ["number": "/review"]],
            ],
        ]
        let warningNeedle =
            "a Warp batch of 2 item(s) schedules typed claude input (first at item 2) — delivery needs the Accessibility permission and each tab watched"

        let directory = "/tmp/tc-batch-warp-deadline-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )
        let clockLock = NSLock()
        var fakeNow = Date(timeIntervalSince1970: 0)
        var fakeMonotonicNow: TimeInterval = 0
        let logsLock = NSLock()
        var logs: [String] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                fakeNow = fakeNow.addingTimeInterval(150)
                fakeMonotonicNow += 150
                clockLock.unlock()
                return .none
            },
            log: { message in
                logsLock.lock()
                logs.append(message)
                logsLock.unlock()
            },
            now: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeNow
            },
            monotonicNow: {
                clockLock.lock()
                defer { clockLock.unlock() }
                return fakeMonotonicNow
            }
        )
        try server.start()
        let previousToolExecutables = Settings.toolExecutables
        Settings.toolExecutables = ["claude": true]
        defer {
            Settings.toolExecutables = previousToolExecutables
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.warp.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        XCTAssertEqual(actual["success"] as? Bool, false)

        logsLock.lock()
        let warnings = logs.filter { $0.contains(warningNeedle) }
        logsLock.unlock()
        XCTAssertEqual(warnings.count, 0, "a deadline-cut typed item must not warn")
    }

    /// Each transport item gets its own timeline label on every emitted stage, including follow-ups.
    func testServeWritesOneTimelinePerBatchItem() throws {
        let request: [String: Any] = [
            "command": "echo item-metrics",
            "items": [
                ["variables": ["repo": "one"]],
                ["variables": ["repo": "two"]],
            ],
        ]
        let expected = handleRequest(json: request) { _ in }
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        var linesByItem: [String: [String]] = [:]
        let lock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in .none },
            timelineFactory: { _, label in
                let itemLabel = label ?? "legacy"
                lock.lock()
                linesByItem[itemLabel] = []
                lock.unlock()
                return DeliveryTimeline(
                    emit: { message in
                        lock.lock()
                        linesByItem[itemLabel, default: []].append(message)
                        lock.unlock()
                    },
                    label: label
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "batch transport still has to serialize as Core's handleRequest output"
        )

        lock.lock()
        let firstItemLines = linesByItem["item 1/2"] ?? []
        let secondItemLines = linesByItem["item 2/2"] ?? []
        lock.unlock()
        XCTAssertEqual(firstItemLines.count, 2, "the first item emits two launch-path timeline stages")
        XCTAssertEqual(secondItemLines.count, 2, "the second item emits two launch-path timeline stages")
        XCTAssertTrue(
            firstItemLines.allSatisfy { $0.hasPrefix("[item 1/2] ") },
            "every first-item timeline stage must carry its own label"
        )
        XCTAssertTrue(
            secondItemLines.allSatisfy { $0.hasPrefix("[item 2/2] ") },
            "every second-item timeline stage must carry its own label"
        )
    }

    /// A batch rejected during content validation still emits one labeled timeline per item —
    /// the per-item observability contract does not depend on whether anything launched.
    func testServeWritesOneTimelinePerContentRejectedBatchItem() throws {
        let request: [String: Any] = [
            "command": "echo {repo}",
            "items": [
                ["variables": ["repo": "one"]],
                ["variables": [:]],
            ],
        ]
        let expected = handleRequest(json: request) { _ in }
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let launchesLock = NSLock()
        var launches = 0
        var linesByItem: [String: [String]] = [:]
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                launchesLock.lock()
                launches += 1
                launchesLock.unlock()
                return .none
            },
            timelineFactory: { _, label in
                let itemLabel = label ?? "legacy"
                launchesLock.lock()
                linesByItem[itemLabel] = []
                launchesLock.unlock()
                return DeliveryTimeline(
                    emit: { message in
                        launchesLock.lock()
                        linesByItem[itemLabel, default: []].append(message)
                        launchesLock.unlock()
                    },
                    label: label
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "the validation-rejection response must stay byte-identical to Core's handleRequest output"
        )

        launchesLock.lock()
        let observedLaunches = launches
        let firstItemLines = linesByItem["item 1/2"] ?? []
        let secondItemLines = linesByItem["item 2/2"] ?? []
        launchesLock.unlock()
        XCTAssertEqual(observedLaunches, 0, "a batch with a content failure launches nothing")
        XCTAssertEqual(firstItemLines.count, 1, "the valid item records why the batch never launched it")
        XCTAssertTrue(
            firstItemLines.first?.hasPrefix(
                "[item 1/2] not launched — batch rejected during validation"
            ) == true,
            "the valid item's stage carries its label and the shared rejection notice"
        )
        XCTAssertEqual(secondItemLines.count, 1, "the failing item records its own rejection")
        XCTAssertTrue(
            secondItemLines.allSatisfy { $0.hasPrefix("[item 2/2] ") },
            "the failing item's timeline stage must carry its own label"
        )
        XCTAssertTrue(
            secondItemLines.first?.contains("repo") == true,
            "the failing item's stage names the missing variable, mirroring its response error"
        )
    }

    /// The second item keeps the request-arrival stopwatch, so the first item's launch time remains in its total.
    func testServeSecondItemTimelineTotalIncludesFirstLaunchTime() throws {
        let request: [String: Any] = [
            "command": "echo anchored-timeline",
            "items": [
                ["variables": ["repo": "one"]],
                ["variables": ["repo": "two"]],
            ],
        ]

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let clockLock = NSLock()
        var fakeNow: Date?
        let linesLock = NSLock()
        var lines: [String] = []
        var anchors: [Date] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                clockLock.lock()
                fakeNow = fakeNow?.addingTimeInterval(2)
                clockLock.unlock()
                return .none
            },
            timelineFactory: { arrival, label in
                clockLock.lock()
                if fakeNow == nil { fakeNow = arrival }
                clockLock.unlock()

                anchors.append(arrival)
                return DeliveryTimeline(
                    now: {
                        clockLock.lock()
                        defer { clockLock.unlock() }
                        return fakeNow ?? arrival
                    },
                    emit: { message in
                        linesLock.lock()
                        lines.append(message)
                        linesLock.unlock()
                    },
                    startedAt: arrival,
                    label: label
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        _ = try XCTUnwrap(relay.answer)

        linesLock.lock()
        let captured = lines
        linesLock.unlock()
        XCTAssertTrue(
            captured.contains { $0.contains("item 2/2") && $0.contains("total 2.0s") },
            "item 2's total must include the first launch's two fake seconds"
        )
        XCTAssertEqual(anchors.count, 2, "each batch item should create one anchored timeline")
        if anchors.count == 2 {
            XCTAssertEqual(anchors[0], anchors[1], "all item timelines must share request arrival")
        }
    }

    /// Batch launches stay serial because `handleRequest` runs inside the HostServer `execQueue` for each frame.
    func testServeExecutesBatchLaunchesSequentially() throws {
        let request: [String: Any] = [
            "command": "echo serial-order",
            "items": [
                ["variables": ["repo": "one"]],
                ["variables": ["repo": "two"]],
                ["variables": ["repo": "three"]],
            ],
        ]
        _ = handleRequest(json: request) { _ in }

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        var launches = 0
        var active = 0
        var maximumActive = 0
        let lock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                lock.lock()
                active += 1
                maximumActive = max(maximumActive, active)
                launches += 1
                lock.unlock()

                Thread.sleep(forTimeInterval: 0.05)

                lock.lock()
                active -= 1
                lock.unlock()
                return .none
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        _ = try XCTUnwrap(relay.answer)

        lock.lock()
        let observedLaunches = launches
        let observedMaxActive = maximumActive
        lock.unlock()
        XCTAssertEqual(observedLaunches, 3, "every batch item should launch exactly once")
        XCTAssertLessThanOrEqual(
            observedMaxActive, 1,
            "batch launches should not overlap because `execQueue` wraps the request path"
        )
    }

    /// Warp batch warnings are logged once for a qualifying batch and never for the same batch on non-Warp.
    func testServeLogsOneWarpBatchWarningOnlyWhenApplicable() throws {
        let request: [String: Any] = [
            "command": "claude",
            "claude_inputs": ["{number}"],
            "items": [
                ["variables": ["number": "/review"]],
                ["variables": ["number": "plain"]],
            ],
        ]
        let expected = handleRequest(json: request) { _ in }
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
        let warningNeedle =
            "a Warp batch of 2 item(s) schedules typed claude input (first at item 1) — delivery needs the Accessibility permission and each tab watched"

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )
        var logs: [String] = []
        let logsLock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in .none },
            log: { message in
                logsLock.lock()
                logs.append(message)
                logsLock.unlock()
            }
        )
        try server.start()
        let previousToolExecutables = Settings.toolExecutables
        Settings.toolExecutables = ["claude": true]
        defer {
            Settings.toolExecutables = previousToolExecutables
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let relayIterm = RelayAtTheDoor()
        relayIterm.connectAndAsk(request, at: path, givingUp: 10)
        let deadlineIterm = Date().addingTimeInterval(10)
        while relayIterm.answer == nil, Date() < deadlineIterm {
            Thread.sleep(forTimeInterval: 0.01)
        }
        _ = try XCTUnwrap(relayIterm.answer)

        logsLock.lock()
        let preWarpWarnings = logs.filter { $0.contains(warningNeedle) }
        logsLock.unlock()
        XCTAssertEqual(preWarpWarnings.count, 0, "non-Warp batches should not emit this warning")

        logsLock.lock()
        logs.removeAll()
        logsLock.unlock()
        UserDefaults.standard.set(Terminal.warp.rawValue, forKey: "terminal")
        let relayWarp = RelayAtTheDoor()
        relayWarp.connectAndAsk(request, at: path, givingUp: 10)
        let deadlineWarp = Date().addingTimeInterval(10)
        while relayWarp.answer == nil, Date() < deadlineWarp {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relayWarp.answer)
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "batch transport response should match Core on the same request"
        )

        logsLock.lock()
        let warpWarnings = logs.filter { $0.contains(warningNeedle) }
        logsLock.unlock()
        XCTAssertEqual(warpWarnings.count, 1, "Warp batch warning should be emitted once")
    }

    /// A request that fails structural validation must return the Core response and never call the
    /// terminal runner.
    func testServeReturnsBatchValidationFailureBeforeLaunch() throws {
        let request: [String: Any] = [
            "command": "echo bad",
            "items": ["not an item"],
        ]
        let expected = handleRequest(json: request) { _ in
            XCTFail("run must not be called on validation failure")
        }
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        var runInvocations = 0
        let runLock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                runLock.lock()
                runInvocations += 1
                runLock.unlock()
                return .none
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "validation failure must match Core's non-launch response"
        )

        runLock.lock()
        let invocations = runInvocations
        runLock.unlock()
        XCTAssertEqual(invocations, 0, "validation failure must not launch anything")
    }

    /// A size violation is rejected before any launch with the batch shared failure response.
    func testServeReturnsCapExceededFailureBeforeLaunch() throws {
        let request: [String: Any] = [
            "command": "echo cap",
            "items": (0...batchItemLimit).map { ["variables": ["repo": "repo\($0)"]] },
        ]
        let expected = handleRequest(json: request) { _ in
            XCTFail("run must not be called on cap failure")
        }
        let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])

        let directory = "/tmp/tc-batch-protocol-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        var runInvocations = 0
        let runLock = NSLock()
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                runLock.lock()
                runInvocations += 1
                runLock.unlock()
                return .none
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let deadline = Date().addingTimeInterval(10)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let actual = try XCTUnwrap(relay.answer)
        let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        XCTAssertEqual(
            actualBytes, expectedBytes,
            "cap rejection must be serialized from Core before launch"
        )

        runLock.lock()
        let invocations = runInvocations
        runLock.unlock()
        XCTAssertEqual(invocations, 0, "cap rejection must not launch anything")
    }

    func testCmuxBatchPreparesAndAdmitsEveryInputBeforeGroupedExecution() throws {
        let emptyVariables: [String: Any] = [:]
        let request: [String: Any] = [
            "command": "echo grouped",
            "claude_inputs": ["!echo first", "!echo second"],
            "items": [
                ["variables": emptyVariables],
                ["variables": emptyVariables],
            ],
        ]
        let directory = "/tmp/tc-cmux-grouped-admission-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let lock = NSLock()
        var perItemCalls = 0
        var groupedCalls = 0
        var preparedCommands: [String] = []
        var preparedInputCounts: [Int] = []
        var observedChannel: CmuxChannel?
        var wasAdmitted = false
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in
                lock.lock()
                perItemCalls += 1
                lock.unlock()
                return .none
            },
            runCmuxBatch: { request in
                lock.lock()
                groupedCalls += 1
                preparedCommands = request.prepared.map(\.command)
                preparedInputCounts = request.prepared.map { $0.claudeInputs.count }
                observedChannel = request.channel
                wasAdmitted = ClaudeDelivery.isInFlight
                lock.unlock()
                let failure = TerminalError.cmuxRPCFailed("group failed")
                let results: [Result<TerminalSessionHandle, Error>] = [
                    .failure(failure), .failure(failure),
                ]
                return CmuxGroupedExecution(
                    results: results,
                    path: .layoutCreate,
                    didFallbackToTabs: request.plan.didFallbackToTabs
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.cmux.rawValue, forKey: "terminal")
        UserDefaults.standard.set("always-new", forKey: CmuxPlacementStorageKey.identityMode)
        UserDefaults.standard.set("", forKey: CmuxPlacementStorageKey.fixedName)
        UserDefaults.standard.set("pane", forKey: CmuxPlacementStorageKey.arrangement)

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let response = try answer(for: relay)
        XCTAssertEqual(response["success"] as? Bool, false)

        lock.lock()
        let observed = (
            perItemCalls, groupedCalls, preparedCommands, preparedInputCounts,
            observedChannel, wasAdmitted
        )
        lock.unlock()
        XCTAssertEqual(observed.0, 0, "cmux batches must not use the per-item runner")
        XCTAssertEqual(observed.1, 1)
        XCTAssertEqual(observed.2, ["echo grouped", "echo grouped"])
        // Consecutive ! inputs are merged into one submitted line before grouped execution.
        XCTAssertEqual(observed.3, [1, 1])
        XCTAssertEqual(observed.4, Optional(CmuxChannel.stable))
        XCTAssertTrue(observed.5, "all typed items must be admitted before grouped execution")
        XCTAssertFalse(ClaudeDelivery.isInFlight, "failed grouped items must return admissions")
    }

    func testCmuxGroupedPlacementIsRecordedPerItemAndInCheckoutLog() throws {
        let emptyVariables: [String: Any] = [:]
        let request: [String: Any] = [
            "command": "echo fallback",
            "items": (1...9).map { _ in ["variables": emptyVariables] },
        ]
        let directory = "/tmp/tc-cmux-grouped-timeline-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let timelineLock = NSLock()
        var linesByItem: [String: [String]] = [:]
        let logsLock = NSLock()
        var logs: [String] = []
        var receivedPlan: CmuxPlacementPlan?
        var groupedCalls = 0
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, _ in XCTFail("cmux grouped batches must not use runInTerminal"); return .none },
            runCmuxBatch: { request in
                receivedPlan = request.plan
                groupedCalls += 1
                var results: [Result<TerminalSessionHandle, Error>] = []
                for index in 0..<request.plan.itemCount {
                    results.append(.success(.cmux(
                        surfaceID: "surface-\(index)",
                        workspaceID: "workspace-1",
                        cliPath: "/cmux",
                        socketPath: "/tmp/cmux.sock"
                    )))
                }
                return CmuxGroupedExecution(
                    results: results,
                    path: .tabCreate,
                    // Exercise HostServer's diagnostic branch independently of the current plan cap.
                    didFallbackToTabs: true
                )
            },
            timelineFactory: { _, label in
                let itemLabel = label ?? "legacy"
                return DeliveryTimeline(
                    emit: { line in
                        timelineLock.lock()
                        linesByItem[itemLabel, default: []].append(line)
                        timelineLock.unlock()
                    },
                    label: label
                )
            },
            log: { line in
                logsLock.lock()
                logs.append(line)
                logsLock.unlock()
            },
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.cmux.rawValue, forKey: "terminal")
        UserDefaults.standard.set("always-new", forKey: CmuxPlacementStorageKey.identityMode)
        UserDefaults.standard.set("", forKey: CmuxPlacementStorageKey.fixedName)
        UserDefaults.standard.set("pane", forKey: CmuxPlacementStorageKey.arrangement)

        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let response = try answer(for: relay)
        XCTAssertEqual(response["success"] as? Bool, true)
        XCTAssertEqual((response["items"] as? [[String: Any]])?.count, 9)

        XCTAssertEqual(groupedCalls, 1)
        XCTAssertEqual(
            receivedPlan?.requestedArrangement,
            Optional(CmuxPlacementArrangement.panePerItem)
        )
        XCTAssertEqual(
            receivedPlan?.effectiveArrangement,
            Optional(CmuxPlacementArrangement.panePerItem)
        )
        XCTAssertEqual(receivedPlan?.didFallbackToTabs, false)
        let placement = "cmux grouped placement: tabCreate (pane fallback to tabs, N=9)"
        timelineLock.lock()
        let itemOneLines = linesByItem["item 1/9"] ?? []
        let itemNineLines = linesByItem["item 9/9"] ?? []
        timelineLock.unlock()
        XCTAssertTrue(itemOneLines.contains { $0.contains(placement) })
        XCTAssertTrue(itemNineLines.contains { $0.contains(placement) })
        XCTAssertTrue(itemOneLines.contains { $0.contains("cmux tab created") })
        XCTAssertTrue(itemNineLines.contains { $0.contains("cmux tab created") })
        logsLock.lock()
        let observedLogs = logs
        logsLock.unlock()
        XCTAssertTrue(
            observedLogs.contains { $0.contains(placement) },
            "the selected placement must also reach checkoutLog"
        )
    }

    func testCmuxGroupedAdmissionRefusalStartsNoSideEffect() throws {
        XCTAssertTrue(ClaudeDelivery.admitRestart())
        defer { ClaudeDelivery.withdrawRestartAdmission() }

        let emptyVariables: [String: Any] = [:]
        let request: [String: Any] = [
            "command": "echo refused",
            "claude_inputs": ["!echo input"],
            "items": [
                ["variables": emptyVariables],
                ["variables": emptyVariables],
            ],
        ]
        let directory = "/tmp/tc-cmux-grouped-refusal-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let lock = NSLock()
        var groupedCalls = 0
        let server = HostServer(
            socketPath: path,
            runCmuxBatch: { _ in
                lock.lock()
                groupedCalls += 1
                lock.unlock()
                return CmuxGroupedExecution(
                    results: [], path: .layoutCreate, didFallbackToTabs: false
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.cmux.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let response = try answer(for: relay)
        XCTAssertEqual(response["success"] as? Bool, false)
        XCTAssertEqual(response["error"] as? String, "2 of 2 items failed")
        let results = try XCTUnwrap(response["items"] as? [[String: Any]])
        XCTAssertEqual(results.map { $0["success"] as? Bool }, [false, false])
        XCTAssertEqual(groupedCalls, 0, "admission refusal must happen before grouped execution")
        XCTAssertFalse(ClaudeDelivery.isInFlight)
    }

    func testNonCmuxBatchKeepsPerItemRunnerAndDoesNotUseGroupedHook() throws {
        let defaults = UserDefaults.standard
        let originalTerminal = defaults.object(forKey: "terminal")
        defer { defaults.set(originalTerminal, forKey: "terminal") }

        let emptyVariables: [String: Any] = [:]
        let request: [String: Any] = [
            "command": "echo legacy-batch",
            "items": [
                ["variables": emptyVariables],
                ["variables": emptyVariables],
            ],
        ]
        let directory = "/tmp/tc-non-cmux-batch-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let lock = NSLock()
        var perItemTerminals: [Terminal] = []
        var groupedCalls = 0
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, terminal, _, _ in
                lock.lock()
                perItemTerminals.append(terminal)
                lock.unlock()
                return .none
            },
            runCmuxBatch: { _ in
                lock.lock()
                groupedCalls += 1
                lock.unlock()
                return CmuxGroupedExecution(
                    results: [], path: .layoutCreate, didFallbackToTabs: false
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        for terminal: Terminal in [.iterm, .rex] {
            defaults.set(terminal.rawValue, forKey: "terminal")
            let relay = RelayAtTheDoor()
            relay.connectAndAsk(request, at: path, givingUp: 10)
            let response = try answer(for: relay)
            XCTAssertEqual(response["success"] as? Bool, true, terminal.rawValue)
        }
        lock.lock()
        let observed = (perItemTerminals, groupedCalls)
        lock.unlock()
        XCTAssertEqual(observed.0, [.iterm, .iterm, .rex, .rex])
        XCTAssertEqual(observed.1, 0)
    }

    /// The background setting is read per request, from the same single source as the terminal, and
    /// reaches both the single launch and a cmux batch
    func testStoredTabActivationReachesTheSingleLaunchAndTheCmuxBatch() throws {
        let directory = "/tmp/tc-activation-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )
        let lock = NSLock()
        var single: [TabActivation] = []
        var batch: [TabActivation] = []
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, _, _, activation in
                lock.lock()
                single.append(activation)
                lock.unlock()
                return .none
            },
            runCmuxBatch: { request in
                lock.lock()
                batch.append(request.activation)
                lock.unlock()
                return CmuxGroupedExecution(results: [], path: .layoutCreate, didFallbackToTabs: false)
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
            UserDefaults.standard.removeObject(forKey: "tabActivation")
        }
        UserDefaults.standard.set(TabActivation.background.rawValue, forKey: "tabActivation")

        UserDefaults.standard.set(Terminal.iterm.rawValue, forKey: "terminal")
        let first = RelayAtTheDoor()
        let noVariables: [String: Any] = [:]
        first.connectAndAsk(["command_template": "echo one", "variables": noVariables], at: path, givingUp: 10)
        _ = try answer(for: first)

        UserDefaults.standard.set(Terminal.cmux.rawValue, forKey: "terminal")
        UserDefaults.standard.set("always-new", forKey: CmuxPlacementStorageKey.identityMode)
        UserDefaults.standard.set("", forKey: CmuxPlacementStorageKey.fixedName)
        UserDefaults.standard.set("pane", forKey: CmuxPlacementStorageKey.arrangement)
        let second = RelayAtTheDoor()
        second.connectAndAsk(
            ["command": "echo batch", "items": [["variables": noVariables], ["variables": noVariables]]],
            at: path, givingUp: 10
        )
        _ = try answer(for: second)

        lock.lock()
        let observed = (single, batch)
        lock.unlock()
        XCTAssertEqual(observed.0, [.background])
        XCTAssertEqual(observed.1, [.background])
    }

    func testLegacySingleRequestDoesNotUseGroupedHook() throws {
        let request: [String: Any] = ["command_template": "echo legacy-single"]
        let directory = "/tmp/tc-cmux-legacy-single-\(UUID().uuidString.prefix(8))"
        let path = directory + "/s.sock"
        let canonical = CanonicalSocketOverride(path)
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: nil
        )

        let lock = NSLock()
        var perItemCalls = 0
        var groupedCalls = 0
        let server = HostServer(
            socketPath: path,
            runInTerminal: { _, terminal, _, _ in
                lock.lock()
                perItemCalls += 1
                XCTAssertEqual(terminal, .cmux)
                lock.unlock()
                return .none
            },
            runCmuxBatch: { _ in
                lock.lock()
                groupedCalls += 1
                lock.unlock()
                return CmuxGroupedExecution(
                    results: [], path: .layoutCreate, didFallbackToTabs: false
                )
            }
        )
        try server.start()
        defer {
            server.stop()
            _ = canonical
            try? FileManager.default.removeItem(atPath: directory)
        }

        UserDefaults.standard.set(Terminal.cmux.rawValue, forKey: "terminal")
        let relay = RelayAtTheDoor()
        relay.connectAndAsk(request, at: path, givingUp: 10)
        let response = try answer(for: relay)
        XCTAssertEqual(response["success"] as? Bool, true)
        lock.lock()
        let observed = (perItemCalls, groupedCalls)
        lock.unlock()
        XCTAssertEqual(observed.0, 1)
        XCTAssertEqual(observed.1, 0)
    }

    private func answer(
        for relay: RelayAtTheDoor, timeout: TimeInterval = 10,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while relay.answer == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        return try XCTUnwrap(relay.answer, "the server did not answer", file: file, line: line)
    }

}
