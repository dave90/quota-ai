import SwiftUI

enum SignalColors {
    static let paper = Color(red: 23 / 255, green: 32 / 255, blue: 39 / 255)
    static let ink = Color(red: 244 / 255, green: 247 / 255, blue: 244 / 255)
    static let muted = Color(red: 173 / 255, green: 188 / 255, blue: 196 / 255)
    static let line = Color(red: 57 / 255, green: 72 / 255, blue: 78 / 255)
    static let low = Color(red: 255 / 255, green: 198 / 255, blue: 120 / 255)

    static func tint(for provider: QuotaProvider) -> Color {
        switch provider {
        case .openAI: Color(red: 133 / 255, green: 231 / 255, blue: 187 / 255)
        case .claude: Color(red: 240 / 255, green: 177 / 255, blue: 140 / 255)
        }
    }
}

struct SignalProviderHeader: View {
    let reading: ProviderReading
    let date: Date
    var compact = false
    var usageURL: URL?

    var body: some View {
        let tint = SignalColors.tint(for: reading.provider)
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(reading.provider.name).font(.system(size: compact ? 12 : 14, weight: .semibold))
            if compact {
                Spacer(minLength: 2)
                check
            } else {
                Spacer(minLength: 2)
            }
            Link(destination: usageURL ?? reading.provider.dashboard) {
                Label("View usage", systemImage: "arrow.up.right")
                    .labelStyle(UsageLabelStyle())
            }
            .font(.system(size: compact ? 10 : 11, weight: .medium))
            .foregroundStyle(tint)
            .accessibilityLabel("View \(reading.provider.name) usage")
        }
    }

    var check: some View {
        HStack(spacing: 3) {
            Text(reading.statusText(at: date))
            if let checkedAt = reading.checkedAt {
                Text(checkTime(checkedAt))
            }
        }
        .font(.system(size: compact ? 9 : 11))
        .foregroundStyle(SignalColors.muted)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func checkTime(_ checkedAt: Date) -> String {
        if compact {
            let format: Date.FormatStyle = Calendar.current.isDate(checkedAt, inSameDayAs: date)
                ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute()
            return checkedAt.formatted(format)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: checkedAt, relativeTo: date)
    }
}

private struct UsageLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.system(size: 8, weight: .semibold))
        }
    }
}

struct SignalQuotaRow: View {
    let provider: QuotaProvider
    let window: QuotaWindow
    let date: Date
    var compact = false

    var body: some View {
        let awaiting = window.isAwaitingReset(at: date)
        let tint = window.remaining < 20 ? SignalColors.low : SignalColors.tint(for: provider)
        HStack(spacing: compact ? 5 : 8) {
            Text(window.displayLabel)
                .lineLimit(compact ? 1 : 2)
                .frame(width: compact ? 112 : 104, alignment: .leading)
                .help(window.displayLabel)

            if awaiting {
                Text("Awaiting Update").foregroundStyle(SignalColors.low)
                Spacer(minLength: 0)
            } else {
                Text(window.percentText)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .frame(width: compact ? 38 : 50, alignment: .trailing)
                    .accessibilityLabel("\(window.percentText) remaining")

                if let reset = window.resetsAt {
                    Text(reset, format: .dateTime.weekday(.abbreviated).hour().minute())
                        .foregroundStyle(SignalColors.muted)
                        .accessibilityLabel("Resets \(reset.formatted(date: .complete, time: .shortened))")
                } else {
                    Text("Reset unknown").foregroundStyle(SignalColors.muted)
                }
                Spacer(minLength: 0)
                if !compact {
                    Rectangle().fill(SignalColors.line)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(tint).frame(width: 42 * window.remaining / 100)
                        }
                        .frame(width: 42, height: 3)
                        .accessibilityHidden(true)
                }
            }
        }
        .font(.system(size: compact ? 10 : 11, design: .monospaced))
        .accessibilityElement(children: .combine)
    }
}
