import AppIntents
import Foundation

struct SignalWidgetPage {
    static let windowsPerProvider = 2

    let index: Int
    let count: Int

    init(snapshot: QuotaSnapshot, index: Int) {
        count = snapshot.orderedReadings.map { Self.pageCount(for: $0.windows.count) }.max() ?? 1
        self.index = min(max(index, 0), count - 1)
    }

    func windows(for reading: ProviderReading) -> ArraySlice<QuotaWindow> {
        let providerPage = min(index, Self.pageCount(for: reading.windows.count) - 1)
        return reading.windows.dropFirst(providerPage * Self.windowsPerProvider).prefix(Self.windowsPerProvider)
    }

    private static func pageCount(for windowCount: Int) -> Int {
        max(0, windowCount - 1) / windowsPerProvider + 1
    }
}

enum SignalWidgetPageSelection {
    private static var location: URL? {
        SnapshotStore.appGroup.location?.deletingLastPathComponent().appendingPathComponent("widget-page")
    }

    static func read() -> Int {
        guard let location, let stored = try? String(contentsOf: location, encoding: .utf8) else { return 0 }
        return Int(stored) ?? 0
    }

    static func write(_ index: Int) throws {
        guard let location else { throw SnapshotReadError.appGroupUnavailable }
        try Data(String(index).utf8).write(to: location, options: .atomic)
    }
}

struct SetSignalWidgetPage: AppIntent {
    static let title: LocalizedStringResource = "Change quota widget page"
    static let isDiscoverable = false

    @Parameter(title: "Page Index") var index: Int

    init() {}

    init(index: Int) {
        self.index = index
    }

    func perform() async throws -> some IntentResult {
        try SignalWidgetPageSelection.write(index)
        return .result()
    }
}
