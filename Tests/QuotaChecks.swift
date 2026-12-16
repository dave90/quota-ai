import Foundation

@main
struct QuotaChecks {
    @MainActor
    static func main() async throws {
        let working = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let codex = try fixture("codex-multi", as: CodexSource.Limits.self).normalized()
        let legacy = try fixture("codex-legacy", as: CodexSource.Limits.self).normalized()
        let claude = try fixture("claude-both", as: ClaudeSource.StatusLine.self).normalized()
        let weekly = try fixture("claude-weekly", as: ClaudeSource.StatusLine.self).normalized()
        let empty = try fixture("claude-empty", as: ClaudeSource.StatusLine.self).normalized()

        expect(codex.map(\.remaining) == [75, 60, 100], "Codex reads all valid buckets without duplicating the legacy view")
        expect(codex.map(\.id) == ["codex:primary", "codex:secondary", "codex_review:primary"], "Codex windows have distinct stable IDs")
        expect(codex.map(\.displayLabel) == ["5-hour", "Weekly", "Review · 1-hour"], "Codex labels use reported duration and bucket")
        expect(codex.first?.resetsAt?.timeIntervalSince1970 == 1893474000 && codex.last?.resetsAt == nil,
               "Codex dates decode as epoch seconds and nullable resets stay unknown")
        expect(legacy.map(\.remaining) == [5], "Codex falls back to the legacy bucket and accepts an omitted slot")
        expect(claude.map(\.remaining) == [87.5, 60] && weekly.map(\.remaining) == [100] && empty.isEmpty,
               "Claude normalizes subscription windows and tolerates missing data")
        expect(weekly.first?.id == "seven_day", "Claude leaves weekly as the only window")
        try checkCodexAccountUpdates(in: working)
        try checkClaudeManualRefresh(in: working)

        let paged = SampleQuota.extra.snapshot(at: .now)
        let firstPage = SignalWidgetPage(snapshot: paged, index: 0)
        let openAIWindows = paged.reading(for: .openAI)
        let claudeWindows = paged.reading(for: .claude)
        let allOpenAIWindows = (0..<firstPage.count).flatMap {
            SignalWidgetPage(snapshot: paged, index: $0).windows(for: openAIWindows)
        }
        expect(firstPage.count == 4 && allOpenAIWindows == openAIWindows.windows,
               "Every OpenAI allowance is visible on one of the widget pages")
        let lastPage = SignalWidgetPage(snapshot: paged, index: Int.max)
        expect(lastPage.index == 3 && Array(lastPage.windows(for: claudeWindows)) == claudeWindows.windows,
               "The last page still shows both Claude allowances and clamps an outdated page index")
        let reduced = SignalWidgetPage(snapshot: SampleQuota.signIn.snapshot(at: .now), index: lastPage.index)
        expect(reduced.count == 1 && reduced.index == 0, "Sign-in or a smaller plan resets the page when no overflow remains")
        expect(QuotaProvider.allCases.allSatisfy { QuotaProvider(widgetUsageURL: $0.widgetUsageURL) == $0 }
               && QuotaProvider(widgetUsageURL: QuotaProvider.openAI.widgetUsageURL.appendingPathComponent("other")) == nil
               && QuotaProvider(widgetUsageURL: QuotaProvider.openAI.widgetUsageURL.appending(queryItems: [
                   URLQueryItem(name: "next", value: "https://example.com")
               ])) == nil,
               "Widget usage URLs route to exactly the two provider destinations")

        let reset = try require(claude.first?.resetsAt, "synthetic reset")
        let before = reset.addingTimeInterval(-600)
        let original = try require(ClaudeSource.Cache.observation(claude, owner: "test-a", date: before, previous: nil),
                                   "initial Claude sample")
        let repeated = ClaudeSource.Cache.observation(claude, owner: "test-a", date: reset, previous: original) ?? original
        expect(repeated.windows == original.windows && repeated.observedAt == before,
               "Identical status-line reads keep the original values and observation time")
        let saved = try JSONDecoder().decode(ClaudeSource.Cache.self, from: JSONEncoder().encode(repeated))
        expect(ClaudeSource.Cache.observation(weekly, owner: "test-a", date: reset.addingTimeInterval(-1),
                                             previous: saved) == nil,
               "A delayed capture cannot replace a more recent identical sample")
        let expired = ClaudeSource.Cache.observation(Array(claude.suffix(1)), owner: "test-a", date: reset,
                                                    previous: original) ?? original
        expect(expired.windows == original.windows && expired.observedAt == before,
               "An expired window disappearing preserves the pending window and observation time")
        let refreshed = try require(ClaudeSource.Cache.observation(weekly, owner: "test-a", date: reset, previous: original),
                                    "updated Claude sample")
        expect(refreshed.observedAt == reset && refreshed.windows.first?.isAwaitingReset(at: reset) == true,
               "An independently updated week leaves an expired five-hour window pending")
        let afterReset = reset.addingTimeInterval(1)
        let unconfirmed = try JSONDecoder().decode(ClaudeSource.StatusLine.self, from: Data(#"""
            {"rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":null},
                            "seven_day":{"used_percentage":0,"resets_at":1894060800}}}
            """#.utf8)).normalized()
        let pending = ClaudeSource.Cache.observation(unconfirmed, owner: "test-a", date: afterReset,
                                                     previous: refreshed) ?? refreshed
        let pendingFiveHour = try require(pending.windows.first { $0.id == "five_hour" }, "pending five-hour allowance")
        expect(pendingFiveHour.isAwaitingReset(at: afterReset),
               "A repeated percentage with no reset time cannot restore an expired allowance")
        let nextFiveHour = try require(QuotaWindow.normalize(id: "five_hour", label: "5-hour", used: 12.5,
                                                            reset: reset.timeIntervalSince1970 + 18_000), "new window")
        let confirmed = try require(ClaudeSource.Cache.observation([nextFiveHour] + weekly, owner: "test-a",
                                                                   date: afterReset.addingTimeInterval(1),
                                                                   previous: pending), "confirmed reset")
        expect(confirmed.windows.first == nextFiveHour && !nextFiveHour.isAwaitingReset(at: afterReset),
               "A new reset time confirms an allowance even when the percentage is unchanged")
        let changed = try require(ClaudeSource.Cache.observation(weekly, owner: "test-b", date: reset, previous: original),
                                  "changed Claude account")
        expect(changed.windows == weekly, "Claude never carries expired windows across account changes")

        let legacyCacheJSON = Data(#"{"owner":"test-a","observedAt":0,"windows":[]}"#.utf8)
        let legacyCache = try JSONDecoder().decode(ClaudeSource.Cache.self, from: legacyCacheJSON)
        expect(ClaudeSource.Cache.observation(weekly, owner: "test-a", date: reset, previous: legacyCache) != nil,
               "A cache written before capture times were stored can still accept a newer reading")

        var openAIState = ProviderState(provider: .openAI)
        var claudeState = ProviderState(provider: .claude)
        let log = ProviderRefreshLog(location: working.appendingPathComponent("Logs/refresh.log"))
        let fetched = openAIState.apply(.reading(codex, before, owner: "test-a"))
        try log.append(fetched, for: openAIState.reading, sharing: .unavailable, at: before)
        let cached = claudeState.apply(.reading(claude, before, owner: "test-b", origin: .cached))
        try log.append(cached, for: claudeState.reading, sharing: .shared, at: before)
        let fetchedOpenAI = openAIState.reading
        var pendingOpenAI = openAIState
        let unknownReset = try require(QuotaWindow.normalize(id: codex[0].id, label: codex[0].label,
                                                             used: 25, reset: nil), "window with unknown reset")
        pendingOpenAI.apply(.reading([unknownReset], reset, owner: "test-a"))
        expect(pendingOpenAI.reading.windows == [codex[0]],
               "An unchanged Codex percentage without a reset time keeps the same account's expired window pending")
        let confirmedOpenAI = try require(QuotaWindow.normalize(id: codex[0].id, label: codex[0].label, used: 0,
                                                                 reset: reset.timeIntervalSince1970 + 18_000), "new Codex window")
        pendingOpenAI.apply(.reading([confirmedOpenAI], reset, owner: "test-a"))
        expect(pendingOpenAI.reading.windows == [confirmedOpenAI] && !confirmedOpenAI.isAwaitingReset(at: reset),
               "A confirmed Codex reset replaces the pending window")
        var switchedOpenAI = openAIState
        switchedOpenAI.apply(.reading([unknownReset], reset, owner: "test-c"))
        expect(switchedOpenAI.reading.windows == [unknownReset], "A fresh account never inherits a previous account's reset")
        let timedOut = openAIState.apply(.failed(.timedOut))
        try log.append(timedOut, for: openAIState.reading, sharing: .shared, at: reset)
        expect(openAIState.reading.windows == codex && openAIState.reading.checkedAt == before
               && openAIState.reading.status == .stale, "A transient error preserves the reading and check time")
        expect(claudeState.reading.status == .current, "Provider state updates independently")
        openAIState.apply(.failed(.unavailable, owner: "test-c"))
        expect(openAIState.reading.windows.isEmpty && openAIState.reading.checkedAt == nil,
               "A detected account change clears a previous reading even if fetching fails")
        claudeState.apply(.signIn)
        expect(claudeState.reading.windows.isEmpty && claudeState.reading.checkedAt == nil
               && claudeState.reading.status == .signIn, "Sign-out removes previously visible data")
        let noCapture = claudeState.apply(.awaitingReading(owner: "test-b"))
        try log.append(noCapture, for: claudeState.reading, sharing: .failed, at: reset)
        let lines = try String(contentsOf: log.location, encoding: .utf8).split(separator: "\n")
        expect(lines.elementsEqual([
            "\(before.ISO8601Format()) | OpenAI | Fetched 3 windows | status=current | available_windows=3 | App Group unavailable",
            "\(before.ISO8601Format()) | Claude | Read 2 cached windows | status=current | available_windows=2 | snapshot shared",
            "\(reset.ISO8601Format()) | OpenAI | Provider timed out | status=stale | available_windows=3 | snapshot shared",
            "\(reset.ISO8601Format()) | Claude | No status-line capture for this account | status=awaitingReading | available_windows=0 | snapshot write failed"
        ]), "The file preserves successive provider results and widget delivery status")

        var snapshot = QuotaSnapshot(writtenAt: before, providers: [fetchedOpenAI, claudeState.reading])
        let store = SnapshotStore(location: working.appendingPathComponent("quota-snapshot.json"))
        expect(SnapshotStore(location: nil).read() == .failure(.appGroupUnavailable),
               "The widget can identify a missing App Group container")
        expect(store.read() == .failure(.noSnapshot), "The widget can identify a missing snapshot file")
        try store.write(snapshot)
        expect(store.read() == .success(snapshot), "The widget snapshot preserves its quota readings")
        let staleAt = try require(fetchedOpenAI.staleAt, "stale transition")
        let changes = snapshot.displayChanges(after: before)
        expect(changes.contains(reset) && changes.contains(staleAt), "Widget schedules reset and staleness transitions")
        expect(snapshot.displayChanges(after: reset).allSatisfy { $0 > reset }, "Widget requests only upcoming transitions")
        expect(fetchedOpenAI.status(at: staleAt.addingTimeInterval(-1)) == .current
               && fetchedOpenAI.status(at: staleAt) == .stale, "Widget shows a reading as stale when its freshness expires")
        let first = try require(snapshot.reading(for: .openAI).windows.first, "saved window")
        expect(!first.isAwaitingReset(at: before) && first.isAwaitingReset(at: reset), "A passed reset awaits an update")
        snapshot.providers[0].windows[0] = QuotaWindow(id: first.id, label: first.label, bucketLabel: nil,
                                                        remaining: 100, resetsAt: reset.addingTimeInterval(18_000))
        try store.write(snapshot)
        expect(store.read() == .success(snapshot) && !snapshot.providers[0].windows[0].isAwaitingReset(at: reset),
               "A fresh window replaces the pending state and snapshot atomically")
        let payload = try Data(contentsOf: try require(store.location, "snapshot location"))
        let json = try require(JSONSerialization.jsonObject(with: payload) as? [String: Any], "snapshot JSON")
        expect(Set(json.keys) == ["schemaVersion", "writtenAt", "providers"], "Shared storage contains quota-only data")
        snapshot.schemaVersion += 1
        try store.write(snapshot)
        expect(store.read() == .failure(.unsupportedVersion), "Readers identify incompatible snapshot versions")
        try Data("not JSON".utf8).write(to: try require(store.location, "snapshot location"))
        expect(store.read() == .failure(.unreadable), "Readers distinguish unreadable files from missing ones")

        let preview = QuotaRefresh(sample: .reset)
        expect(preview.snapshot.reading(for: .openAI).windows.first?.isAwaitingReset(at: .now) == true,
               "The reset preview opens with a pending reset")
        expect(preview.lastRefreshFinishedAt == nil, "No refresh is recorded before the first request")
        await preview.refresh(.manual)
        let demo = preview.snapshot.reading(for: .openAI).windows.first
        expect(demo?.remaining == 100 && demo?.isAwaitingReset(at: .now) == false,
               "Manual refresh confirms a new allowance in the reset preview")
        let refreshFinishedAt = try require(preview.lastRefreshFinishedAt, "refresh completion time")
        expect(refreshFinishedAt >= preview.snapshot.writtenAt && !preview.isRefreshing,
               "The refresh completion time is published after the quota snapshot")

        let tool = try LocalTool(executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], timeout: 2)
        try tool.send(["id": 42])
        let echoed = try tool.readLine()
        let reply = try require(JSONSerialization.jsonObject(with: echoed) as? [String: Int], "tool reply")
        expect(reply["id"] == 42, "Local tool transport exchanges newline-delimited JSON")
        let quiet = try LocalTool(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: 0.1)
        do {
            _ = try quiet.readLine()
            fatalError("Local tool must time out when it stops responding")
        } catch LocalToolError.timedOut {}
        print("Quota checks passed")
    }

    static func checkClaudeManualRefresh(in working: URL) throws {
        let reference = try require(ISO8601DateFormatter().date(from: "2026-12-31T22:00:00Z"), "usage date")
        let report = try fixture("claude-usage", as: ClaudeSource.UsageResponse.self)
        let windows = try report.normalized(at: reference)
        expect(windows.map(\.remaining) == [87.5, 60] && windows.map(\.id) == ["five_hour", "seven_day"],
               "Claude CLI usage uses the same quota windows as the status line")
        expect(windows.map { $0.resetsAt?.ISO8601Format() } == ["2026-12-31T23:45:00Z", "2027-01-05T18:00:00Z"],
               "Claude CLI reset times use the report’s timezone and roll into the next year")

        let executable = working.appendingPathComponent("claude-fixture")
        let cacheDirectory = working.appendingPathComponent("ClaudeCache")
        let calls = executable.appendingPathExtension("calls")
        let response = executable.appendingPathExtension("usage")
        let auth = executable.appendingPathExtension("auth")
        let script = """
            #!/bin/sh
            case "$1" in
                auth) cat "$0.auth" ;;
                -p)
                    test "$2" = /usage && test "$TZ" = UTC || exit 1
                    printf 'usage\\n' >> "$0.calls"
                    cat "$0.usage"
                    ;;
                *) exit 1 ;;
            esac
            """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        try Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/claude-usage.json")).write(to: response)
        let subscription = #"{"loggedIn":true,"email":"subscriber@example.test","orgId":"testing","authMethod":"claude.ai"}"#
        try subscription.write(to: auth, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: false)

        let owner = try require(accountFingerprint(["subscriber@example.test", "testing"]), "Claude fixture account")
        let earlier = Date.now.addingTimeInterval(-3_600)
        let previous = try require(ClaudeSource.Cache.observation(report.normalized(at: .now), owner: owner,
                                                                  date: earlier, previous: nil), "earlier Claude cache")
        let olderStatusLine = [QuotaWindow(id: "five_hour", label: "5-hour", bucketLabel: nil,
                                          remaining: 90, resetsAt: previous.windows[0].resetsAt), previous.windows[1]]
        let statusLine = try require(ClaudeSource.Cache.observation(olderStatusLine, owner: owner, date: earlier,
                                                                    previous: nil), "older status-line sample")
        let live = try require(ClaudeSource.Cache.observation(previous.windows, owner: owner, date: earlier.addingTimeInterval(1),
                                                              previous: statusLine, isLive: true), "live usage sample")
        let repeated = try require(ClaudeSource.Cache.observation(olderStatusLine, owner: owner, date: earlier.addingTimeInterval(2),
                                                                  previous: live), "repeated status-line sample")
        expect(repeated.windows == live.windows && repeated.observedAt == live.observedAt,
               "Rerunning an older status line cannot overwrite live usage")
        let partialAt = earlier.addingTimeInterval(3)
        let changedWeek = QuotaWindow(id: "seven_day", label: "Weekly", bucketLabel: nil,
                                      remaining: 50, resetsAt: live.windows[1].resetsAt)
        let partial = try require(ClaudeSource.Cache.observation([changedWeek], owner: owner,
                                                                 date: partialAt, previous: live), "partial status line")
        expect(partial.windows == [live.windows[0], changedWeek],
               "A weekly-only status line retains the live five-hour window")
        let expiredSession = QuotaWindow(id: "five_hour", label: "5-hour", bucketLabel: nil,
                                          remaining: 20, resetsAt: earlier)
        let mixed = try require(ClaudeSource.Cache.observation([expiredSession, changedWeek], owner: owner,
                                                               date: partialAt, previous: live), "mixed status line")
        expect(mixed.windows == [live.windows[0], changedWeek],
               "A fresh weekly row cannot restore an older five-hour reset")
        let replay = try require(ClaudeSource.Cache.observation([olderStatusLine[0], changedWeek], owner: owner,
                                                                date: partialAt.addingTimeInterval(1), previous: partial),
                                 "older status line following a partial capture")
        expect(replay.windows == partial.windows && replay.observedAt == partial.observedAt,
               "A partial capture preserves the comparison with an older status-line row")
        try JSONEncoder().encode(previous).write(to: cacheDirectory.appendingPathComponent("claude-quota.json"))
        var state = ProviderState(provider: .claude)
        let startup = ClaudeSource.refresh(executable: executable, cacheDirectory: cacheDirectory)
        expect(state.apply(startup) == .cached(2) && state.reading.checkedAt == earlier,
               "Automatic Claude refresh reads the cache without running usage")
        expect(!FileManager.default.fileExists(atPath: calls.path), "Background refresh leaves the Claude CLI idle")

        let manual = ClaudeSource.refresh(trigger: .manual, executable: executable, cacheDirectory: cacheDirectory)
        expect(state.apply(manual) == .fetched(2), "Manual Claude refresh uses live usage results")
        let checked = try require(state.reading.checkedAt, "live Claude check time")
        expect(checked > earlier && state.reading.windows == previous.windows,
               "A live check advances the timestamp even when quota values stay the same")
        let reused = ClaudeSource.refresh(executable: executable, cacheDirectory: cacheDirectory)
        expect(state.apply(reused) == .cached(2) && state.reading.checkedAt == checked,
               "The next automatic refresh reuses the live observation")

        let modelResponse = #"{"is_error":false,"num_turns":1,"result":"Current session: 0% used"}"#
        try modelResponse.write(to: response, atomically: true, encoding: .utf8)
        let failure = ClaudeSource.refresh(trigger: .manual, executable: executable, cacheDirectory: cacheDirectory)
        expect(state.apply(failure) == .cachedAfterFailure(2, .invalidResponse) && state.reading.status == .stale
               && state.reading.checkedAt == checked, "A model response cannot replace authentic quota data")

        try subscription.replacingOccurrences(of: "claude.ai", with: "api_key")
            .write(to: auth, atomically: true, encoding: .utf8)
        let apiKey = ClaudeSource.refresh(trigger: .manual, executable: executable, cacheDirectory: cacheDirectory)
        expect(state.apply(apiKey) == .cachedAfterFailure(2, .subscriptionRequired),
               "Manual usage checks use a Claude subscription sign-in")
        let callCount = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n").count
        expect(callCount == 2, "Each supported manual refresh makes one usage request")
    }

    static func checkCodexAccountUpdates(in working: URL) throws {
        let backendOwner = try require(accountFingerprint(["test-account"]), "backend account fingerprint")
        let before = Date.now.addingTimeInterval(-600)
        let expired = QuotaWindow(id: "codex:primary", label: "5-hour", bucketLabel: nil,
                                  remaining: 75, resetsAt: before.addingTimeInterval(300))
        var state = ProviderState(provider: .openAI)
        state.apply(.reading([expired], before, owner: backendOwner))

        let ready = #"{"method":"account/updated","params":{"authMode":"chatgpt","reason":"workspaceRoutingReady"}}"#
        let limits = #"{"id":3,"result":{"accountId":"test-account","rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300}}}}"#
        let refreshed = try codexRefresh(replies: [ready, limits], in: working)
        expect(state.apply(refreshed) == .fetched(1) && state.reading.windows == [expired],
               "Same-owner routing updates allow quota refresh and retain an expired window until its reset is confirmed")

        let malformed = try codexRefresh(replies: [#"{"id":3,"result":{}}"#], in: working)
        expect(state.apply(malformed) == .failed(.invalidResponse) && state.reading.windows == [expired]
               && state.reading.status == .stale, "A malformed quota response leaves the last valid reading visible")

        let changed = #"{"method":"account/updated","params":{"authMode":"chatgpt","reason":null}}"#
        var switched = state
        let accountChange = try codexRefresh(replies: [changed, limits], in: working)
        expect(switched.apply(accountChange) == .accountChanged && switched.reading.windows.isEmpty,
               "An account change discards quota replies already in flight")

        let signedOut = #"{"method":"account/updated","params":{"authMode":null}}"#
        let logout = try codexRefresh(replies: [signedOut, limits], in: working)
        expect(state.apply(logout) == .signIn && state.reading.status == .signIn
               && state.reading.windows.isEmpty, "A sign-out during quota refresh immediately requires sign-in")
    }

    static func codexRefresh(replies: [String], in working: URL) throws -> RefreshResult {
        let executable = working.appendingPathComponent("codex-fixture-\(UUID().uuidString)")
        let script = """
            #!/bin/sh
            IFS= read -r message || exit 1
            printf '%s\\n' '{"id":1,"result":{}}'
            IFS= read -r message || exit 1
            IFS= read -r message || exit 1
            printf '%s\\n' '{"id":2,"result":{"account":{"type":"chatgpt","email":null}}}'
            IFS= read -r message || exit 1
            cat "$0.replies"
            """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        try (replies.joined(separator: "\n") + "\n").write(to: executable.appendingPathExtension("replies"),
                                                         atomically: true, encoding: .utf8)
        return CodexSource.refresh(executable: executable)
    }

    static func fixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/\(name).json"))
        return try JSONDecoder().decode(type, from: data)
    }

    static func require<T>(_ value: T?, _ label: String) throws -> T {
        guard let value else { throw Failure(message: "Missing \(label)") }
        return value
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ behavior: String) {
        precondition(condition(), behavior)
    }

    struct Failure: Error {
        let message: String
    }
}
