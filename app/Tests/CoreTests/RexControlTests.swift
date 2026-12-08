import Foundation
import XCTest
@testable import Core

final class RexControlTests: XCTestCase {
    private let session = "session:01a25296-1261-7591-9636-55cc437adb37"
    private let block = "block:01a252a3-a5aa-7451-8e26-c046bdc445f9"
    private let window = "window:01a252a3-a5bb-76b6-8653-cc8a46558ba5"
    private let client = "client:01a25286-9cd0-7a35-819c-788f5b7d3647"
    private let input = "A\u{15}B\u{7F}C한글\r"

    func testCLICandidatesKeepInstallerOrderAndDeduplicateDiscoveredBundles() {
        let apps = ["/Users/test/Applications/Rex.app", "/Volumes/Tools/Rex.app", "/Applications/Rex.app"].map {
            URL(fileURLWithPath: $0)
        }
        let home = "/Users/test"
        let system = "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
        let user = "/Users/test/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
        let custom = "/Volumes/Tools/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
        let server = "/Users/test/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
        XCTAssertEqual(rexCLICandidatePaths(applicationURLs: apps, homeDirectory: home), [system, user, custom, server])
        XCTAssertEqual(rexCLICandidatePaths(applicationURLs: [], homeDirectory: home), [system, user, server])
        XCTAssertEqual(findRexCLI(applicationURLs: apps, homeDirectory: home, isExecutable: {
            $0 != system
        }), user)
        XCTAssertEqual(findRexCLI(applicationURLs: [], homeDirectory: home, isExecutable: {
            $0 == server
        }), server)
        XCTAssertNil(findRexCLI(applicationURLs: apps, homeDirectory: home, isExecutable: { _ in false }))
    }

    func testRPCEnvironmentDropsOnlyRexTargetVariables() {
        let environment = [
            "REX_SERVER": "unix:///tmp/absent.sock",
            "REX_BLOCK": "block:01a25296-1261-7bac-ba1d-71770de5396b",
            "REX_SESSION": "session:x",
            "REX_CLIENT": "studio",
            "REX_RUNTIME_DIR": "/tmp/r",
            "REX_HOME": "/tmp/h",
            "REX_CONFIG": "/tmp/c.lua",
            "REX_BIN_DIR": "/x",
            "PATH": "/usr/bin:/bin",
        ]
        XCTAssertEqual(rexRPCEnvironment(environment), [
            "REX_RUNTIME_DIR": "/tmp/r",
            "REX_HOME": "/tmp/h",
            "REX_CONFIG": "/tmp/c.lua",
            "REX_BIN_DIR": "/x",
            "PATH": "/usr/bin:/bin",
        ])
    }

    func testRPCArgumentsUseFixedMethodsAndDisableAutostart() throws {
        XCTAssertEqual(rexAPIArguments(.newWindow), ["--autostart=false", "api", "call", "session.new_window", "-"])
        // These are the block methods listed by Rex when the qualified write name is refused.
        let methods: [(RexBlockMethod, String)] = [
            (.write, "write"), (.process, "process"), (.inputMode, "input_mode"),
            (.size, "size"), (.format, "format"), (.blobRead, "blob_read"),
        ]
        for (method, name) in methods {
            XCTAssertEqual(try rexBlockArguments(method, sessionID: session, blockID: block), [
                "--autostart=false", "block", "call", "-s", session, "-b", block, name, "-",
            ])
        }
    }

    func testInvalidIdentifiersNeverReachProcessRunner() throws {
        let run = RexRPC(cliPath: "/test/rex", run: { _, _, _, _ in
            XCTFail("Invalid identifiers must be rejected before spawning rex")
            return (0, "", "")
        })
        XCTAssertThrowsError(try run.call(.write, sessionID: "session:한글", blockID: block)) {
            XCTAssertEqual($0 as? RexControlError, .invalidIdentifier(.session))
        }
        for invalid in ["block:", "block:---", "block:a b", "block:abc\n", session] {
            XCTAssertThrowsError(try run.call(.write, sessionID: session, blockID: invalid)) {
                XCTAssertEqual($0 as? RexControlError, .invalidIdentifier(.block))
            }
        }
        for (key, kind): (String, RexIdentifierKind) in [
            ("session_id", .session), ("window_id", .window), ("client_id", .client), ("block_id", .block),
        ] {
            XCTAssertThrowsError(try run.call(.clientPerform, parameters: [
                "params": [key: "user text"],
            ])) {
                XCTAssertEqual($0 as? RexControlError, .invalidIdentifier(kind))
            }
        }
    }

    func testJSONStdinPreservesTextAndControlBytes() throws {
        let decomposed = "\u{1100}\u{1161}"
        let run = RexRPC(cliPath: "/test/rex", run: { path, arguments, stdin, timeout in
            XCTAssertEqual(path, "/test/rex")
            XCTAssertEqual(timeout, 2)
            XCTAssertTrue(arguments.joined().utf8.allSatisfy { $0 < 128 })
            let payload = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(stdin.utf8)) as? [String: String]
            )
            switch arguments[1] {
            case "block":
                XCTAssertEqual(arguments, try rexBlockArguments(.write, sessionID: self.session, blockID: self.block))
                XCTAssertEqual(Array(try XCTUnwrap(payload["data"]).utf8), Array(self.input.utf8))
            case "api":
                XCTAssertEqual(arguments, rexAPIArguments(.newWindow))
                XCTAssertEqual(Array(try XCTUnwrap(payload["label"]).utf8), Array(decomposed.utf8))
            default:
                XCTFail("Unexpected rex arguments")
            }
            return (0, "{}", "")
        })
        _ = try run.call(.write, sessionID: session, blockID: block, parameters: ["data": input], timeout: 2)
        _ = try run.call(.newWindow, parameters: ["label": decomposed], timeout: 2)
    }

    func testCLIErrorClassificationRequiresMeasuredStatusAndWholeStderr() {
        let refused = #"Error: stream response "control-1" failed: Rex.app is not accepting actions. Turn on Remote Control in its Settings under General. (status=403 code=refused)"#
        let missing = #"Error: block target "block:01a25299-8d86-75f3-a4f5-1254ca7330ff" not found"#
        XCTAssertEqual(classifyRexFailure(status: 1, stderr: refused), .remoteControlOff)
        XCTAssertEqual(classifyRexFailure(status: 3, stderr: missing), .blockNotFound)
        XCTAssertEqual(classifyRexFailure(status: 3, stderr: missing + "\n"), .blockNotFound)
        for (status, message): (Int32, String) in [
            (1, String(refused.dropFirst(7))), (3, String(missing.dropFirst(7))),
            (1, "prefix " + refused), (3, missing + " extra"),
            (1, refused + "\nother error"), (1, missing), (3, refused), (1, "Error: server unavailable"),
        ] {
            XCTAssertEqual(classifyRexFailure(status: status, stderr: message), .commandFailed(status, message))
        }
    }

    func testNoServerClassificationRequiresExitFourAndWholeStderr() {
        let missing = "Error: no Rex server is running at /tmp/tc-rex-support/nonexistent.sock, and autostart is disabled"
        XCTAssertEqual(classifyRexFailure(status: 4, stderr: missing), .serverNotRunning)
        XCTAssertEqual(classifyRexFailure(status: 4, stderr: missing + "\n"), .serverNotRunning)
        for (status, message): (Int32, String) in [
            (1, missing), (4, String(missing.dropFirst(7))), (4, missing + " extra"),
            (4, missing + "\nother error"),
            (4, "Error: no Rex server is running at , and autostart is disabled"),
        ] {
            XCTAssertEqual(classifyRexFailure(status: status, stderr: message), .commandFailed(status, message))
        }
    }

    func testLostReplyClassificationRequiresExitOneAndTheControlReadPrefix() {
        // Measured with the bundled CLI 1.0.1 when the connection closed after Rex had created the tab.
        let lost = "Error: reading API control: reading control message: failed to get reader: failed to read frame header: EOF"
        XCTAssertEqual(classifyRexFailure(status: 1, stderr: lost), .replyLost(lost))
        XCTAssertEqual(classifyRexFailure(status: 1, stderr: lost + "\n"), .replyLost(lost))
        for (status, message): (Int32, String) in [
            (4, lost), (1, String(lost.dropFirst(7))), (1, "prefix " + lost),
            (1, lost + "\nother error"), (1, "Error: reading API control: "),
            // A dial failure never sent the request, and exits 4.
            (4, #"Error: connecting to Rex server unix:///tmp/rex.sock: connecting to API control: failed to WebSocket dial: failed to send handshake request: Get "http://rex/api/control": EOF"#),
        ] {
            XCTAssertEqual(classifyRexFailure(status: status, stderr: message), .commandFailed(status, message))
        }
    }

    func testClientListAllowsMissingInfoAndDefaultsUnknownConnectionState() throws {
        let unidentified = #"{"client_id":"client:01a25286-9cc5-7845-91e6-0b26108f03e0","principal":{"kind":"peer","transport":"unix","display":"uid 501","uid":501,"gid":20,"pid":97572},"connected_at":"2026-12-08T07:01:23.397542+09:00","connection_state":"connected"}"#
        let mac = #"{"client_id":"client:01a25286-9cd0-7a35-819c-788f5b7d3647","info":{"kind":"app","platform":"macos","name":"Rex","version":"1.0.0","label":"Mac Studio"},"principal":{"kind":"peer","transport":"unix","uid":501,"gid":20,"pid":97572},"connection_state":"connected","session_ids":["session:01a25296-1261-7591-9636-55cc437adb37"]}"#
        XCTAssertEqual(try rexLocalMacClient(from: #"{"clients":[\#(unidentified),\#(mac)]}"#)?.id, client)
        let missingState = mac.replacingOccurrences(of: #""connection_state":"connected","#, with: "")
        let unknownState = mac.replacingOccurrences(of: #""connected""#, with: #""future-state""#)
        XCTAssertEqual(try rexLocalMacClient(from: "[\(missingState)]")?.id, client)
        XCTAssertEqual(try rexLocalMacClient(from: "[\(unknownState)]")?.id, client)
        let missingKind = mac.replacingOccurrences(of: #""kind":"app","#, with: "")
        let missingPlatform = mac.replacingOccurrences(of: #""platform":"macos","#, with: "")
        XCTAssertNil(try rexLocalMacClient(from: "[\(missingKind),\(missingPlatform)]"))
    }

    func testLocalClientFiltersOtherConnectionsAndUsesLastAttachedSession() throws {
        let mac = #"{"client_id":"client:01a25286-9cd0-7a35-819c-788f5b7d3647","info":{"kind":"app","platform":"macos","name":"Rex","version":"1.0.0","label":"Mac Studio"},"principal":{"kind":"peer","transport":"unix","uid":501,"gid":20,"pid":97572},"connection_state":"connected","session_ids":["session:01a25296-1261-7591-9636-55cc437adb37"]}"#
        let ios = #"{"client_id":"client:01a25292-cb0b-76ca-a6e0-9b0899cd4c5e","info":{"kind":"app","platform":"ios","name":"Rex","version":"1.0.1","label":"iPhone"},"principal":{"kind":"tailscale","transport":"tailscale"},"connection_state":"connected","session_ids":["session:01a25296-1261-7591-9636-55cc437adb37"]}"#
        let cli = #"{"client_id":"client:01a25297-a464-7ad9-b7cf-7b4aead57921","info":{"kind":"cli","platform":"macos","name":"rex","version":"1.0.1"},"principal":{"kind":"peer","transport":"unix","uid":501,"gid":20,"pid":88069},"connection_state":"connected"}"#
        let remoteMac = mac.replacingOccurrences(of: #""peer""#, with: #""tailscale""#)
        let lost = mac.replacingOccurrences(of: #""connected""#, with: #""lost""#)
        XCTAssertNil(try rexLocalMacClient(from: "[\(remoteMac),\(lost),\(ios),\(cli)]"))
        let local = try XCTUnwrap(rexLocalMacClient(from: "[\(ios),\(cli),\(mac)]"))
        XCTAssertEqual(local.id, client)
        XCTAssertEqual(local.selectedSessionID, session)
        let last = "session:abc-def"
        let multiple = mac.replacingOccurrences(
            of: "\"\(session)\"", with: "\"\(session)\",\"session:123\",\"\(last)\""
        )
        XCTAssertEqual(try rexLocalMacClient(from: "[\(multiple)]")?.selectedSessionID, last)
        let empty = mac.replacingOccurrences(of: "[\"\(session)\"]", with: "[]")
        XCTAssertNil(try rexLocalMacClient(from: "[\(empty)]")?.selectedSessionID)
        let secondMac = mac.replacingOccurrences(of: client, with: "client:abcdef")
        XCTAssertThrowsError(try rexLocalMacClient(from: "[\(mac),\(secondMac)]")) {
            XCTAssertEqual($0 as? RexControlError, .ambiguousLocalClients)
        }
    }

    func testNewWindowReturnsFirstBlockAndValidatesIdentifiers() throws {
        let response = #"{"window_id":"window:01a252a3-a5bb-76b6-8653-cc8a46558ba5","block_ids":["block:01a252a3-a5aa-7451-8e26-c046bdc445f9"],"revision":2}"#
        XCTAssertEqual(try rexNewWindow(from: response), RexWindowTarget(windowID: window, blockID: block))
        let multiple = response.replacingOccurrences(of: "\"\(block)\"]", with: "\"\(block)\",\"block:abc\"]")
        XCTAssertEqual(try rexNewWindow(from: multiple).blockID, block)
        XCTAssertThrowsError(try rexNewWindow(from: response.replacingOccurrences(of: "[\"\(block)\"]", with: "[]")))
        XCTAssertThrowsError(try rexNewWindow(from: response.replacingOccurrences(of: window, with: client)))
    }

    func testNewWindowRejectsMissingTargetsButAllowsNullableLaterBlocks() throws {
        XCTAssertEqual(try rexNewWindow(from: #"{"window_id":"\#(window)","block_ids":["\#(block)",null],"revision":2}"#).blockID, block)
        for response in [
            #"{"window_id":null,"block_ids":["\#(block)"],"revision":2}"#,
            #"{"window_id":"\#(window)","block_ids":null,"revision":2}"#,
            #"{"window_id":"\#(window)","block_ids":[null,"\#(block)"],"revision":2}"#,
        ] {
            XCTAssertThrowsError(try rexNewWindow(from: response))
        }
    }

    func testTerminalMetadataUsesChildPIDCanonicalModeAndPositiveSize() throws {
        let process = #"{"last_exit":null,"child":{"pid":36926,"user_id":0,"user":"root","name":"login","path":"/usr/bin/login"},"foreground":{"pid":80733,"user_id":501,"user":"choongjaelee","name":"claude","path":"/Users/choongjaelee/.local/share/claude/versions/bundles/2.1.339@253526cf39b7.ec9951fa/claude.app/Contents/MacOS/claude","argv0":"claude","cwd":"/Users/choongjaelee/Codes/terminal-checkout"},"home":"/Users/choongjaelee"}"#
        XCTAssertEqual(try rexChildPID(from: process), 36926)
        XCTAssertNil(try rexChildPID(from: #"{"child":null}"#))
        XCTAssertFalse(try rexCanonicalMode(from: #"{"echo":false,"canonical":false,"signals":false}"#))
        XCTAssertThrowsError(try rexCanonicalMode(from: #"{"canonical":0}"#))
        let size = #"{"columns":80,"rows":24,"cell_width_px":8,"cell_height_px":16,"owner":null,"desired":[]}"#
        XCTAssertEqual(try rexTerminalSize(from: size), RexTerminalSize(rows: 24, columns: 80))
        XCTAssertThrowsError(try rexTerminalSize(from: #"{"columns":0,"rows":24}"#))
    }

    func testPhysicalScreenRowsPreserveBlankRowsAndDropOneFinalSeparator() {
        XCTAssertEqual(rexScreenTail("2999\n3000\n\nfirst\nsecond\n", rows: 3), "\nfirst\nsecond")
        XCTAssertEqual(rexScreenTail("scrollback\nprompt\n\n", rows: 2), "prompt\n")
        XCTAssertEqual(rexScreenTail("하나\n둘", rows: 24), "하나\n둘")
        XCTAssertNil(rexScreenTail("text", rows: 0))
    }

    func testConnectionStatusRequiresOneLocalClientAndAWorkingControlProbe() {
        let local = RexLocalMacClient(id: client, sessionIDs: [session])
        XCTAssertEqual(classifyRexConnectionStatus(installed: false), .notInstalled)
        XCTAssertEqual(classifyRexConnectionStatus(installed: true, client: .success(nil)), .notRunning)
        for error: RexControlError in [.serverNotRunning, .ambiguousLocalClients, .subprocessFailed("offline")] {
            XCTAssertEqual(classifyRexConnectionStatus(installed: true, client: .failure(error)), .notRunning)
            XCTAssertEqual(classifyRexConnectionStatus(
                installed: true, client: .success(local), control: .failure(error)
            ), .notRunning)
        }
        XCTAssertEqual(classifyRexConnectionStatus(
            installed: true, client: .success(local), control: .failure(RexControlError.remoteControlOff)
        ), .remoteControlOff)
        XCTAssertEqual(classifyRexConnectionStatus(
            installed: true, client: .success(local), control: .success(())
        ), .reachable)
    }

    func testClientPerformAcceptsAcknowledgementAndUpdateStatus() throws {
        let simple = try rexClientPerformance(from: #"{"performed_by":"client:01a25286-9cd0-7a35-819c-788f5b7d3647"}"#)
        XCTAssertEqual(simple.performedBy, client)
        XCTAssertNil(simple.result)
        let status = try rexClientPerformance(from: #"{"result":{"automatic_checks":true,"channel":"stable"},"performed_by":"client:01a25286-9cd0-7a35-819c-788f5b7d3647"}"#)
        XCTAssertEqual(status.performedBy, client)
        XCTAssertEqual(status.result?["automatic_checks"] as? Bool, true)
        XCTAssertEqual(status.result?["channel"] as? String, "stable")
        XCTAssertThrowsError(try rexClientPerformance(from: #"{"performed_by":"window:abc"}"#))
    }
}
