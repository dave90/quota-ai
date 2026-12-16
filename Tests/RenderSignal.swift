import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@main
struct RenderSignal {
    @MainActor static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for sample in SampleQuota.allCases {
            let controller = QuotaRefresh(sample: sample)
            try render(controller, name: sample.rawValue, in: directory)
            if sample == .reset {
                await controller.refresh()
                try render(controller, name: "confirmed-reset", in: directory)
            }
        }
        let unavailable = SignalWidgetView(entry: SignalEntry(date: .now, snapshot: .failure(.appGroupUnavailable)))
        try write(widgetCanvas(unavailable), to: directory.appendingPathComponent("sharing-unavailable-widget.png"))
        print("Rendered \(2 * (SampleQuota.allCases.count + 1) + 1) Signal sample images")
    }

    @MainActor static func render(_ controller: QuotaRefresh, name: String, in directory: URL) throws {
        try write(SignalPopover(refresh: controller), to: directory.appendingPathComponent("\(name)-popover.png"))
        let widget = SignalWidgetView(entry: SignalEntry(date: .now, snapshot: .success(controller.snapshot)))
        try write(widgetCanvas(widget), to: directory.appendingPathComponent("\(name)-widget.png"))
    }

    static func widgetCanvas(_ view: some View) -> some View {
        view.padding(16).frame(width: 329, height: 155).background(SignalColors.paper)
    }

    @MainActor static func write(_ view: some View, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 3
        guard let image = renderer.cgImage,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
