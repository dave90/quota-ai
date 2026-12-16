import Foundation

enum QuotaProvider: String, CaseIterable, Codable, Identifiable {
    case openAI = "openai"
    case claude

    var id: String { rawValue }
    var name: String { self == .openAI ? "OpenAI" : "Claude" }
    var tool: String { self == .openAI ? "Codex" : "Claude Code" }
    var dashboard: URL {
        switch self {
        case .openAI: URL(string: "https://chatgpt.com/settings/usage?tab=overview")!
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        }
    }

    private static let widgetUsageScheme =
        Bundle.main.object(forInfoDictionaryKey: "QuotaUsageScheme") as? String ?? "com.dave90.quota-ai.usage"

    var widgetUsageURL: URL { URL(string: "\(Self.widgetUsageScheme)://usage/\(rawValue)")! }

    init?(widgetUsageURL: URL) {
        guard let provider = Self.allCases.first(where: { $0.widgetUsageURL == widgetUsageURL }) else { return nil }
        self = provider
    }
}

struct QuotaWindow: Codable, Equatable, Identifiable {
    let id: String
    let label: String
    let bucketLabel: String?
    let remaining: Double
    let resetsAt: Date?

    var displayLabel: String {
        bucketLabel.map { "\($0) · \(label)" } ?? label
    }

    var percentText: String {
        remaining.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    func isAwaitingReset(at date: Date) -> Bool {
        resetsAt.map { $0 <= date } ?? false
    }

    static func normalize(
        id: String, label: String, bucketLabel: String? = nil, used: Double?, reset: Double?
    ) -> Self? {
        guard let used, (0...100).contains(used) else { return nil }
        let date = reset.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        return Self(id: id, label: label, bucketLabel: bucketLabel, remaining: 100 - used, resetsAt: date)
    }
}

enum QuotaStatus: String, Codable {
    case unavailable, missingTool, signIn, awaitingReading, current, stale
}

struct ProviderReading: Codable, Equatable, Identifiable {
    let provider: QuotaProvider
    var status: QuotaStatus
    var checkedAt: Date?
    var windows: [QuotaWindow] = []

    var id: QuotaProvider { provider }
    var staleAt: Date? { checkedAt?.addingTimeInterval(30 * 60) }

    func status(at date: Date) -> QuotaStatus {
        if status == .current, let staleAt, staleAt <= date { return .stale }
        return status
    }

    func statusText(at date: Date) -> String {
        switch status(at: date) {
        case .unavailable: "Reading unavailable"
        case .missingTool: "Install \(provider.tool)"
        case .signIn: "Sign in to \(provider.tool)"
        case .awaitingReading: provider == .claude ? "Awaiting Claude Code status line" : "No quota windows reported"
        case .current: "Checked"
        case .stale: "Stale · checked"
        }
    }
}

struct QuotaSnapshot: Codable, Equatable {
    static let version = 1
    static let widgetKind = "SignalQuota"

    var schemaVersion = Self.version
    var writtenAt: Date
    var providers: [ProviderReading]

    func reading(for provider: QuotaProvider) -> ProviderReading {
        providers.first { $0.provider == provider } ?? ProviderReading(provider: provider, status: .unavailable)
    }

    var orderedReadings: [ProviderReading] { QuotaProvider.allCases.map(reading(for:)) }

    func displayChanges(after date: Date) -> [Date] {
        let transitions = providers.flatMap { reading in
            reading.windows.compactMap(\.resetsAt) + [reading.staleAt].compactMap { $0 }
        }
        return Set(transitions.filter { $0 > date }).sorted()
    }
}

enum SnapshotReadError: Error, Equatable {
    case appGroupUnavailable, noSnapshot, unreadable, unsupportedVersion

    var message: String {
        switch self {
        case .appGroupUnavailable: "App Group sharing unavailable"
        case .noSnapshot: "No shared snapshot yet"
        case .unreadable: "Shared snapshot unreadable"
        case .unsupportedVersion: "Shared snapshot version unsupported"
        }
    }
}

struct SnapshotStore {
    let location: URL?

    static var appGroup: Self {
        let group = Bundle.main.object(forInfoDictionaryKey: "QuotaAppGroup") as? String
        let container = group.flatMap { identifier in
            identifier.isEmpty ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
        return Self(location: container?.appendingPathComponent("quota-snapshot.json"))
    }

    func read() -> Result<QuotaSnapshot, SnapshotReadError> {
        guard let location else { return .failure(.appGroupUnavailable) }
        do {
            let data = try Data(contentsOf: location)
            let snapshot = try JSONDecoder().decode(QuotaSnapshot.self, from: data)
            guard snapshot.schemaVersion == QuotaSnapshot.version else { return .failure(.unsupportedVersion) }
            return .success(snapshot)
        } catch CocoaError.fileReadNoSuchFile {
            return .failure(.noSnapshot)
        } catch {
            return .failure(.unreadable)
        }
    }

    func write(_ snapshot: QuotaSnapshot) throws {
        guard let location else { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(snapshot).write(to: location, options: .atomic)
    }
}
