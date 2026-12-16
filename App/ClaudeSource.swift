import Darwin
import Foundation

enum ClaudeSource {
    struct StatusLine: Decodable {
        struct Window: Decodable {
            var used_percentage: Double?
            var resets_at: Double?
        }

        struct Limits: Decodable {
            var five_hour: Window?
            var seven_day: Window?
        }

        var rate_limits: Limits?

        func normalized() -> [QuotaWindow] {
            let candidates = [
                ("five_hour", "5-hour", rate_limits?.five_hour),
                ("seven_day", "Weekly", rate_limits?.seven_day)
            ]
            return candidates.compactMap { id, label, value in
                QuotaWindow.normalize(id: id, label: label, used: value?.used_percentage, reset: value?.resets_at)
            }
        }
    }

    private struct Auth: Decodable {
        var loggedIn: Bool
        var email: String?
        var orgId: String?
        var organizationId: String?

        var owner: String? {
            accountFingerprint([email, orgId ?? organizationId])
        }
    }

    struct Cache: Codable {
        let owner: String
        let observedAt: Date
        let windows: [QuotaWindow]
        private let capturedAt: Date?

        static func observation(
            _ windows: [QuotaWindow], owner: String, date: Date, previous: Self?
        ) -> Self? {
            guard !windows.isEmpty else { return nil }
            if let previous, date <= (previous.capturedAt ?? previous.observedAt) { return nil }
            guard let previous, previous.owner == owner else {
                return Self(owner: owner, observedAt: date, windows: windows, capturedAt: date)
            }
            let merged = ["five_hour", "seven_day"].compactMap { id in
                let pending = previous.windows.first { $0.id == id && $0.isAwaitingReset(at: date) }
                guard let incoming = windows.first(where: { $0.id == id }) else { return pending }
                // A repeated percentage without a reset time does not confirm a new allowance.
                if incoming.resetsAt == nil, let pending, pending.remaining == incoming.remaining { return pending }
                return incoming
            }
            let observedAt = merged == previous.windows ? previous.observedAt : date
            return Self(owner: owner, observedAt: observedAt, windows: merged, capturedAt: date)
        }
    }

    private static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Quota AI", isDirectory: true)
    private static var cacheURL: URL { directory.appendingPathComponent("claude-quota.json") }

    static func refresh() -> RefreshResult {
        guard let executable = LocalTool.executable("claude") else { return .failed(.missingTool) }
        do {
            let auth = try authStatus(executable, timeout: 5)
            guard auth.loggedIn else { return .signIn }
            guard let owner = auth.owner, let cache = readCache(), cache.owner == owner else {
                return .awaitingReading(owner: auth.owner)
            }
            return .reading(cache.windows, cache.observedAt, owner: owner)
        } catch {
            return .failed(ProviderRefreshLog.Failure(error))
        }
    }

    static func captureStatusLine() {
        let date = Date()
        guard let data = try? FileHandle.standardInput.readToEnd(), data.count <= 1_048_576,
              let payload = try? JSONDecoder().decode(StatusLine.self, from: data) else { return }
        let windows = payload.normalized()
        guard !windows.isEmpty, let executable = LocalTool.executable("claude"),
              let auth = try? authStatus(executable, timeout: 2),
              auth.loggedIn, let owner = auth.owner else { return }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let lock = open(directory.appendingPathComponent("claude-quota.lock").path, O_CREAT | O_RDWR, 0o600)
            guard lock >= 0 else { return }
            defer { close(lock) }
            guard flock(lock, LOCK_EX) == 0 else { return }
            guard let observation = Cache.observation(windows, owner: owner, date: date, previous: readCache()) else {
                return
            }
            try JSONEncoder().encode(observation).write(to: cacheURL, options: .atomic)
        } catch {
            // The status-line command is silent and leaves the previous observation intact.
        }
    }

    private static func authStatus(_ executable: URL, timeout: TimeInterval) throws -> Auth {
        let tool = try LocalTool(executable: executable, arguments: ["auth", "status", "--json"], timeout: timeout)
        return try JSONDecoder().decode(Auth.self, from: tool.readToEnd())
    }

    private static func readCache() -> Cache? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }
}
