import Combine
import Foundation
import OSLog
import WidgetKit

struct ProviderState: Codable {
    var reading: ProviderReading
    private var owner: String?

    init(provider: QuotaProvider) {
        reading = ProviderReading(provider: provider, status: .unavailable)
    }

    @discardableResult
    mutating func apply(_ result: RefreshResult) -> ProviderRefreshLog.Outcome {
        let outcome: ProviderRefreshLog.Outcome
        switch result {
        case let .reading(incoming, checkedAt, newOwner, origin):
            let windows = incoming.map { window in
                guard let newOwner, newOwner == owner, window.resetsAt == nil,
                      let pending = reading.windows.first(where: {
                          $0.id == window.id && $0.remaining == window.remaining && $0.isAwaitingReset(at: checkedAt)
                      }) else { return window }
                return pending
            }
            let status: QuotaStatus
            if windows.isEmpty {
                status = .awaitingReading
                outcome = .noWindows
            } else {
                switch origin {
                case .live:
                    status = .current
                    outcome = .fetched(windows.count)
                case .cached:
                    status = .current
                    outcome = .cached(windows.count)
                case .fallback(let failure):
                    status = .stale
                    outcome = .cachedAfterFailure(windows.count, failure)
                }
            }
            reading = ProviderReading(provider: reading.provider, status: status, checkedAt: checkedAt, windows: windows)
            owner = newOwner
        case let .awaitingReading(newOwner):
            reading = ProviderReading(provider: reading.provider, status: .awaitingReading)
            owner = newOwner
            switch reading.provider {
            case .openAI: outcome = .accountChanged
            case .claude: outcome = newOwner == nil ? .unidentifiedClaudeAccount : .noClaudeCapture
            }
        case .signIn:
            reading = ProviderReading(provider: reading.provider, status: .signIn)
            owner = nil
            outcome = .signIn
        case let .failed(failure, newOwner):
            let status: QuotaStatus = failure == .missingTool ? .missingTool : .unavailable
            if let newOwner, newOwner != owner {
                reading = ProviderReading(provider: reading.provider, status: status)
                owner = newOwner
            } else if reading.windows.isEmpty || reading.status == .signIn {
                if reading.status != .signIn { reading.status = status }
            } else {
                reading.status = .stale
            }
            outcome = .failed(failure)
        }
        return outcome
    }
}

@MainActor
final class QuotaRefresh: ObservableObject {
    @Published private(set) var snapshot: QuotaSnapshot
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastRefreshFinishedAt: Date?
    @Published private(set) var sharingFailed = false
    @Published private(set) var claudeRefreshError: String?

    let sample: SampleQuota?
    private let store: SnapshotStore?
    private var states: [QuotaProvider: ProviderState] = [:]

    init(sample: SampleQuota? = nil) {
        self.sample = sample
        store = sample == nil ? .appGroup : nil
        if let sample {
            snapshot = sample.snapshot(at: .now)
        } else {
            for provider in QuotaProvider.allCases {
                let restored = UserDefaults.standard.data(forKey: "reading.\(provider.rawValue)")
                    .flatMap { try? JSONDecoder().decode(ProviderState.self, from: $0) }
                var state = restored ?? ProviderState(provider: provider)
                if state.reading.status == .current { state.reading.status = .stale }
                states[provider] = state
            }
            snapshot = QuotaSnapshot(writtenAt: .now, providers: states.values.map(\.reading))
        }
    }

    func refresh(_ trigger: RefreshTrigger = .automatic) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        if trigger == .manual { claudeRefreshError = nil }
        defer {
            lastRefreshFinishedAt = .now
            isRefreshing = false
        }

        if let sample {
            // A manual refresh of this fixture simulates receiving a newly reset allowance.
            snapshot = (sample == .reset ? SampleQuota.current : sample).snapshot(at: .now)
            if sample == .reset, let index = snapshot.providers.firstIndex(where: { $0.provider == .openAI }) {
                let window = snapshot.providers[index].windows[0]
                snapshot.providers[index].windows[0] = QuotaWindow(
                    id: window.id, label: window.label, bucketLabel: window.bucketLabel,
                    remaining: 100, resetsAt: Date.now.addingTimeInterval(5 * 3_600)
                )
            }
            return
        }

        await withTaskGroup(of: (QuotaProvider, RefreshResult).self) { group in
            for provider in QuotaProvider.allCases {
                group.addTask { await (provider, provider.refresh(trigger: trigger)) }
            }
            for await (provider, result) in group {
                if trigger == .manual, provider == .claude {
                    switch result {
                    case .failed(let failure, _), .reading(_, _, _, .fallback(let failure)):
                        claudeRefreshError = failure == .subscriptionRequired ? failure.message : "Could not refresh Claude usage."
                    default: break
                    }
                }
                apply(result, to: provider)
            }
        }
    }

    private func apply(_ result: RefreshResult, to provider: QuotaProvider) {
        guard var state = states[provider] else { return }
        let outcome = state.apply(result)
        states[provider] = state
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: "reading.\(provider.rawValue)")
        }

        let updated = QuotaSnapshot(writtenAt: .now, providers: QuotaProvider.allCases.compactMap { states[$0]?.reading })
        snapshot = updated
        let sharing: ProviderRefreshLog.Sharing
        if let store, store.location != nil {
            do {
                try store.write(updated)
                sharing = .shared
                WidgetCenter.shared.reloadTimelines(ofKind: QuotaSnapshot.widgetKind)
            } catch {
                sharing = .failed
            }
        } else {
            sharing = .unavailable
        }
        sharingFailed = sharing != .shared
        do {
            try ProviderRefreshLog.local.append(outcome, for: state.reading, sharing: sharing, at: updated.writtenAt)
        } catch {
            Logger(subsystem: "com.dave90.quota-ai", category: "refresh").error("Could not write refresh.log")
        }
    }
}
