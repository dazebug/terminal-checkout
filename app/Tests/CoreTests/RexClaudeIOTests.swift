import Foundation
import XCTest
@testable import Core

final class RexClaudeIOTests: XCTestCase {
    private let session = "session:01a25296-1261-7591-9636-55cc437adb37"
    private let block = "block:01a252a3-a5aa-7451-8e26-c046bdc445f9"

    private func io(
        _ handler: @escaping (String, [String: Any]) throws -> String
    ) -> RexClaudeIO {
        let rpc = RexRPC(cliPath: "/test/rex", run: { _, args, stdin, _ in
            XCTAssertEqual(Array(args.prefix(7)), [
                "--autostart=false", "block", "call", "-s", self.session, "-b", self.block,
            ])
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stdin.utf8)) as? [String: Any])
            return (0, try handler(args[7], payload), "")
        })
        return RexClaudeIO(rpc: rpc, sessionID: session, blockID: block)
    }

    func testTTYLookupReturnsGatePathWithExactlyOneDevicePrefix() {
        let io = io { method, _ in
            XCTAssertEqual(method, RexBlockMethod.process.rawValue)
            return #"{"child":{"pid":36926},"foreground":{"pid":80733}}"#
        }
        var pids: [Int32] = []
        let path = io.queryTTY(lookup: { pid, _ in
            pids.append(pid)
            return "  ttys023\n"
        })
        XCTAssertEqual(pids, [36926])
        XCTAssertEqual(path, "/dev/ttys023")
    }

    func testTTYLookupRejectsNoTTYAndPathInsteadOfBasename() {
        let io = io { _, _ in #"{"child":{"pid":36926}}"# }
        for output in ["??\n", "/dev/ttys023\n", "ttys023\nttys024\n"] {
            XCTAssertNil(io.queryTTY(timeout: 0.01, interval: 0.01, log: { _ in }, lookup: { _, _ in output }))
        }
    }

    func testWriteRequiresExactUTF8ByteCount() {
        let text = "한\u{15}\u{7f}\r"
        for claimedBytes in [6, 5] {
            let io = io { method, params in
                XCTAssertEqual(method, RexBlockMethod.write.rawValue)
                XCTAssertEqual(Array((params["data"] as? String ?? "").utf8), Array(text.utf8))
                return #"{"bytes_written":\#(claimedBytes)}"#
            }
            XCTAssertEqual(io.write(text), claimedBytes == 6)
        }
    }

    func testWriteLogsClosedTabAndReturnsFalse() {
        let rpc = RexRPC(cliPath: "/test/rex", run: { _, _, _, _ in
            (3, "", #"Error: block target "block:01a252a3-a5aa-7451-8e26-c046bdc445f9" not found"#)
        })
        let io = RexClaudeIO(rpc: rpc, sessionID: session, blockID: block)
        var messages: [String] = []
        XCTAssertFalse(io.write("\r", log: { messages.append($0) }))
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages.first?.contains("Rex tab closed") == true)
    }

    func testCompleteFormatReturnsOnlyVisibleRows() {
        let io = io { method, params in
            switch method {
            case RexBlockMethod.size.rawValue:
                return #"{"rows":2,"columns":80}"#
            case RexBlockMethod.format.rawValue:
                XCTAssertEqual(params["format"] as? String, "text")
                XCTAssertEqual(params["max_bytes"] as? Int, 64)
                return #"{"content":"old\n\nprompt�\n"}"#
            default:
                XCTFail("Complete screen reads must not call blob_read")
                return "{}"
            }
        }
        XCTAssertEqual(RexScreenReadLog().read(io, maxBytes: 64), "\nprompt�")
    }

    func testResizeDuringScreenReadDiscardsTheOldInputCopy() {
        var methods: [String] = []
        let io = io { method, _ in
            methods.append(method)
            switch method {
            case RexBlockMethod.size.rawValue:
                if methods.count == 1 { return #"{"rows":3,"columns":80}"# }
                return #"{"rows":2,"columns":120}"#
            case RexBlockMethod.format.rawValue:
                return #"{"content":"scroll 1\nscroll 2\nold input copy\nvisible 1\nvisible 2"}"#
            default:
                XCTFail("Unexpected method \(method)")
                return "{}"
            }
        }
        XCTAssertNil(RexScreenReadLog().read(io, log: { _ in }))
        XCTAssertEqual(methods, [
            RexBlockMethod.size.rawValue, RexBlockMethod.format.rawValue, RexBlockMethod.size.rawValue,
        ])
    }

    func testBlobSuffixUsesOnePageAndDropsSplitCharacterBeforeVisibleRows() {
        var offsets: [Int] = []
        var limits: [Int] = []
        let io = io { method, params in
            switch method {
            case RexBlockMethod.size.rawValue:
                return #"{"rows":2,"columns":80}"#
            case RexBlockMethod.format.rawValue:
                return #"{"content":"prefix","id":1,"total":65545}"#
            case RexBlockMethod.blobRead.rawValue:
                XCTAssertEqual(params["id"] as? Int, 1)
                offsets.append(try XCTUnwrap(params["offset"] as? Int))
                limits.append(try XCTUnwrap(params["max_bytes"] as? Int))
                return #"{"id":1,"data":"��cut\n한�\nxy\n","total":65545,"eof":true}"#
            default:
                XCTFail("Unexpected method")
                return "{}"
            }
        }
        XCTAssertEqual(RexScreenReadLog().read(io), "한�\nxy")
        XCTAssertEqual(offsets, [9])
        XCTAssertEqual(limits, [983040])
    }

    func testBlobSuffixCannotUsePartialRowForMissingScreenRow() {
        let io = io { method, _ in
            switch method {
            case RexBlockMethod.size.rawValue:
                return #"{"rows":2,"columns":80}"#
            case RexBlockMethod.format.rawValue:
                return #"{"content":"prefix","id":1,"total":65546}"#
            default:
                return #"{"id":1,"data":"cut\nprompt","total":65546,"eof":true}"#
            }
        }
        XCTAssertNil(RexScreenReadLog().read(io, maxBytes: 10, log: { _ in }))
    }

    func testMalformedOrUnverifiableScreenReturnsNil() {
        for blob in [
            #"{"id":2,"data":"cut\nprompt","total":65546,"eof":true}"#,
            #"{"id":1,"data":"cut\nprompt","total":65546,"eof":false}"#,
            #"{"id":1,"data":"cut\nprompt","total":65547,"eof":true}"#,
            #"{"id":1,"data":"cut\nprompt","total":65546}"#,
            #"{"id":1,"data":"prompt","total":65546,"eof":true}"#,
        ] {
            var blobCalls = 0
            let io = io { method, _ in
                switch method {
                case RexBlockMethod.size.rawValue: return #"{"rows":1,"columns":80}"#
                case RexBlockMethod.format.rawValue: return #"{"content":"prefix","id":1,"total":65546}"#
                default:
                    blobCalls += 1
                    return blob
                }
            }
            XCTAssertNil(RexScreenReadLog().read(io, maxBytes: 10, log: { _ in }), blob)
            XCTAssertEqual(blobCalls, 1, blob)
        }
    }

    func testScreenReadSuppressesRepeatedFailureUntilSuccessOrDeliveryEnd() {
        var content = "{}"
        let io = io { method, _ in
            method == RexBlockMethod.size.rawValue ? #"{"rows":1,"columns":80}"# : content
        }
        let tracker = RexScreenReadLog()
        var messages: [String] = []
        let log: (String) -> Void = { messages.append($0) }
        XCTAssertNil(tracker.read(io, log: log))
        XCTAssertNil(tracker.read(io, log: log))
        XCTAssertEqual(messages.count, 1)
        content = #"{"content":"prompt"}"#
        XCTAssertEqual(tracker.read(io, log: log), "prompt")
        content = "{}"
        XCTAssertNil(tracker.read(io, log: log))
        XCTAssertEqual(messages.count, 2)
        tracker.forget()
        XCTAssertNil(tracker.read(io, log: log))
        XCTAssertEqual(messages.count, 3)
    }
}
