import SwiftUI
import WidgetKit

struct SignalEntry: TimelineEntry {
    let date: Date
    let snapshot: Result<QuotaSnapshot, SnapshotReadError>
    var pageIndex = 0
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
        let entries = [first] + changes.map { SignalEntry(date: $0, snapshot: first.snapshot, pageIndex: first.pageIndex) }
        completion(Timeline(entries: entries, policy: .after(nextCheck)))
    }

    private func entry(at date: Date) -> SignalEntry {
        SignalEntry(date: date, snapshot: SnapshotStore.appGroup.read(), pageIndex: SignalWidgetPageSelection.read())
    }
}

struct SignalWidgetView: View {
    let entry: SignalEntry

    var body: some View {
        Group {
            switch entry.snapshot {
            case .success(let snapshot):
                sections(snapshot, page: SignalWidgetPage(snapshot: snapshot, index: entry.pageIndex))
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
                            Link("\(provider.name) usage", destination: provider.widgetUsageURL)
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

    private func sections(_ snapshot: QuotaSnapshot, page: SignalWidgetPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(snapshot.orderedReadings) { reading in
                VStack(alignment: .leading, spacing: 2) {
                    SignalProviderHeader(reading: reading, date: entry.date, compact: true,
                                         usageURL: reading.provider.widgetUsageURL)
                    ForEach(page.windows(for: reading)) { window in
                        SignalQuotaRow(provider: reading.provider, window: window, date: entry.date, compact: true)
                    }
                }
            }
            if page.count > 1 {
                Spacer(minLength: 0)
                pagination(page)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: page.count > 1 ? .infinity : nil, alignment: .leading)
    }

    private func pagination(_ page: SignalWidgetPage) -> some View {
        HStack(spacing: 5) {
            Spacer(minLength: 0)
            pageButton("Previous quota page", icon: "chevron.left", index: page.index - 1, enabled: page.index > 0)
            Text("\(page.index + 1) / \(page.count)")
                .monospacedDigit()
                .accessibilityLabel("Page \(page.index + 1) of \(page.count)")
            pageButton("Next quota page", icon: "chevron.right", index: page.index + 1, enabled: page.index + 1 < page.count)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(SignalColors.muted)
    }

    private func pageButton(_ label: LocalizedStringKey, icon: String, index: Int, enabled: Bool) -> some View {
        Button(intent: SetSignalWidgetPage(index: index)) {
            Image(systemName: icon).frame(width: 22, height: 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
    }
}

@main
struct SignalWidget: Widget {
    var body: some WidgetConfiguration {
        let group = Bundle.main.object(forInfoDictionaryKey: "QuotaAppGroup") as? String
        return StaticConfiguration(kind: QuotaSnapshot.widgetKind, provider: SignalTimeline()) { entry in
            SignalWidgetView(entry: entry)
        }
        .configurationDisplayName(group?.isEmpty == false ? "Quota AI" : "Quota AI Preview")
        .description("OpenAI and Claude subscription allowances, reset times, and usage links.")
        .supportedFamilies([.systemMedium])
    }
}

struct SignalWidgetPreviews: PreviewProvider {
    static var previews: some View {
        ForEach(SampleQuota.allCases) { sample in
            let now = Date.now
            let snapshot = sample.snapshot(at: now)
            let count = SignalWidgetPage(snapshot: snapshot, index: 0).count
            ForEach(0..<count, id: \.self) { index in
                SignalWidgetView(entry: SignalEntry(date: now, snapshot: .success(snapshot), pageIndex: index))
                    .previewContext(WidgetPreviewContext(family: .systemMedium))
                    .previewDisplayName(count == 1 ? sample.rawValue : "\(sample.rawValue) \(index + 1) of \(count)")
            }
        }
    }
}
