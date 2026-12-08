import Foundation

struct RexClaudeIO {
    let rpc: RexRPC
    let sessionID: String
    let blockID: String

    func queryTTY(
        timeout: TimeInterval = 30, interval: TimeInterval = 0.2,
        log: (String) -> Void = checkoutLog, lookup: (Int32, TimeInterval) -> String? = rexProcessTTY
    ) -> String? {
        let clock = ProcessInfo.processInfo
        let deadline = clock.systemUptime + timeout
        var lastError: Error?
        while clock.systemUptime < deadline {
            do {
                let response = try rpc.call(
                    .process, sessionID: sessionID, blockID: blockID,
                    timeout: min(1, deadline - clock.systemUptime)
                )
                if let pid = try rexChildPID(from: response) {
                    let remaining = deadline - clock.systemUptime
                    if remaining > 0, let output = lookup(pid, min(1, remaining)),
                       let path = rexTTYPath(from: output) {
                        return path
                    }
                }
            } catch RexControlError.blockNotFound {
                log("the Rex tab closed while waiting for its tty — giving up on claude input")
                return nil
            } catch {
                lastError = error
            }
            let remaining = deadline - clock.systemUptime
            if remaining > 0 { Thread.sleep(forTimeInterval: min(interval, remaining)) }
        }
        let suffix = lastError.map { " (last error: \(errorMessage($0)))" } ?? ""
        log("Rex block \(blockID) did not report a tty within \(Int(timeout))s — giving up on claude input\(suffix)")
        return nil
    }

    func write(_ text: String, log: (String) -> Void = checkoutLog) -> Bool {
        do {
            let response = try rpc.call(.write, sessionID: sessionID, blockID: blockID, parameters: ["data": text])
            try rexValidateWrite(from: response, text: text)
            return true
        } catch RexControlError.blockNotFound {
            log("the Rex tab closed — claude input delivery stops")
        } catch {
            log("Rex write failed while delivering input: \(errorMessage(error))")
        }
        return false
    }

    func readScreen(maxBytes: Int) throws -> String {
        let size = try rexTerminalSize(from: rpc.call(.size, sessionID: sessionID, blockID: blockID))
        let format = try rexFormat(from: rpc.call(
            .format, sessionID: sessionID, blockID: blockID,
            parameters: ["format": "text", "max_bytes": maxBytes]
        ))
        let text: String
        if let id = format.id, let total = format.total {
            text = try readScreenBlob(id: id, total: total, rows: size.rows)
        } else {
            guard format.eof != false else {
                throw RexScreenReadError.incompleteFormat
            }
            text = format.content
        }
        // Resizing can move a scrollback row into the slice taken with the old dimensions.
        let sizeAfterRead = try rexTerminalSize(from: rpc.call(.size, sessionID: sessionID, blockID: blockID))
        guard sizeAfterRead == size else { throw RexScreenReadError.sizeChanged }
        guard let screen = rexScreenTail(text, rows: size.rows) else {
            throw RexScreenReadError.incompleteFormat
        }
        return screen
    }

    private func readScreenBlob(id: Int, total: Int, rows: Int) throws -> String {
        let offset = max(0, total - 64 * 1024)
        // One page and never a second: a byte offset can bisect a character, Rex replaces the cut
        // bytes with U+FFFD, and the returned string's byte count then cannot say where the next
        // page starts. 983_040 is 960 KiB, above which a reply can fail with too_large.
        let page = try rexBlobRead(from: rpc.call(
            .blobRead, sessionID: sessionID, blockID: blockID,
            parameters: ["id": id, "offset": offset, "max_bytes": 983_040]
        ))
        guard page.id == id, page.total == total, page.eof else {
            throw RexScreenReadError.incompleteBlob
        }
        return try completeBlobRows(page.data, startsMidBuffer: offset > 0, rows: rows)
    }
}

private enum RexScreenReadError: Error {
    case sizeChanged
    case incompleteFormat
    case incompleteBlob
    case insufficientRows
}

private func completeBlobRows(_ text: String, startsMidBuffer: Bool, rows: Int) throws -> String {
    guard startsMidBuffer else { return text }
    let bytes = text.utf8
    guard let firstLineEnd = bytes.firstIndex(of: 0x0A) else { throw RexScreenReadError.insufficientRows }
    let suffix = bytes[bytes.index(after: firstLineEnd)...]
    // A final LF terminates a physical row. It does not introduce another row.
    let rowCount = suffix.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
        + (suffix.isEmpty || suffix.last == 0x0A ? 0 : 1)
    guard rowCount >= rows else { throw RexScreenReadError.insufficientRows }
    return String(decoding: suffix, as: UTF8.self)
}

private func rexProcessTTY(pid: Int32, timeout: TimeInterval) -> String? {
    let result = try? runProcess(
        "/bin/ps", ["-o", "tty=", "-p", String(pid)], timeout: timeout,
        terminationGrace: claudeGateProbeLimits.terminationGrace, killWait: claudeGateProbeLimits.killWait
    )
    return result?.status == 0 ? result?.stdout : nil
}

private func rexTTYPath(from output: String) -> String? {
    let name = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard name.range(of: #"\Attys[0-9]+\z"#, options: .regularExpression) != nil else { return nil }
    return "/dev/" + name
}

/// Logs a failing screen read once, until its reason changes or a read succeeds: the reflection
/// check reads the screen repeatedly, and the same failure would otherwise be logged every time.
/// One instance per delivery, so deliveries share no state.
final class RexScreenReadLog {
    private var lastFailure: String?

    func read(
        _ io: RexClaudeIO, maxBytes: Int = 64 * 1024, log: (String) -> Void = checkoutLog
    ) -> String? {
        do {
            let text = try io.readScreen(maxBytes: maxBytes)
            forget()
            return text
        } catch {
            let reason = errorMessage(error)
            if reason != lastFailure {
                lastFailure = reason
                log("Rex block \(io.blockID) screen read failed: \(reason)")
            }
            return nil
        }
    }

    func forget() {
        lastFailure = nil
    }
}
