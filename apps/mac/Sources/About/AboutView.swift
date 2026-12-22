import AppKit
import Combine
import SwiftUI

/// the about window is a stamp, not a page: apple's own panel is 284×159
/// with the content sitting directly on the window — no inner card, no
/// visible title bar. same recipe here, painted in the brand.
/// (docs/research/about-windows.md)
@MainActor
final class AboutWindowController: NSWindowController {
    init(
        bundle: Bundle = .main,
        settings: AppSettings = .shared
    ) {
        let rootView = AboutView(bundle: bundle, settings: settings)
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "About"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let size = NSSize(width: 300, height: 344)
        window.setContentSize(size)
        window.minSize = size
        window.maxSize = size
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.backgroundColor = BrandUI.nsColor(BrandUI.windowBgRGB)
        window.center()

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct AboutView: View {
    @ObservedObject private var settings: AppSettings
    @State private var showsRecord = false
    @State private var versionCopied = false
    private let version: String
    private let build: String

    init(
        bundle: Bundle = .main,
        settings: AppSettings = .shared
    ) {
        _settings = ObservedObject(wrappedValue: settings)

        let shortVersion = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String
        let build = bundle.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String

        version = shortVersion ?? "development"
        self.build = build ?? "development"
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    showsRecord.toggle()
                }
            } label: {
                Image("Badge")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Muninn")

            Text("Muninn")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BrandUI.textPrimary)
                .padding(.top, 10)

            taglineOrRecord
                .padding(.top, 4)

            Button {
                copyVersion()
            } label: {
                Text(
                    versionCopied
                        ? "Copied"
                        : "Version \(version) · build \(build)"
                )
                .font(BrandUI.machineFont(size: 11))
                .foregroundStyle(BrandUI.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Click to copy")
            .padding(.top, 8)

            Text("A fork, updated by hand.")
                .font(.system(size: 11))
                .foregroundStyle(BrandUI.textSecondary)
                .padding(.top, 7)

            Spacer(minLength: 12)

            // six names no longer fit one line in 268 pt, so it wraps, and
            // wrapped text leans left unless told otherwise.
            Text(creditsMarkdown)
                .font(.system(size: 10.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(BrandUI.textSecondary)
                .tint(BrandUI.bone.opacity(0.85))
                .help(Self.licenceTooltip)

            // a name in a hand font is a signature — the one place the hand
            // font is allowed.
            Text(signatureMarkdown)
                .font(BrandUI.handFont(size: 15))
                .foregroundStyle(BrandUI.textSecondary)
                .tint(BrandUI.bone)
                .padding(.top, 5)
        }
        .padding(.top, 30)
        .padding(.bottom, 18)
        .padding(.horizontal, 16)
        .frame(width: 300, height: 344)
        .brandGlassWindow()
        .preferredColorScheme(.dark)
    }

    /// one slot, two lines. the tagline is the screen; the lifetime word
    /// count is the reward for poking muninn.
    @ViewBuilder
    private var taglineOrRecord: some View {
        ZStack {
            if showsRecord {
                Text(lifetimeWordsText)
                    .foregroundStyle(BrandUI.bonePale)
                    .transition(.opacity)
            } else {
                Text("Escape the keyboard.")
                    .foregroundStyle(BrandUI.bone)
                    .transition(.opacity)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private var lifetimeWordsText: String {
        let count = settings.totalWordsDictated.formatted(
            .number.grouping(.automatic)
        )
        return "Muninn has kept \(count) of your words."
    }

    // single literals, not `+` chains: a chain of eight string literals
    // sent the release compiler into "unable to type-check in reasonable
    // time" and failed a tag build.
    private static let licenceTooltip = """
        FluidAudio: Apache-2.0 · Parakeet weights: CC-BY-4.0 · \
        WhisperKit: MIT · Whisper weights: MIT · \
        Needle engine and Whistle weights: Apache-2.0 · Silero VAD: MIT · \
        This app: MIT
        """

    private static let creditsSource = """
        Built on [FluidAudio](https://github.com/FluidInference/FluidAudio), \
        [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), \
        [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra), \
        [WhisperKit](https://github.com/argmaxinc/WhisperKit), \
        [Whisper](https://github.com/openai/whisper), \
        [Whistle](https://huggingface.co/Cactus-Compute/whistle) \
        and [Silero](https://github.com/snakers4/silero-vad)
        """

    private var creditsMarkdown: AttributedString {
        (try? AttributedString(markdown: Self.creditsSource))
            ?? AttributedString(
                "Built on FluidAudio, Parakeet, WhisperKit, Whisper and Silero"
            )
    }

    private var signatureMarkdown: AttributedString {
        let markdown =
            "[Made by Nishanth](https://nishanthgobi.com) · "
            + "[Source](https://github.com/Nishanth-Gobi/muninn)"
        return (try? AttributedString(markdown: markdown))
            ?? AttributedString("Made by Nishanth")
    }

    private func copyVersion() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(
            "\(version) · build \(build)",
            forType: .string
        )
        versionCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            versionCopied = false
        }
    }
}
