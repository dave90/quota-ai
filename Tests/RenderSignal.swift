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
        print("Rendered Signal popovers and widget pages")
    }

    @MainActor static func render(_ controller: QuotaRefresh, name: String, in directory: URL) throws {
        try write(SignalPopover(refresh: controller), to: directory.appendingPathComponent("\(name)-popover.png"))
        let snapshot = controller.snapshot
        let pageCount = SignalWidgetPage(snapshot: snapshot, index: 0).count
        for index in 0..<pageCount {
            let suffix = pageCount == 1 ? "" : "-page-\(index + 1)"
            let entry = SignalEntry(date: .now, snapshot: .success(snapshot), pageIndex: index)
            try write(widgetCanvas(SignalWidgetView(entry: entry)),
                      to: directory.appendingPathComponent("\(name)-widget\(suffix).png"))
        }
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
