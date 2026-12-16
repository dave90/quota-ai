import Darwin
import Foundation

enum LocalToolError: Error {
    case timedOut, malformedResponse
}

extension ProviderRefreshLog.Failure {
    init(_ error: Error) {
        switch error {
        case LocalToolError.timedOut: self = .timedOut
        case LocalToolError.malformedResponse, is DecodingError: self = .invalidResponse
        default: self = .unavailable
        }
    }
}

final class LocalTool {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let deadline: TimeInterval
    private var pending = Data()

    static func executable(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directories = [
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"
        ] + (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }

        return directories.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    init(executable: URL, arguments: [String], timeout: TimeInterval,
         currentDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
         environmentOverrides: [String: String] = [:]) throws {
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin",
                               "/usr/local/bin", "/usr/bin", "/bin", environment["PATH"] ?? ""]
            .joined(separator: ":")
        process.environment = environment.merging(environmentOverrides) { _, override in override }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    func send(_ message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        try input.fileHandleForWriting.write(contentsOf: data + Data([10]))
    }

    func readLine() throws -> Data {
        while true {
            if let newline = pending.firstIndex(of: 10) {
                let line = Data(pending[..<newline])
                pending.removeSubrange(...newline)
                return line
            }
            guard let chunk = try readChunk() else { throw LocalToolError.malformedResponse }
            pending.append(chunk)
            guard pending.count <= 1_048_576 else { throw LocalToolError.malformedResponse }
        }
    }

    func readToEnd() throws -> Data {
        try input.fileHandleForWriting.close()
        var result = Data()
        while let chunk = try readChunk() {
            result.append(chunk)
            guard result.count <= 1_048_576 else { throw LocalToolError.malformedResponse }
        }
        return result
    }

    private func readChunk() throws -> Data? {
        let descriptor = output.fileHandleForReading.fileDescriptor
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw LocalToolError.timedOut }

            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let result = poll(&ready, 1, Int32((remaining * 1_000).rounded(.up)))
            if result == 0 { throw LocalToolError.timedOut }
            if result < 0, errno == EINTR { continue }
            guard result > 0 else { throw LocalToolError.malformedResponse }

            var buffer = [UInt8](repeating: 0, count: 8_192)
            let size = Darwin.read(descriptor, &buffer, buffer.count)
            if size < 0, errno == EINTR { continue }
            guard size >= 0 else { throw LocalToolError.malformedResponse }
            return size == 0 ? nil : Data(buffer.prefix(size))
        }
    }
}
