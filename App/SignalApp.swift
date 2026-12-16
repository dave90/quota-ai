import AppKit
import ServiceManagement
import SwiftUI

@main
enum QuotaAIEntry {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--capture-claude-status-line" {
            ClaudeSource.captureStatusLine()
        } else {
            SignalApp.main()
        }
    }
}

struct SignalApp: App {
    @NSApplicationDelegateAdaptor(SignalLifecycle.self) private var lifecycle

    var body: some Scene {
        MenuBarExtra("Quota AI", systemImage: "chart.bar.xaxis") {
            SignalPopover(refresh: lifecycle.refresh)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class SignalLifecycle: NSObject, NSApplicationDelegate {
    let refresh: QuotaRefresh

    override init() {
        let args = CommandLine.arguments.dropFirst()
        let sample = args.firstIndex(of: "--sample").flatMap { args[args.index(after: $0)...].first }
        refresh = QuotaRefresh(sample: sample.flatMap(SampleQuota.init(rawValue:)))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard refresh.sample == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake(_:)),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        Task { await refresh.refresh() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for provider in urls.compactMap(QuotaProvider.init(widgetUsageURL:)) {
            NSWorkspace.shared.open(provider.dashboard)
        }
    }

    @objc private func didWake(_ notification: Notification) {
        Task { await refresh.refresh() }
    }
}

struct SignalPopover: View {
    @ObservedObject var refresh: QuotaRefresh
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var launchAtLogin = false
    @State private var loginError = false

    private var registeredForLogin: Bool {
        loginStatus == .enabled || loginStatus == .requiresApproval
    }

    var body: some View {
        let snapshot = refresh.snapshot
        let windowCount = snapshot.providers.reduce(0) { $0 + $1.windows.count }
        VStack(alignment: .leading, spacing: 12) {
            header
            Rectangle().fill(SignalColors.line).frame(height: 1)
            TimelineView(.everyMinute) { context in
                if windowCount > 6 {
                    ScrollView { providers(in: snapshot, at: context.date) }
                        .frame(height: 335)
                } else {
                    providers(in: snapshot, at: context.date)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(SignalColors.line).frame(height: 1)
            footer
        }
        .padding(16)
        .frame(width: 390)
        .background(SignalColors.paper)
        .foregroundStyle(SignalColors.ink)
        .preferredColorScheme(.dark)
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            launchAtLogin = registeredForLogin
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Quota AI").font(.system(size: 18, weight: .semibold))
                if refresh.sample != nil {
                    Text("Sample data").font(.system(size: 10)).foregroundStyle(SignalColors.muted)
                }
                if let finishedAt = refresh.lastRefreshFinishedAt {
                    Text("Last refresh at \(finishedAt.formatted(.dateTime.hour().minute().second()))")
                        .font(.system(size: 10)).foregroundStyle(SignalColors.muted)
                }
            }
            Spacer()
            Button {
                Task { await refresh.refresh() }
            } label: {
                Label(refresh.isRefreshing ? "Refreshing…" : "Refresh Now", systemImage: "arrow.clockwise")
            }
            .disabled(refresh.isRefreshing)
            .controlSize(.small)
        }
    }

    private func providers(in snapshot: QuotaSnapshot, at date: Date) -> some View {
        let displayDate = max(date, snapshot.writtenAt)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(snapshot.orderedReadings) { reading in
                let header = SignalProviderHeader(reading: reading, date: displayDate)
                VStack(alignment: .leading, spacing: 5) {
                    header
                    header.check
                    if reading.provider == .claude, reading.status == .awaitingReading {
                        Text("Set up the Quota AI status line in Claude Code. After Claude responds, click Refresh Now.")
                            .font(.system(size: 11)).foregroundStyle(SignalColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(reading.windows) { window in
                        SignalQuotaRow(provider: reading.provider, window: window, date: displayDate)
                            .padding(.top, 3)
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if refresh.sharingFailed {
                Text("The desktop widget cannot access this build’s quota snapshot.")
                    .font(.system(size: 11)).foregroundStyle(SignalColors.low)
            }
            HStack {
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .disabled(refresh.sample != nil)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if registeredForLogin != enabled { updateLogin(enabled) }
                    }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
            if loginStatus == .requiresApproval {
                Button("Allow Quota AI in Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.link)
            }
            if loginError {
                Text("macOS could not update Launch at Login.")
                    .font(.system(size: 11)).foregroundStyle(SignalColors.low)
            }
        }
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = false
        } catch {
            loginError = true
        }
        loginStatus = SMAppService.mainApp.status
        launchAtLogin = registeredForLogin
    }
}

struct SignalPopoverPreviews: PreviewProvider {
    static var previews: some View {
        ForEach(SampleQuota.allCases) { sample in
            SignalPopover(refresh: QuotaRefresh(sample: sample)).previewDisplayName(sample.rawValue)
        }
    }
}
