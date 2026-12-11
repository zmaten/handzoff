import SwiftUI
import HandzoffCore

/// The strip above the panel in `handzoff demo`: what the made-up board shows
/// at this step, and the buttons that move one ticket from new to merged.
/// The panel below it is the real one; only its agents are missing.
struct DemoBanner: View {
    /// Fixed, so the panel can add it to the height its content asks for.
    static let height: CGFloat = 62
    /// A reopened panel builds a new banner; the step outlives it here.
    @MainActor static var step = 0

    @UEnvironmentObject var store: Store
    @UState private var step = DemoBanner.step

    private var last: Int { Store.demoStoryCaptions.count - 1 }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Store.demoStoryCaptions[step])
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Demo \(step + 1)/\(last + 1) · made-up tickets, no agent starts")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { show(step - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(step == 0)
                .help("Previous step")
            Button(step == last ? "Again" : "Next") { show(step == last ? 0 : step + 1) }
                .keyboardShortcut(.defaultAction)
            Button { quit() } label: { Image(systemName: "xmark") }
                .help("Quit the demo")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background(StateTone.attention.color.opacity(0.22))
    }

    private func show(_ next: Int) {
        step = min(max(next, 0), last)
        Self.step = step
        store.demoStory(step: step)
    }

    /// Takes the scratch directory `handzoff demo` made along: it holds the
    /// copy of the app this process runs from and the made-up files.
    private func quit() {
        if let directory = ProcessInfo.processInfo.environment["HANDZOFF_DEMO_DIR"],
           URL(fileURLWithPath: directory).lastPathComponent.hasPrefix("handzoff-demo.") {
            try? FileManager.default.removeItem(atPath: directory)
        }
        NSApp.terminate(nil)
    }
}

/// Puts the banner above the panel in the live demo and leaves every other
/// launch as it was.
struct DemoBannerHost: ViewModifier {
    func body(content: Content) -> some View {
        if Store.liveDemo {
            VStack(spacing: 0) {
                DemoBanner()
                content
            }
        } else {
            content
        }
    }
}
