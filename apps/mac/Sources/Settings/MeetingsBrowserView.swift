import AppKit
import SwiftUI

/// the meetings half of history. the same row idiom as dictations: the facts
/// on the left, and on hover the three things you came for — open, show in
/// finder, delete. a double-click on the row opens it too, the way every other
/// mac list of documents behaves.
struct MeetingsBrowserView: View {
    @ObservedObject var viewModel: MeetingsListModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let failure = viewModel.failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(BrandUI.attention)
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
            }

            // kept, not deleted, and not retried on its own — so this is the
            // only place it exists as far as anyone can tell, and the only
            // place to ask for another try.
            if viewModel.setAsideCount > 0, let folder = viewModel.setAsideFolder {
                HStack(spacing: 8) {
                    Text(setAsideSentence)
                        .font(BrandUI.bodyFont)
                        .foregroundStyle(BrandUI.attention)

                    if viewModel.canTryAgain {
                        Button("Try Again") {
                            Task { await viewModel.tryAgain() }
                        }
                        .font(.caption)
                        .disabled(viewModel.tryingAgain)
                    }

                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                    .font(.caption)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
            }

            if viewModel.filtered.isEmpty {
                // a search that found nothing is not an empty folder, and
                // must not read like one.
                Text(
                    viewModel.isSearching
                        ? "Nothing matches “\(viewModel.trimmedQuery)”."
                        : "No meetings yet."
                )
                .font(BrandUI.bodyFont)
                .foregroundStyle(BrandUI.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if viewModel.isGrouped {
                            ForEach(viewModel.groups) { group in
                                TaskHeader(
                                    group: group,
                                    isFolded: viewModel.isFolded(group),
                                    toggle: { viewModel.toggle(group) }
                                )
                                Divider().overlay(BrandUI.hairline)
                                if !viewModel.isFolded(group) {
                                    rows(group.meetings)
                                }
                            }
                        } else {
                            rows(viewModel.filtered)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(.dark)
    }

    private func rows(_ meetings: [MeetingSummary]) -> some View {
        ForEach(meetings) { meeting in
            MeetingRow(
                meeting: meeting,
                audioNote: viewModel.audioNote(for: meeting),
                again: viewModel.again(for: meeting),
                tasks: viewModel.canFile(meeting) ? viewModel.tasks : nil,
                file: { viewModel.file(meeting, under: $0) },
                transcribeAgain: { viewModel.transcribeAgain(meeting, with: $0) },
                deleteAudio: { viewModel.deleteAudio(of: meeting) },
                delete: { viewModel.delete(meeting) }
            )
            Divider().overlay(BrandUI.hairline)
        }
    }

    /// what the line says: how many, or that they are being tried.
    private var setAsideSentence: String {
        if viewModel.tryingAgain {
            return "Trying again…"
        }
        return viewModel.setAsideCount == 1
            ? "1 recording couldn't be transcribed"
            : "\(viewModel.setAsideCount) recordings couldn't be transcribed"
    }
}

/// a task's name over its meetings, and what it knows one click away.
private struct TaskHeader: View {
    let group: MeetingsListModel.Group
    let isFolded: Bool
    let toggle: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isFolded ? 0 : 90))
                        .foregroundStyle(BrandUI.textSecondary)

                    Text(group.task?.name ?? "No Task")
                        .font(BrandUI.bodyFont.weight(.medium))
                        .foregroundStyle(
                            group.task == nil ? BrandUI.textSecondary : BrandUI.bone)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(group.meetings.count)")
                        .font(BrandUI.machineFont(size: 12))
                        .foregroundStyle(BrandUI.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isFolded ? "Shows its meetings" : "Hides its meetings")

            Spacer(minLength: 8)

            if let task = group.task {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([task.transcripts])
                }
                .font(.caption)
                .opacity(isHovering ? 1 : 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(BrandUI.hairline.opacity(0.35))
        .onHover { isHovering = $0 }
    }
}

private struct MeetingRow: View {
    let meeting: MeetingSummary
    /// `audio until fri 14:02`, `audio kept`, or nil when there is none.
    let audioNote: String?
    /// `transcribe again with ▸`, or why it is off, or that it is running.
    let again: MeetingsListModel.Again
    /// where it can be filed, or nil when it cannot be.
    let tasks: [MeetingTask]?
    let file: (MeetingTask?) -> Void
    let transcribeAgain: (SpeechModel) -> Void
    let deleteAudio: () -> Void
    let delete: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 8) {
                Text(
                    meeting.started.formatted(
                        date: .abbreviated,
                        time: .shortened
                    )
                )
                .foregroundStyle(BrandUI.textPrimary)

                separator
                Text(MeetingApps.displayName(meeting.app))
                    .foregroundStyle(BrandUI.textSecondary)
                    .lineLimit(1)

                separator
                Text(meeting.duration.spoken)
                    .font(BrandUI.machineFont(size: 12))
                    .foregroundStyle(BrandUI.textSecondary)

                separator
                Text(completeness.text)
                    .foregroundStyle(completeness.tint)

                // the audio is on this mac for a while yet: said on the
                // row, so nobody has to go looking to know it is there.
                if let audioNote {
                    separator
                    Text(audioNote)
                        .foregroundStyle(BrandUI.textSecondary)
                        .lineLimit(1)
                }

                // a rerun takes minutes, and nothing else on the row says
                // it is happening.
                if again == .running {
                    separator
                    Text("Transcribing again…")
                        .foregroundStyle(BrandUI.textSecondary)
                        .lineLimit(1)
                }
            }
            .font(BrandUI.bodyFont)

            Spacer(minLength: 8)

            // actions appear on hover: a list that grows for years should
            // not be a wall of buttons.
            HStack(spacing: 6) {
                Button("Open", action: open)
                    .help("Open the transcript")
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [meeting.fileURL]
                    )
                }
                fileAction
                againAction
                if audioNote != nil {
                    Button("Delete Audio Now", action: deleteAudio)
                        .help("The transcript stays")
                }
                Button("Delete", action: delete)
            }
            .font(.caption)
            .opacity(isHovering ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var fileAction: some View {
        if let tasks {
            Menu("File Under") {
                ForEach(tasks) { task in
                    Button(task.name) { file(task) }
                        .disabled(task == meeting.task)
                }
                if meeting.task != nil {
                    Divider()
                    Button("No Task") { file(nil) }
                }
            }
            .fixedSize()
            .help("Moves the transcript to the task's context/meetings folder")
        }
    }

    /// while the audio is kept, the models to read it again with. off, it
    /// says why beside itself, so the row never has a dead button.
    @ViewBuilder
    private var againAction: some View {
        switch again {
        case .none:
            EmptyView()
        case .offer(let models):
            Menu("Transcribe Again With") {
                ForEach(models, id: \.self) { model in
                    Button(model.shortName) { transcribeAgain(model) }
                }
            }
            .help("Read the kept audio again; the transcript is replaced")
        case .wait(let why):
            Text(why)
                .foregroundStyle(BrandUI.textSecondary)
            Menu("Transcribe Again With") {}
                .disabled(true)
        case .running:
            Menu("Transcribe Again With") {}
                .disabled(true)
        }
    }

    /// the file *is* the artifact (ADR 0040), so this hands it to whatever
    /// markdown app the user already has — there is no reader of our own to
    /// keep. a file renamed since the folder was read reveals where it was,
    /// rather than being a click that does nothing.
    private func open() {
        guard !NSWorkspace.shared.open(meeting.fileURL) else { return }

        let stillThere = FileManager.default.fileExists(
            atPath: meeting.fileURL.path(percentEncoded: false)
        )
        NSWorkspace.shared.activateFileViewerSelecting([
            stillThere
                ? meeting.fileURL
                : meeting.fileURL.deletingLastPathComponent()
        ])
    }

    private var separator: some View {
        Text("·")
            .foregroundStyle(BrandUI.textSecondary)
            .accessibilityHidden(true)
    }

    /// SPEC §4 for recordings: one with holes in it is never handed back
    /// looking whole, so anything short of complete is drawn in attention.
    private var completeness: (text: String, tint: Color) {
        if meeting.recovered {
            return ("Recovered", BrandUI.attention)
        }
        if meeting.gapCount > 0 {
            return (
                meeting.gapCount == 1 ? "1 gap" : "\(meeting.gapCount) gaps",
                BrandUI.attention
            )
        }
        if !meeting.complete {
            return ("Incomplete", BrandUI.attention)
        }
        return ("Complete", BrandUI.textSecondary)
    }
}

#Preview("meetings") {
    MeetingsBrowserView(
        viewModel: MeetingsListModel {
            [
                MeetingSummary(
                    fileURL: URL(
                        fileURLWithPath:
                            "/tmp/2026-08-29-1402-zoom.md"
                    ),
                    app: "zoom",
                    started: .now,
                    duration: .seconds(6120),
                    complete: true,
                    gapCount: 0,
                    recovered: false
                ),
                MeetingSummary(
                    fileURL: URL(
                        fileURLWithPath:
                            "/tmp/2026-08-28-0930-chrome.md"
                    ),
                    app: "chrome",
                    started: .now.addingTimeInterval(-90000),
                    duration: .seconds(720),
                    complete: false,
                    gapCount: 2,
                    recovered: false
                ),
            ]
        }
    )
    .frame(width: 800, height: 330)
    .background(BrandUI.windowBg)
    .font(BrandUI.bodyFont)
    .brandTinted()
    .controlSize(.small)
    .preferredColorScheme(.dark)
}
