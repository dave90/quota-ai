import Foundation

enum SampleQuota: String, CaseIterable, Identifiable {
    case current, low, stale, offline, reset, signIn = "sign-in", missing, extra

    var id: String { rawValue }

    func snapshot(at date: Date) -> QuotaSnapshot {
        QuotaSnapshot(writtenAt: date, providers: QuotaProvider.allCases.map { provider in
            if self == .signIn, provider == .claude {
                return ProviderReading(provider: provider, status: .signIn)
            }
            let first = date.addingTimeInterval(self == .reset && provider == .openAI ? -60 : 3_600)
            let weekly = date.addingTimeInterval(172_800)
            let openAI = provider == .openAI
            var windows = [
                QuotaWindow(id: "5h", label: "5-hour", bucketLabel: nil,
                            remaining: self == .low ? (openAI ? 7 : 4) : (openAI ? 62 : 18), resetsAt: first),
                QuotaWindow(id: "7d", label: "Weekly", bucketLabel: nil,
                            remaining: openAI ? 34 : 71, resetsAt: weekly)
            ]
            if self == .missing && provider == .claude { windows.removeFirst() }
            if self == .extra && openAI {
                for (index, bucket) in ["Review", "Cloud", "GPT Pro", "Research", "Batch"].enumerated() {
                    windows.append(QuotaWindow(id: bucket.lowercased(), label: "Weekly", bucketLabel: bucket,
                                               remaining: Double(82 - index * 7), resetsAt: weekly))
                }
            }
            let stale = self == .offline || (self == .stale && !openAI)
            return ProviderReading(provider: provider, status: stale ? .stale : .current,
                                   checkedAt: date.addingTimeInterval(stale ? -2_700 : -120), windows: windows)
        })
    }
}
