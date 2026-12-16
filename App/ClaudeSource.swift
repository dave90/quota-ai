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

    struct UsageResponse: Decodable {
        let result: String
        let isError: Bool
        let numTurns: Int

        private enum CodingKeys: String, CodingKey {
            case result
            case isError = "is_error"
            case numTurns = "num_turns"
        }

        func normalized(at date: Date) throws -> [QuotaWindow] {
            guard !isError, numTurns == 0 else { throw LocalToolError.malformedResponse }
            let lines = result.split(whereSeparator: \.isNewline)
            let windows = [
                ("five_hour", "5-hour", "Current session: "),
                ("seven_day", "Weekly", "Current week (all models): "),
                ("seven_day", "Weekly", "Current week: ")
            ].compactMap { id, label, prefix -> QuotaWindow? in
                guard let line = lines.first(where: { $0.hasPrefix(prefix) }) else { return nil }
                let fields = line.dropFirst(prefix.count).split(separator: "·").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                let suffix = "% used"
                guard let usage = fields.first, usage.hasSuffix(suffix) else { return nil }
                let used = Double(usage.dropLast(suffix.count))
                let reset = fields.first(where: { $0.hasPrefix("resets ") })
                    .flatMap { Self.resetDate($0, near: date) }
                return QuotaWindow.normalize(id: id, label: label, used: used, reset: reset?.timeIntervalSince1970)
            }
            guard !windows.isEmpty, Set(windows.map(\.id)).count == windows.count else {
                throw LocalToolError.malformedResponse
            }
            return windows
        }

        private static func resetDate(_ text: String, near date: Date) -> Date? {
            guard text.hasSuffix(")"), let zoneStart = text.lastIndex(of: "(") else { return nil }
            let zoneName = text[text.index(after: zoneStart)..<text.index(before: text.endIndex)]
            guard let zone = TimeZone(identifier: String(zoneName)) else { return nil }
            let value = text.dropFirst("resets ".count)[..<zoneStart].trimmingCharacters(in: .whitespaces)
            let parts = value.components(separatedBy: " at ")
            guard parts.count == 2 else { return nil }
            let time = parts[1].replacingOccurrences(of: " ", with: "")

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let year = calendar.component(.year, from: date)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = zone
            formatter.dateFormat = time.contains(":") ? "yyyy MMM d h:mma" : "yyyy MMM d ha"
            return (year - 1...year + 1).compactMap { formatter.date(from: "\($0) \(parts[0]) \(time)") }
                .min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
        }
    }

    private struct Auth: Decodable {
        var loggedIn: Bool
        var email: String?
        var orgId: String?
        var organizationId: String?
        var authMethod: String?
        var apiProvider: String?

        var owner: String? {
            accountFingerprint([email, orgId ?? organizationId])
        }

        var hasSubscription: Bool {
            authMethod == "claude.ai" && (apiProvider ?? "firstParty") == "firstParty"
        }
    }

    struct Cache: Codable {
        let owner: String
        let observedAt: Date
        let windows: [QuotaWindow]
        private let capturedAt: Date?
        private let statusLineWindows: [QuotaWindow]?
        private let hasLiveReading: Bool?

        static func observation(
            _ windows: [QuotaWindow], owner: String, date: Date, previous: Self?, isLive: Bool = false
        ) -> Self? {
            guard !windows.isEmpty else { return nil }
            if let previous, date <= (isLive ? previous.observedAt : previous.capturedAt ?? previous.observedAt) {
                return nil
            }
            guard let previous, previous.owner == owner else {
                return Self(owner: owner, observedAt: date, windows: windows, capturedAt: date,
                            statusLineWindows: isLive ? [] : windows, hasLiveReading: isLive)
            }
            let priorStatusLine = previous.statusLineWindows ?? previous.windows
            let capturedAt = max(date, previous.capturedAt ?? previous.observedAt)
            let windowIDs = ["five_hour", "seven_day"]
            let preserveLiveWindows = !isLive && previous.hasLiveReading == true
            let merged = windowIDs.compactMap { id -> QuotaWindow? in
                let saved = previous.windows.first { $0.id == id }
                let pending = saved.flatMap { $0.isAwaitingReset(at: date) ? $0 : nil }
                guard let incoming = windows.first(where: { $0.id == id }) else {
                    return preserveLiveWindows ? saved : pending
                }
                if !isLive, let saved {
                    if incoming == priorStatusLine.first(where: { $0.id == id }) { return saved }
                    if let savedReset = saved.resetsAt {
                        if let incomingReset = incoming.resetsAt, incomingReset < savedReset { return saved }
                        if preserveLiveWindows && incoming.resetsAt == nil { return saved }
                    }
                }
                // A repeated percentage without a reset time does not confirm a new allowance.
                if incoming.resetsAt == nil, let pending, pending.remaining == incoming.remaining { return pending }
                return incoming
            }
            let statusLineWindows = isLive ? priorStatusLine : windowIDs.compactMap { id in
                if let incoming = windows.first(where: { $0.id == id }), merged.contains(incoming) { return incoming }
                return priorStatusLine.first { $0.id == id }
            }
            let observedAt = !isLive && merged == previous.windows ? previous.observedAt : date
            return Self(owner: owner, observedAt: observedAt, windows: merged, capturedAt: capturedAt,
                        statusLineWindows: statusLineWindows, hasLiveReading: isLive || preserveLiveWindows)
        }
    }

    private static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Quota AI", isDirectory: true)
    static func refresh(trigger: RefreshTrigger = .automatic, executable: URL? = LocalTool.executable("claude"),
                        cacheDirectory: URL = directory) -> RefreshResult {
        guard let executable else { return .failed(.missingTool) }
        do {
            let auth = try authStatus(executable, timeout: 5)
            guard auth.loggedIn else { return .signIn }
            guard let owner = auth.owner else { return .awaitingReading(owner: nil) }
            guard trigger == .manual else { return cachedReading(owner: owner, in: cacheDirectory) }
            guard auth.hasSubscription else {
                return cachedReading(owner: owner, in: cacheDirectory, after: .subscriptionRequired)
            }

            let usage = Result { try readUsage(executable) }
            let current = try authStatus(executable, timeout: 5)
            guard current.loggedIn else { return .signIn }
            guard current.owner == owner else { return .awaitingReading(owner: current.owner) }
            guard current.hasSubscription else {
                return cachedReading(owner: owner, in: cacheDirectory, after: .subscriptionRequired)
            }
            do {
                let (windows, observedAt) = try usage.get()
                let cache = try save(windows, owner: owner, at: observedAt, in: cacheDirectory, isLive: true)
                return .reading(cache.windows, cache.observedAt, owner: owner)
            } catch {
                return cachedReading(owner: owner, in: cacheDirectory, after: ProviderRefreshLog.Failure(error))
            }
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
            _ = try save(windows, owner: owner, at: date, in: directory, isLive: false)
        } catch {
            // The status-line command is silent and leaves the previous observation intact.
        }
    }

    private static func cachedReading(owner: String, in directory: URL,
                                      after failure: ProviderRefreshLog.Failure? = nil) -> RefreshResult {
        guard let cache = readCache(in: directory), cache.owner == owner else {
            if let failure { return .failed(failure, owner: owner) }
            return .awaitingReading(owner: owner)
        }
        let origin = failure.map(RefreshResult.Origin.fallback) ?? .cached
        return .reading(cache.windows, cache.observedAt, owner: owner, origin: origin)
    }

    private static func readUsage(_ executable: URL) throws -> ([QuotaWindow], Date) {
        let working = FileManager.default.temporaryDirectory.appendingPathComponent("quota-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: working) }

        let tool = try LocalTool(executable: executable, arguments: [
            "-p", "/usage", "--output-format", "json", "--no-session-persistence", "--max-turns", "1",
            "--tools", "", "--setting-sources", "", "--no-chrome", "--strict-mcp-config",
            "--mcp-config", #"{"mcpServers":{}}"#
        ], timeout: 15, currentDirectory: working, environmentOverrides: [
            "TZ": "UTC", "LC_ALL": "en_US.UTF-8", "LANG": "en_US.UTF-8"
        ])
        let response = try JSONDecoder().decode(UsageResponse.self, from: tool.readToEnd())
        let date = Date.now
        return (try response.normalized(at: date), date)
    }

    private static func save(_ windows: [QuotaWindow], owner: String, at date: Date,
                             in directory: URL, isLive: Bool) throws -> Cache {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let lock = open(directory.appendingPathComponent("claude-quota.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        let previous = readCache(in: directory)
        guard let cache = Cache.observation(windows, owner: owner, date: date, previous: previous, isLive: isLive) else {
            guard let previous, previous.owner == owner else { throw LocalToolError.malformedResponse }
            return previous
        }
        try JSONEncoder().encode(cache).write(to: directory.appendingPathComponent("claude-quota.json"), options: .atomic)
        return cache
    }

    private static func authStatus(_ executable: URL, timeout: TimeInterval) throws -> Auth {
        let tool = try LocalTool(executable: executable, arguments: ["auth", "status", "--json"], timeout: timeout)
        return try JSONDecoder().decode(Auth.self, from: tool.readToEnd())
    }

    private static func readCache(in directory: URL) -> Cache? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("claude-quota.json")) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }
}
