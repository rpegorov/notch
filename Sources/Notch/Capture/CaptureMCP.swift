import AppKit
import Foundation

// MARK: - Errors

enum CaptureError: Error, Sendable, Equatable {
    case draftaUnavailable
    case connectionClosed
    case timeout
    case handshakeFailed
    case toolFailed
}

// MARK: - Minimal JSON value tree

/// Sendable JSON representation used across the MCP actor and the model.
/// Kept free of `Any` so every value can cross actor and task boundaries.
indirect enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var intValue: Int64? {
        if case .int(let value) = self { return value }
        return nil
    }

    var foundationValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .int(let value): return NSNumber(value: value)
        case .double(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map { $0.foundationValue }
        case .object(let values):
            var dictionary: [String: Any] = [:]
            for (key, value) in values { dictionary[key] = value.foundationValue }
            return dictionary
        }
    }

    static func fromFoundation(_ value: Any) -> JSONValue {
        switch value {
        case is NSNull: return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
            let bound = 9_007_199_254_740_992.0
            if double.rounded() == double, double >= -bound, double <= bound {
                return .int(Int64(double))
            }
            return .double(double)
        case let string as String: return .string(string)
        case let array as [Any]: return .array(array.map(fromFoundation))
        case let dictionary as [String: Any]:
            var object: [String: JSONValue] = [:]
            for (key, value) in dictionary { object[key] = fromFoundation(value) }
            return .object(object)
        default: return .null
        }
    }

    func encodeData(options: JSONSerialization.WritingOptions = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: foundationValue, options: options)
    }

    static func decodeData(_ data: Data) throws -> JSONValue {
        fromFoundation(try JSONSerialization.jsonObject(with: data, options: []))
    }
}

// MARK: - JSON-RPC 2.0 codec

/// Newline-delimited JSON-RPC 2.0 messages in the shapes the Drafta MCP uses.
enum MCPCodec {
    nonisolated static let version = "2.0"
    nonisolated static let protocolVersion = "2024-11-05"

    nonisolated static func request(id: Int64, method: String, params: JSONValue?) -> JSONValue {
        var object: [String: JSONValue] = [
            "jsonrpc": .string(version),
            "id": .int(id),
            "method": .string(method)
        ]
        if let params { object["params"] = params }
        return .object(object)
    }

    nonisolated static func notification(method: String, params: JSONValue?) -> JSONValue {
        var object: [String: JSONValue] = [
            "jsonrpc": .string(version),
            "method": .string(method)
        ]
        if let params { object["params"] = params }
        return .object(object)
    }

    nonisolated static func parse(_ json: JSONValue) -> JSONRPCResponse? {
        guard case .object(let object) = json else { return nil }
        guard object["jsonrpc"] == .string(version) else { return nil }
        guard let id = object["id"] else { return nil }
        return JSONRPCResponse(id: id, result: object["result"], error: object["error"])
    }

    nonisolated static func errorCode(_ error: JSONValue?) -> Int? {
        guard let error, case .object(let object) = error else { return nil }
        return object["code"]?.intValue.map(Int.init)
    }

    nonisolated static func errorMessage(_ error: JSONValue?) -> String? {
        guard let error, case .object(let object) = error else { return nil }
        return object["message"]?.stringValue
    }
}

struct JSONRPCResponse: Sendable, Equatable {
    let id: JSONValue
    let result: JSONValue?
    let error: JSONValue?
}

struct MCPCallResult: Sendable, Equatable {
    let result: JSONValue?
    let error: JSONValue?
    var isError: Bool { error != nil }
}

// MARK: - Drafta tool schemas

/// Exact tool schemas for the bundled Drafta MCP server.
enum DraftaToolParams {
    nonisolated static func listNotebooks() -> JSONValue { .object([:]) }
    nonisolated static func listTags() -> JSONValue { .object([:]) }

    nonisolated static func searchNotes(query: String?, notebook: String?, tag: String?, limit: Int?) -> JSONValue {
        var object: [String: JSONValue] = [:]
        if let query, !query.isEmpty { object["query"] = .string(query) }
        if let notebook, !notebook.isEmpty { object["notebook"] = .string(notebook) }
        if let tag, !tag.isEmpty { object["tag"] = .string(tag) }
        if let limit { object["limit"] = .int(Int64(limit)) }
        return .object(object)
    }

    nonisolated static func readNote(note: String) -> JSONValue {
        .object(["note": .string(note)])
    }

    nonisolated static func createNote(title: String, content: String, notebook: String?, tags: [String]) -> JSONValue {
        var object: [String: JSONValue] = [
            "title": .string(title),
            "content": .string(content)
        ]
        if let notebook, !notebook.isEmpty { object["notebook"] = .string(notebook) }
        let cleaned = DraftaTag.normalize(tags)
        if !cleaned.isEmpty { object["tags"] = .array(cleaned.map { .string($0) }) }
        return .object(object)
    }

    nonisolated static func appendToNote(note: String, text: String) -> JSONValue {
        .object(["note": .string(note), "text": .string(text)])
    }

    /// `tools/call` envelope wrapping a tool name and its arguments.
    nonisolated static func toolsCall(name: String, arguments: JSONValue) -> JSONValue {
        .object(["name": .string(name), "arguments": arguments])
    }
}

// MARK: - Tag normalization

enum DraftaTag {
    /// Strips leading `#`, trims whitespace, drops empties and deduplicates
    /// preserving order. Nested paths such as `drafta/export` stay one tag.
    nonisolated static func normalize(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in tags {
            var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while tag.hasPrefix("#") { tag.removeFirst() }
            tag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seen.insert(tag).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    /// Splits free-form input on commas and newlines, then normalizes each token.
    nonisolated static func normalize(_ raw: String) -> [String] {
        let tokens = raw.split { $0 == "," || $0.isNewline }.map(String.init)
        return normalize(tokens)
    }
}

// MARK: - Result parsing

struct DraftaNote: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let notebook: String?
    let snippet: String
}

enum MCPResultParsing {
    /// Collects the `text` field of every `content` item of an MCP result.
    nonisolated static func contentTextList(_ result: JSONValue) -> [String] {
        guard case .object(let object) = result,
              case .array(let content)? = object["content"] else { return [] }
        return content.compactMap { item -> String? in
            guard case .object(let fields) = item else { return nil }
            return fields["text"]?.stringValue
        }
    }

    nonisolated static func joinedText(_ result: JSONValue) -> String {
        contentTextList(result).joined(separator: "\n")
    }

    /// Plain string list from a result; tolerates an embedded JSON array or a
    /// `notebooks`/`tags`/`notes` key, and otherwise uses each text line.
    nonisolated static func stringList(_ result: JSONValue) -> [String] {
        var output: [String] = []
        for text in contentTextList(result) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
               let decoded = try? JSONValue.decodeData(Data(trimmed.utf8)) {
                collectStrings(decoded, into: &output)
            } else {
                for line in trimmed.components(separatedBy: "\n") {
                    let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty && !value.hasPrefix("No ") { output.append(value) }
                }
            }
        }
        return output
    }

    /// The last separator precedes the ID. Titles can contain other dashes.
    static func entry(_ line: String) -> (id: String, title: String)? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let marker = text.first, "•◦▪‣-".contains(marker),
              let range = text.range(of: " — ", options: .backwards),
              let id = UUID(uuidString: String(text[range.upperBound...])) else { return nil }
        let title = text[..<range.lowerBound].dropFirst().trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (id.uuidString, title)
    }

    /// Parse one record per title. The indented tag, revision and body lines are metadata.
    nonisolated static func notes(_ result: JSONValue) -> [DraftaNote] {
        var output: [DraftaNote] = []
        for text in contentTextList(result) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
               let decoded = try? JSONValue.decodeData(Data(trimmed.utf8)) {
                collectNotes(decoded, into: &output)
            } else {
                for line in trimmed.components(separatedBy: "\n") {
                    let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let item = entry(value) {
                        output.append(DraftaNote(id: item.id, title: item.title, notebook: nil, snippet: ""))
                    }
                }
            }
        }
        return output
    }

    private nonisolated static func collectStrings(_ json: JSONValue, into output: inout [String]) {
        switch json {
        case .array(let items):
            for item in items { collectStrings(item, into: &output) }
        case .object(let object):
            for key in ["notebooks", "tags", "notes"] {
                if case .array(let items)? = object[key] { collectStrings(.array(items), into: &output) }
            }
            if let value = object["name"]?.stringValue { output.append(value) }
        case .string(let value):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { output.append(trimmed) }
        default: break
        }
    }

    private nonisolated static func collectNotes(_ json: JSONValue, into output: inout [DraftaNote]) {
        switch json {
        case .array(let items):
            for item in items { collectNotes(item, into: &output) }
        case .object(let object):
            guard let title = firstString(object["title"], object["name"], object["subject"]) else { return }
            let id = firstString(object["id"], object["uuid"], object["note"], object["title"], object["name"]) ?? title
            let snippet = firstString(object["snippet"], object["preview"], object["content"]) ?? ""
            output.append(DraftaNote(id: id, title: title, notebook: object["notebook"]?.stringValue, snippet: snippet))
        default: break
        }
    }

    private nonisolated static func firstString(_ values: JSONValue?...) -> String? {
        for value in values {
            if let string = value?.stringValue, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return string
            }
        }
        return nil
    }
}

// MARK: - Tool session

protocol DraftaToolSession: Sendable {
    func callTool(_ name: String, arguments: JSONValue) async throws -> JSONValue
    func close() async
}

/// Injectable factory so the model and tests never talk to a live process
/// unless `DraftaMCPTransport.live` is selected.
struct DraftaMCPTransport: Sendable {
    var connect: @Sendable () async throws -> any DraftaToolSession

    static let live = DraftaMCPTransport(connect: {
        try await DraftaMCPClient.launched()
    })
}

// MARK: - Stdio MCP client

/// Real newline-delimited stdio JSON-RPC 2.0 transport to the bundled
/// `drafta-mcp` process. Spawns one child, performs the MCP handshake and
/// correlates responses by request id.
actor DraftaMCPClient: DraftaToolSession {
    private let binaryURL: URL
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var readTask: Task<Void, Never>?
    private var nextID: Int64 = 0
    private var pending: [Int64: CheckedContinuation<MCPCallResult, any Error>] = [:]
    private var started = false
    private var terminated = false

    init(binaryURL: URL) {
        self.binaryURL = binaryURL
    }

    static func launched() async throws -> DraftaMCPClient {
        guard let url = Self.locateBinary() else { throw CaptureError.draftaUnavailable }
        let client = DraftaMCPClient(binaryURL: url)
        do { try await client.connect(); return client }
        catch { await client.close(); throw error }
    }

    // MARK: Discovery

    /// Finds `drafta-mcp` without hardcoding a user-specific path, degrading
    /// to `nil` when Drafta is not installed.
    nonisolated static func locateBinary(fileManager: FileManager = .default) -> URL? {
        var candidates: [URL] = []

        let bundleIDs = [
            "rostislav.egorov.Drafta",
            "com.craftzman.Drafta",
            "com.craftzman.drafta",
            "com.drafta.app"
        ]
        for bundleID in bundleIDs {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                candidates.append(appURL.appendingPathComponent("Contents/Helpers/drafta-mcp"))
            }
        }

        candidates.append(URL(fileURLWithPath: "/Applications/Drafta.app/Contents/Helpers/drafta-mcp"))

        let home = fileManager.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent("Applications/Drafta.app/Contents/Helpers/drafta-mcp"))
        candidates.append(home.appendingPathComponent("bin/drafta-mcp"))

        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for directory in path.split(separator: ":") where !directory.isEmpty {
                candidates.append(URL(fileURLWithPath: String(directory)).appendingPathComponent("drafta-mcp"))
            }
        }

        for candidate in candidates {
            let path = candidate.standardizedFileURL.path
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                  !isDirectory.boolValue,
                  fileManager.isExecutableFile(atPath: path) else { continue }
            return candidate.standardizedFileURL
        }
        return nil
    }

    // MARK: Lifecycle

    func connect() async throws {
        guard !started else { return }

        let child = Process()
        child.executableURL = binaryURL
        child.arguments = []
        let stdin = Pipe()
        let stdout = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        environment["LANG"] = "en_US.UTF-8"
        child.environment = environment
        try child.run()

        process = child
        stdinHandle = stdin.fileHandleForWriting
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        started = true

        let bytes = stdout.fileHandleForReading.bytes
        readTask = Task { [weak self] in
            do {
                for try await line in bytes.lines {
                    guard let self else { return }
                    if let data = line.data(using: .utf8) {
                        await self.dispatch(data)
                    }
                }
                await self?.handleEOF()
            } catch {
                await self?.handleEOF()
            }
        }

        let initializeParams: JSONValue = .object([
            "protocolVersion": .string(MCPCodec.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Notch"), "version": .string("1.0")])
        ])
        let response = try await request("initialize", params: initializeParams, timeout: .seconds(5))
        if response.isError {
            throw CaptureError.handshakeFailed
        }
        try await send(notification: "notifications/initialized", params: nil)
    }

    func close() async {
        terminated = true
        readTask?.cancel()
        readTask = nil
        try? stdinHandle?.close()
        if let process, process.isRunning { process.terminate() }
        process = nil
        stdinHandle = nil
        let continuations = pending
        pending.removeAll()
        for continuation in continuations.values {
            continuation.resume(throwing: CaptureError.connectionClosed)
        }
    }

    // MARK: Tool call

    func callTool(_ name: String, arguments: JSONValue) async throws -> JSONValue {
        let response = try await request("tools/call", params: DraftaToolParams.toolsCall(name: name, arguments: arguments), timeout: .seconds(10))
        if response.isError {
            throw CaptureError.handshakeFailed
        }
        guard let result = response.result else { throw CaptureError.connectionClosed }
        if case let .object(fields) = result, fields["isError"] == .bool(true) { throw CaptureError.toolFailed }
        return result
    }

    // MARK: Transport

    private func request(_ method: String, params: JSONValue, timeout: Duration) async throws -> MCPCallResult {
        guard started, !terminated else { throw CaptureError.connectionClosed }
        let id = nextID
        nextID += 1
        let data = try MCPCodec.request(id: id, method: method, params: params).encodeData()
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do { try await self.write(data) }
                catch { self.fail(id, error: error); return }
                try? await Task.sleep(for: timeout)
                self.fail(id, error: CaptureError.timeout)
            }
        }
    }

    private func fail(_ id: Int64, error: Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func write(_ data: Data) async throws {
        guard let stdin = stdinHandle else { throw CaptureError.connectionClosed }
        var line = data
        line.append(0x0A)
        try stdin.write(contentsOf: line)
    }

    private func send(notification method: String, params: JSONValue?) async throws {
        guard started, !terminated else { return }
        let data = try MCPCodec.notification(method: method, params: params).encodeData()
        try await write(data)
    }

    private func dispatch(_ data: Data) {
        guard let message = try? JSONValue.decodeData(data) else { return }
        guard let response = MCPCodec.parse(message) else { return }
        guard case .int(let id) = response.id else { return }
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(returning: MCPCallResult(result: response.result, error: response.error))
    }

    private func handleEOF() {
        terminated = true
        let continuations = pending
        pending.removeAll()
        for continuation in continuations.values {
            continuation.resume(throwing: CaptureError.connectionClosed)
        }
    }
}
