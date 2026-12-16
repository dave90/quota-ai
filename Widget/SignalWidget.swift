import SwiftUI
import WidgetKit

struct SignalEntry: TimelineEntry {
    let date: Date
    let snapshot: Result<QuotaSnapshot, SnapshotReadError>
}

struct SignalTimeline: TimelineProvider {
    func placeholder(in context: Context) -> SignalEntry {
        let now = Date.now
        return SignalEntry(date: now, snapshot: .success(SampleQuota.current.snapshot(at: now)))
    }

    func getSnapshot(in context: Context, completion: @escaping (SignalEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SignalEntry>) -> Void) {
        let first = entry(at: .now)
        let nextCheck = first.date.addingTimeInterval(30 * 60)
        let changes = (try? first.snapshot.get())?.displayChanges(after: first.date) ?? []
        let entries = [first] + changes.map { SignalEntry(date: $0, snapshot: first.snapshot) }
        completion(Timeline(entries: entries, policy: .after(nextCheck)))
    }

    private func entry(at date: Date) -> SignalEntry {
        SignalEntry(date: date, snapshot: SnapshotStore.appGroup.read())
    }
}

struct SignalWidgetView: View {
    let entry: SignalEntry

    var body: some View {
        Group {
            switch entry.snapshot {
            case .success(let snapshot):
                ViewThatFits(in: .vertical) {
                    sections(snapshot, maxWindows: snapshot.providers.map(\.windows.count).max() ?? 0)
                        .fixedSize(horizontal: false, vertical: true)
                    sections(snapshot, maxWindows: 3).fixedSize(horizontal: false, vertical: true)
                    sections(snapshot, maxWindows: 2).fixedSize(horizontal: false, vertical: true)
                    sections(snapshot, maxWindows: 1).fixedSize(horizontal: false, vertical: true)
                    sections(snapshot, maxWindows: 0)
                }
            case .failure(let error):
                VStack(alignment: .leading, spacing: 5) {
                    Text("Quota AI").font(.headline)
                    Text(error.message).font(.subheadline).foregroundStyle(SignalColors.low)
                    Text(error == .appGroupUnavailable
                         ? "Enable App Group sharing in the Quota AI build."
                         : "Open Quota AI in the menu bar and refresh.")
                        .font(.caption).foregroundStyle(SignalColors.muted)
                    HStack(spacing: 12) {
                        ForEach(QuotaProvider.allCases) { provider in
                            Link("\(provider.name) usage", destination: provider.dashboard)
                                .foregroundStyle(SignalColors.tint(for: provider))
                        }
                    }
                    .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(SignalColors.ink)
        .containerBackground(for: .widget) { SignalColors.paper }
    }

    private func sections(_ snapshot: QuotaSnapshot, maxWindows: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(snapshot.orderedReadings) { reading in
                let remaining = reading.windows.count - maxWindows
                VStack(alignment: .leading, spacing: 2) {
                    SignalProviderHeader(reading: reading, date: entry.date, compact: true)
                    ForEach(reading.windows.prefix(maxWindows)) { window in
                        SignalQuotaRow(provider: reading.provider, window: window, date: entry.date, compact: true)
                    }
                    if remaining > 0 {
                        Text("+\(remaining) more in menu bar")
                            .font(.system(size: 9)).foregroundStyle(SignalColors.muted)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@main
struct SignalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuotaSnapshot.widgetKind, provider: SignalTimeline()) { entry in
            SignalWidgetView(entry: entry)
        }
        .configurationDisplayName("Quota AI")
        .description("OpenAI and Claude subscription allowances, reset times, and usage links.")
        .supportedFamilies([.systemMedium])
    }
}

struct SignalWidgetPreviews: PreviewProvider {
    static var previews: some View {
        ForEach(SampleQuota.allCases) { sample in
            let now = Date.now
            SignalWidgetView(entry: SignalEntry(date: now, snapshot: .success(sample.snapshot(at: now))))
                .previewContext(WidgetPreviewContext(family: .systemMedium))
                .previewDisplayName(sample.rawValue)
        }
    }
}
