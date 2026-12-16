import Darwin
import Foundation

struct ProviderRefreshLog {
    enum Failure: String {
        case missingTool, timedOut, invalidResponse, unavailable
    }

    enum Outcome: Equatable {
        case fetched(Int), cached(Int), noWindows, signIn, noClaudeCapture, unidentifiedClaudeAccount, accountChanged
        case failed(Failure)

        var message: String {
            switch self {
            case .fetched(let count): "Fetched \(count) \(count == 1 ? "window" : "windows")"
            case .cached(let count): "Read \(count) cached \(count == 1 ? "window" : "windows")"
            case .noWindows: "No usable quota windows"
            case .signIn: "Subscription sign-in needed"
            case .noClaudeCapture: "No status-line capture for this account"
            case .unidentifiedClaudeAccount: "Could not identify the Claude account"
            case .accountChanged: "Account changed during refresh"
            case .failed(.missingTool): "Provider CLI missing"
            case .failed(.timedOut): "Provider timed out"
            case .failed(.invalidResponse): "Provider response unreadable"
            case .failed(.unavailable): "Provider request failed"
            }
        }
    }

    enum Sharing: String {
        case shared = "snapshot shared"
        case unavailable = "App Group unavailable"
        case failed = "snapshot write failed"
    }

    let location: URL

    static let local = Self(location: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Quota AI/refresh.log"))

    func append(_ outcome: Outcome, for reading: ProviderReading, sharing: Sharing, at date: Date = .now) throws {
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = open(location.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        guard flock(descriptor, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        let line = "\(date.ISO8601Format()) | \(reading.provider.name) | \(outcome.message) | "
            + "status=\(reading.status.rawValue) | available_windows=\(reading.windows.count) | \(sharing.rawValue)\n"
        try file.write(contentsOf: Data(line.utf8))
    }
}
