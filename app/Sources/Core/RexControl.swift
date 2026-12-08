import CoreServices
import Foundation

public let rexBundleID = "com.superlogical.rex"

public func rexCLICandidatePaths(applicationURLs: [URL], homeDirectory: String) -> [String] {
    let bundleCLI = "Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
    let serverCLI = "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
    // Keep the fixed candidates in lockstep with install.sh, adding LaunchServices discoveries before the server fallback.
    let fixedApps = [
        URL(fileURLWithPath: "/Applications/Rex.app"),
        URL(fileURLWithPath: homeDirectory).appendingPathComponent("Applications/Rex.app"),
    ]
    let bundlePaths = (fixedApps + applicationURLs).map {
        $0.appendingPathComponent(bundleCLI).standardizedFileURL.path
    }
    var seen = Set<String>()
    return bundlePaths.filter { seen.insert($0).inserted }
        + [(homeDirectory as NSString).appendingPathComponent(serverCLI)]
}

public func rexApplicationURLs() -> [URL] {
    LSCopyApplicationURLsForBundleIdentifier(rexBundleID as CFString, nil)?
        .takeRetainedValue() as? [URL] ?? []
}

public func findRexCLI(
    applicationURLs: [URL] = rexApplicationURLs(),
    homeDirectory: String = NSHomeDirectory(),
    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
) -> String? {
    rexCLICandidatePaths(applicationURLs: applicationURLs, homeDirectory: homeDirectory)
        .first(where: isExecutable)
}

public enum RexIdentifierKind: String, Equatable {
    case session, block, window, client

    fileprivate var pattern: String { "\(rawValue):(?=[0-9A-Fa-f-]*[0-9A-Fa-f])[0-9A-Fa-f-]+" }

    fileprivate func validate(_ value: String) throws {
        guard value.range(of: "\\A\(pattern)\\z", options: .regularExpression) != nil else {
            throw RexControlError.invalidIdentifier(self)
        }
    }
}

public enum RexControlError: Error, Equatable {
    case invalidIdentifier(RexIdentifierKind)
    case invalidParameters
    case invalidTimeout
    case invalidResponse(String)
    case ambiguousLocalClients
    case remoteControlOff
    case blockNotFound
    case serverNotRunning
    /// The control stream ended before an answer arrived, so whether Rex acted on the request is
    /// unknown. Carries the CLI's line.
    case replyLost(String)
    case commandFailed(Int32, String)
    case subprocessFailed(String)
    case writeByteCountMismatch(expected: Int, actual: Int)
}

public enum RexAPIMethod: String {
    case clientList = "client.list"
    case clientPerform = "client.perform"
    case createSession = "session.create"
    case newWindow = "session.new_window"
}

public enum RexBlockMethod: String {
    case write
    case process
    case inputMode = "input_mode"
    case size
    case format
    case blobRead = "blob_read"
}

func rexAPIArguments(_ method: RexAPIMethod) -> [String] {
    ["--autostart=false", "api", "call", method.rawValue, "-"]
}

func rexBlockArguments(_ method: RexBlockMethod, sessionID: String, blockID: String) throws -> [String] {
    try RexIdentifierKind.session.validate(sessionID)
    try RexIdentifierKind.block.validate(blockID)
    return ["--autostart=false", "block", "call", "-s", sessionID, "-b", blockID, method.rawValue, "-"]
}

func classifyRexFailure(status: Int32, stderr: String) -> RexControlError {
    // Accept the CLI's optional final line ending without ignoring extra diagnostic lines.
    let line = stderr.hasSuffix("\n") ? String(stderr.dropLast()) : stderr
    let refusal = #"Rex.app is not accepting actions. Turn on Remote Control in its Settings under General. (status=403 code=refused)"#
    let refusalPattern = #"\AError: stream response "control-[0-9]+" failed: "#
        + NSRegularExpression.escapedPattern(for: refusal) + #"\z"#
    if status == 1, line.range(of: refusalPattern, options: .regularExpression) != nil {
        return .remoteControlOff
    }
    let missingPattern = #"\AError: block target ""# + RexIdentifierKind.block.pattern + #"" not found\z"#
    if status == 3, line.range(of: missingPattern, options: .regularExpression) != nil {
        return .blockNotFound
    }
    let noServerPattern = #"\AError: no Rex server is running at [^\r\n]+, and autostart is disabled\z"#
    if status == 4, line.range(of: noServerPattern, options: .regularExpression) != nil {
        return .serverNotRunning
    }
    // The CLI could not read the control stream, so the answer is lost (measured:
    // docs/context/rex-integration.md). A failed dial is not this case: it exits 4 with another
    // message and has sent nothing.
    let lostReplyPattern = #"\AError: reading API control: [^\r\n]+\z"#
    if status == 1, line.range(of: lostReplyPattern, options: .regularExpression) != nil {
        return .replyLost(line)
    }
    return .commandFailed(status, stderr)
}

// The variables that pick a server or a target, which would send a call somewhere other than this
// Mac's Rex. Not every REX_ variable: REX_RUNTIME_DIR and the like locate that Rex and must stay.
private let rexTargetEnvironmentKeys: Set<String> = [
    "REX_SERVER", "REX_SESSION", "REX_BLOCK", "REX_CLIENT",
]

func rexRPCEnvironment(_ environment: [String: String]) -> [String: String] {
    environment.filter { !rexTargetEnvironmentKeys.contains($0.key) }
}

public struct RexRPC {
    typealias Runner = (String, [String], String, TimeInterval) throws -> (Int32, String, String)

    public let cliPath: String
    private let run: Runner

    public init(cliPath: String) {
        self.init(cliPath: cliPath) { path, arguments, input, timeout in
            try runProcess(
                path, arguments, input: input,
                env: rexRPCEnvironment(ProcessInfo.processInfo.environment), timeout: timeout
            )
        }
    }

    init(cliPath: String, run: @escaping Runner) {
        self.cliPath = cliPath
        self.run = run
    }

    public func call(
        _ method: RexAPIMethod, parameters: [String: Any] = [:], timeout: TimeInterval = 5
    ) throws -> String {
        try invoke(rexAPIArguments(method), parameters: parameters, timeout: timeout)
    }

    public func call(
        _ method: RexBlockMethod, sessionID: String, blockID: String,
        parameters: [String: Any] = [:], timeout: TimeInterval = 5
    ) throws -> String {
        try invoke(
            rexBlockArguments(method, sessionID: sessionID, blockID: blockID),
            parameters: parameters, timeout: timeout
        )
    }

    private func invoke(
        _ arguments: [String], parameters: [String: Any], timeout: TimeInterval
    ) throws -> String {
        guard timeout.isFinite, timeout > 0 else { throw RexControlError.invalidTimeout }
        try validateRexParameterIdentifiers(parameters)
        guard JSONSerialization.isValidJSONObject(parameters),
              let data = try? JSONSerialization.data(withJSONObject: parameters) else {
            throw RexControlError.invalidParameters
        }
        let result: (status: Int32, stdout: String, stderr: String)
        do {
            result = try run(cliPath, arguments, String(decoding: data, as: UTF8.self), timeout)
        } catch {
            throw RexControlError.subprocessFailed(error.localizedDescription)
        }
        guard result.status == 0 else {
            throw classifyRexFailure(status: result.status, stderr: result.stderr)
        }
        return result.stdout
    }
}

private func validateRexParameterIdentifiers(_ value: Any) throws {
    if let object = value as? [String: Any] {
        for (key, field) in object {
            if key.hasSuffix("_id"), let kind = RexIdentifierKind(rawValue: String(key.dropLast(3))) {
                guard let identifier = field as? String else { throw RexControlError.invalidIdentifier(kind) }
                try kind.validate(identifier)
            } else {
                try validateRexParameterIdentifiers(field)
            }
        }
    } else if let array = value as? [Any] {
        for element in array {
            try validateRexParameterIdentifiers(element)
        }
    }
}

private func decodeRexResponse<T: Decodable>(_ type: T.Type, from json: String, method: String) throws -> T {
    do {
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    } catch {
        throw RexControlError.invalidResponse(method)
    }
}

public struct RexLocalMacClient: Equatable {
    public let id: String
    public let sessionIDs: [String]
    /// The session attached last. Rex lists a client's sessions in attachment order (measured:
    /// docs/context/rex-integration.md), so this may not be the window the user looked at last.
    public var selectedSessionID: String? { sessionIDs.last }
}

public func rexLocalMacClient(from json: String) throws -> RexLocalMacClient? {
    struct Client: Decodable {
        struct Info: Decodable {
            let kind: String?
            let platform: String?
        }
        struct Principal: Decodable {
            let kind: String
        }
        let client_id: String
        let info: Info?
        let principal: Principal
        let connection_state: String?
        let session_ids: [String]?
    }

    struct Response: Decodable {
        let clients: [Client]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let list = try? container.decode([Client].self) {
                clients = list
            } else {
                struct Envelope: Decodable { let clients: [Client] }
                clients = try container.decode(Envelope.self).clients
            }
        }
    }

    let clients = try decodeRexResponse(Response.self, from: json, method: RexAPIMethod.clientList.rawValue)
    let localClients = clients.clients.filter {
        // `rex api describe client.list`: treat a missing or unknown connection state as connected.
        $0.info?.kind == "app" && $0.info?.platform == "macos" && $0.principal.kind == "peer"
            && $0.connection_state != "lost"
    }
    guard localClients.count <= 1 else { throw RexControlError.ambiguousLocalClients }
    guard let client = localClients.first else { return nil }
    let sessions = client.session_ids ?? []
    try RexIdentifierKind.client.validate(client.client_id)
    for session in sessions {
        try RexIdentifierKind.session.validate(session)
    }
    return RexLocalMacClient(id: client.client_id, sessionIDs: sessions)
}

public enum RexConnectionStatus: Equatable {
    case notInstalled
    case notRunning
    case remoteControlOff
    case reachable
}

public func classifyRexConnectionStatus(
    installed: Bool, client: Result<RexLocalMacClient?, Error>? = nil,
    control: Result<Void, Error>? = nil
) -> RexConnectionStatus {
    guard installed else { return .notInstalled }
    // A failed lookup cannot establish a usable local connection. Only an explicit client
    // refusal after that lookup establishes that Remote Control is off.
    guard case .success(.some)? = client else { return .notRunning }
    switch control {
    case .success?: return .reachable
    case .failure(let error)? where (error as? RexControlError) == .remoteControlOff:
        return .remoteControlOff
    case .failure?, nil: return .notRunning
    }
}

public struct RexWindowTarget: Equatable {
    public let windowID: String
    public let blockID: String
}

public func rexNewWindow(from json: String) throws -> RexWindowTarget {
    struct Response: Decodable {
        let window_id: String?
        let block_ids: [String?]?
    }
    let method = RexAPIMethod.newWindow.rawValue
    let response = try decodeRexResponse(Response.self, from: json, method: method)
    guard let window = response.window_id, let blocks = response.block_ids,
          let firstBlock = blocks.first, let block = firstBlock else {
        throw RexControlError.invalidResponse(method)
    }
    try RexIdentifierKind.window.validate(window)
    try RexIdentifierKind.block.validate(block)
    return RexWindowTarget(windowID: window, blockID: block)
}

public func rexChildPID(from json: String) throws -> Int32? {
    struct Response: Decodable {
        struct Child: Decodable { let pid: Int32 }
        let child: Child?
    }
    let method = RexBlockMethod.process.rawValue
    let response = try decodeRexResponse(Response.self, from: json, method: method)
    guard let pid = response.child?.pid else { return nil }
    guard pid > 0 else { throw RexControlError.invalidResponse(method) }
    return pid
}

public func rexValidateWrite(from json: String, text: String) throws {
    struct Response: Decodable { let bytes_written: Int }
    let method = RexBlockMethod.write.rawValue
    let written = try decodeRexResponse(Response.self, from: json, method: method).bytes_written
    guard written >= 0 else { throw RexControlError.invalidResponse(method) }
    let expected = text.utf8.count
    guard written == expected else {
        throw RexControlError.writeByteCountMismatch(expected: expected, actual: written)
    }
}

public func rexCanonicalMode(from json: String) throws -> Bool {
    struct Response: Decodable { let canonical: Bool }
    return try decodeRexResponse(Response.self, from: json, method: RexBlockMethod.inputMode.rawValue).canonical
}

public struct RexTerminalSize: Decodable, Equatable {
    public let rows: Int
    public let columns: Int
}

public func rexTerminalSize(from json: String) throws -> RexTerminalSize {
    let method = RexBlockMethod.size.rawValue
    let size = try decodeRexResponse(RexTerminalSize.self, from: json, method: method)
    guard size.rows > 0, size.columns > 0 else { throw RexControlError.invalidResponse(method) }
    return size
}

public struct RexFormat: Decodable {
    public let content: String
    public let id: Int?
    public let total: Int?
    public let eof: Bool?
}

public func rexFormat(from json: String) throws -> RexFormat {
    let method = RexBlockMethod.format.rawValue
    let response = try decodeRexResponse(RexFormat.self, from: json, method: method)
    guard (response.id == nil || response.total != nil),
          (response.id.map { $0 >= 0 } ?? true),
          (response.total.map { $0 >= 0 } ?? true) else {
        throw RexControlError.invalidResponse(method)
    }
    return response
}

public struct RexBlobRead: Decodable {
    public let id: Int
    public let data: String
    public let total: Int
    public let eof: Bool
}

public func rexBlobRead(from json: String) throws -> RexBlobRead {
    let method = RexBlockMethod.blobRead.rawValue
    let response = try decodeRexResponse(RexBlobRead.self, from: json, method: method)
    guard response.id >= 0, response.total >= 0 else { throw RexControlError.invalidResponse(method) }
    return response
}

/// The caller supplies complete text or a suffix proved to contain all requested rows.
/// Treat one final LF as the last row's delimiter, retaining all other blank rows.
public func rexScreenTail(_ text: String, rows: Int) -> String? {
    guard rows > 0 else { return nil }
    var lines = text.components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    return lines.suffix(rows).joined(separator: "\n")
}

public struct RexClientPerformance {
    public let performedBy: String
    public let result: [String: Any]?
}

public func rexClientPerformance(from json: String) throws -> RexClientPerformance {
    let method = RexAPIMethod.clientPerform.rawValue
    guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
          let performedBy = object["performed_by"] as? String else {
        throw RexControlError.invalidResponse(method)
    }
    try RexIdentifierKind.client.validate(performedBy)
    guard let result = object["result"] else { return RexClientPerformance(performedBy: performedBy, result: nil) }
    guard let fields = result as? [String: Any] else { throw RexControlError.invalidResponse(method) }
    return RexClientPerformance(performedBy: performedBy, result: fields)
}
