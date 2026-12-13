import Foundation
import Darwin

/// Run a single owned CLI without inheriting the caller's active Orca session.
enum ChildCommand {
    static func run(_ path: String, arguments: [String], input: Data? = nil, timeout: Double = 12) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try execute(path, arguments, input, timeout) })
            }
        }
    }

    private static func execute(_ path: String, _ arguments: [String], _ input: Data?, _ timeout: Double) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ORCA_") }
        let output = Pipe()
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading.fileDescriptor
        let writer = stdin.fileHandleForWriting.fileDescriptor
        guard fcntl(reader, F_SETFL, O_NONBLOCK) == 0,
              fcntl(writer, F_SETFL, O_NONBLOCK) == 0,
              fcntl(writer, F_SETNOSIGPIPE, 1) == 0 else { throw AgentError.unavailable }
        do { try process.run() } catch { throw AgentError.unavailable }
        defer {
            try? stdin.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.3
                while process.isRunning && ProcessInfo.processInfo.systemUptime < grace { usleep(10_000) }
                if process.isRunning && process.processIdentifier > 1 { kill(process.processIdentifier, SIGKILL) }
            }
            process.waitUntilExit()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var offset = 0
        var closed = input == nil
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let input, !closed {
                if offset < input.count {
                    let sent = input.withUnsafeBytes { bytes in
                        Darwin.write(writer, bytes.baseAddress?.advanced(by: offset), input.count - offset)
                    }
                    if sent > 0 { offset += sent }
                    if sent < 0 && errno != EAGAIN && errno != EINTR { throw AgentError.unavailable }
                }
                if offset == input.count { try stdin.fileHandleForWriting.close(); closed = true }
            }
            let count = Darwin.read(reader, &buffer, buffer.count)
            if count > 0 {
                guard result.count + count <= 8_388_608 else { throw AgentError.invalid }
                result.append(contentsOf: buffer.prefix(count))
                continue
            }
            if count < 0 && errno != EAGAIN && errno != EINTR { throw AgentError.unavailable }
            if count == 0 && !process.isRunning {
                guard process.terminationStatus == 0, !result.isEmpty else { throw AgentError.unavailable }
                return result
            }
            usleep(10_000)
        }
        throw AgentError.unavailable
    }
}
