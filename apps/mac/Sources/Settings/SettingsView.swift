import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// the main window's sidebar. the library is what muninn has kept — other
/// people's words and your own, which ADR 0022 keeps apart on purpose, and
/// the words it was taught — and settings is how it behaves.
enum MainSection: String, CaseIterable, Identifiable {
    case meetings
    case dictations
    case dictionary
    case dictationSettings
    case meetingSettings
    case general

    var id: String { rawValue }

    static let library: [MainSection] = [.meetings, .dictations, .dictionary]
    static let settings: [MainSection] = [.dictationSettings, .meetingSettings, .general]

    var title: String {
        switch self {
        case .meetings: "Meetings"
        case .dictations: "Dictations"
        case .dictionary: "Dictionary"
        case .dictationSettings: "Dictation"
        case .meetingSettings: "Meeting Recording"
        case .general: "General"
        }
    }

    var systemImage: String {
        switch self {
        case .meetings: "person.2.wave.2"
        case .dictations: "text.bubble"
        case .dictionary: "character.book.closed"
        case .dictationSettings: "waveform"
        case .meetingSettings: "record.circle"
        case .general: "gearshape"
        }
    }
}

/// the two piles a history page can show.
private enum HistorySegment {
    case dictations
    case meetings
}

struct SettingsView: View {
    @ObservedObject private var coordinator: DictationCoordinator
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var dictionaryStore: DictionaryStore
    @StateObject private var loginItem = LoginItemController()
    @StateObject private var archive = ArchiveSettingsModel()
    @StateObject private var browser = ArchiveBrowserViewModel()
    @StateObject private var meetings: MeetingsListModel

    private let modelStore: ModelStore

    @State private var selection: MainSection = .meetings
    @State private var installedModels: [InstalledModel] = []
    @State private var pendingModelRemoval: SpeechModel?
    @State private var pendingArchiveWipe = false
    @State private var modelStoreMessage: String?
    @State private var showsRemoval = false
    @State private var timings: TimelineSummary?
    /// lit for a quarter second every time the bound key is pressed.
    @State private var keyChipLit = false
    @FocusState private var searchFocused: Bool

    /// `meetingsLoader` is left open on purpose: this pane knows how to draw
    /// the meetings folder, not where it is or how to read it.
    init(
        coordinator: DictationCoordinator,
        meetingsLoader: @escaping () -> [MeetingSummary] = { [] }
    ) {
        let settings = coordinator.settings

        _coordinator = ObservedObject(wrappedValue: coordinator)
        let spool = MeetingSpool()
        _meetings = StateObject(
            wrappedValue: MeetingsListModel(
                setAsideFolder: spool.unreadableFolder,
                countSetAside: { spool.unreadableCount() },
                tryAgain: { await coordinator.meetings.coordinator.tryAgainSetAside() },
                keptAudio: KeptAudio(),
                installedModels: { ModelFiles.installed() },
                transcribeAgain: { transcript, model in
                    Task { @MainActor in
                        await coordinator.meetings.coordinator.transcribeAgain(
                            transcript, with: model)
                    }
                },
                tasks: { coordinator.meetingTasks },
                file: { try coordinator.file($0, under: $1) },
                load: meetingsLoader
            )
        )
        _settings = ObservedObject(wrappedValue: settings)
        _dictionaryStore = ObservedObject(
            wrappedValue: coordinator.dictionaryStore
        )
        modelStore = ModelStore(
            activeVersion: { coordinator.activeDictationModel }
        )
    }

    var body: some View {
        NavigationSplitView {
            List {
                Section("Library") {
                    ForEach(MainSection.library) { sidebarRow($0) }
                }
                Section("Settings") {
                    ForEach(MainSection.settings) { sidebarRow($0) }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Group {
                switch selection {
                // the lists fill the window; a settings page scrolls when
                // the window is shorter than it.
                case .meetings, .dictations:
                    page(for: selection)
                case .dictionary, .dictationSettings, .meetingSettings, .general:
                    ScrollView {
                        page(for: selection)
                            .padding(.top, 12)
                    }
                }
            }
            .frame(minWidth: 800, minHeight: 620)
            .navigationTitle(selection.title)
            // the title sits on the page, not on a strip of its own.
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .brandGlassWindow()
        .foregroundStyle(BrandUI.textPrimary)
        .font(BrandUI.bodyFont)
        .brandTinted()
        .controlSize(.small)
        .preferredColorScheme(.dark)
        .onAppear {
            // an LSUIElement app opening its settings scene may not be the
            // active app, which would leave the window behind everything.
            NSApp.activate(ignoringOtherApps: true)
            loginItem.refresh()
            refreshInstalledModels()
            // read from disk on open: counts have to be the number of things
            // that exist, not a number this pane remembered.
            archive.refresh()
            browser.reload()
            meetings.reload()
            meetings.isRecording = coordinator.meetings.isRecording
            meetings.transcribingAgain = coordinator.meetings.transcribingAgain
            timings = coordinator.timingsSummary()
        }
        // the rows say what the coordinator is doing: no rerun while a
        // meeting is recorded, one at a time, and the one that is running.
        // a rerun that has finished has changed its file and its audio.
        .onChange(of: coordinator.meetings.isRecording) { _, recording in
            meetings.isRecording = recording
        }
        .onChange(of: coordinator.meetings.transcribingAgain) { _, transcript in
            meetings.transcribingAgain = transcript
            if transcript == nil {
                meetings.reload()
            }
        }
        .onChange(of: selection) { _, section in
            switch section {
            case .meetings: meetings.reload()
            case .dictations: browser.reload()
            case .general: timings = coordinator.timingsSummary()
            case .dictionary, .dictationSettings, .meetingSettings: break
            }
        }
        .onChange(of: coordinator.enginePreparationState) { _, state in
            if state == .ready || state == .failed {
                refreshInstalledModels()
            }
        }
        .sheet(isPresented: $showsRemoval) {
            RemovalView()
                // a minimum, not a height: at rest the sheet is the size it
                // always was, and a failure that has more to say makes it
                // taller instead of pushing cancel off the bottom.
                .frame(width: 480)
                .frame(minHeight: 500)
        }
        .alert(item: $pendingModelRemoval) { version in
            Alert(
                title: Text(removalTitle(version)),
                message: Text(removalMessage(version)),
                primaryButton: .destructive(Text("Remove Download")) {
                    removeDownload(version)
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        // the archive is the one thing here that does not come back: the file
        // is unlinked, not trashed, so the wipe asks first.
        .alert(
            "Delete everything you’ve dictated?",
            isPresented: $pendingArchiveWipe
        ) {
            Button("Delete All", role: .destructive) {
                archive.deleteEverything()
                browser.reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                ArchiveSettingsModel.wipeWarning(
                    count: browser.items.count,
                    // reload() reverses to newest-first, so the last row is
                    // the oldest thing in the file.
                    oldest: browser.items.last?.startedAt
                )
            )
        }
    }

    // MARK: - chrome

    private var setupIssues: [SetupIssue] {
        SetupHealth.issues(
            permissions: coordinator.permissions,
            speechModelFailed:
                coordinator.enginePreparationState == .failed
        )
    }

    /// names what's missing, then hands back to onboarding — the one place
    /// that knows how to ask macOS for any of it.
    private var setupBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(setupIssues) { issue in
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title)
                        .font(BrandUI.bodyFont.weight(.medium))
                        .foregroundStyle(BrandUI.attention)

                    Text(issue.detail)
                        .font(.caption)
                        .foregroundStyle(BrandUI.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }

            Button("Finish Setup") {
                coordinator.runOnboardingAgain()
            }
            .buttonStyle(.plain)
            .foregroundStyle(BrandUI.bone)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(BrandUI.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    // MARK: - dictation

    private var dictationTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            // only when something is actually wrong: three permanent green
            // ticks would teach you to stop reading it. it lives on the
            // pane you land on, because a broken permission outranks
            // whatever you came for.
            if !setupIssues.isEmpty {
                setupBanner
                rowDivider
            }

            hotkeyRow
            rowDivider
            DictationOptionRow(
                option: .preRoll,
                settings: settings
            )
            rowDivider
            DictationOptionRow(
                option: .soundFeedback,
                settings: settings
            )
            rowDivider
            PipelineView(coordinator: coordinator, settings: settings)
            rowDivider
            engineEditor
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 20)
    }

    private var hotkeyRow: some View {
        HStack(alignment: .top, spacing: 16) {
            // hold, double-tap lock and esc all ship; until this line, the
            // only way to find them was to do one by accident.
            SettingsRowLabel(
                "Key",
                explanation: HotkeyBinding.gestureExplanation
            )

            Spacer(minLength: 8)

            // the chip is the control — it and a picker beside it showed the
            // same value twice.
            Menu {
                ForEach(HotkeyBinding.supported) { binding in
                    Button(binding.displayName) {
                        _ = coordinator.rebindHotkey(to: binding)
                    }
                    // a modifier the meeting shortcut holds would start a
                    // take every time the shortcut is pressed.
                    .disabled(
                        settings.meetingShortcut?
                            .refusal(againstDictationKey: binding) != nil)
                }
            } label: {
                HStack(spacing: 5) {
                    KeyChip(
                        settings.dictationHotkey.displayName,
                        isActive: keyChipLit
                    )
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(BrandUI.textSecondary)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Dictation key")
            .accessibilityHint(HotkeyBinding.gestureExplanation)
        }
        // the same press setup listens to. hold the key with this pane open
        // and the chip answers, so "i hold fn and nothing happens" is a
        // five-second self-diagnosis instead of a support thread.
        .task(id: coordinator.hotkeyDetection) {
            guard coordinator.hotkeyDetection != nil else {
                return
            }
            keyChipLit = true
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                // a press that lands mid-pulse owns the chip from here.
                return
            }
            keyChipLit = false
        }
    }

    private var engineEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Speech model")
                    .font(BrandUI.bodyFont.weight(.medium))

                Spacer(minLength: 12)

                Text("What turns your voice into words. On this Mac, always.")
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
            }

            // the picker is the list (ADR 0039): the tradeoff is the
            // decision, so it goes on the control.
            ModelChooserView(
                selection: $settings.dictationModel,
                active: coordinator.activeDictationModel,
                preparation: coordinator.enginePreparationState,
                installed: installedModels,
                onRetry: { coordinator.retryEnginePrewarm() }
            )

            // storage is one quiet line, not a button per row.
            HStack(spacing: 12) {
                Text("One download serves dictation and meetings.")
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)

                Spacer(minLength: 8)

                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [AppIdentity.sharedModelDirectory]
                    )
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)

                if installedModels.contains(where: \.isDownloaded) {
                    Menu("Remove a Download…") {
                        ForEach(
                            installedModels.filter(\.isDownloaded)
                        ) { model in
                            Button(
                                "\(model.version.shortName) · "
                                    + model.onDiskSize
                            ) {
                                pendingModelRemoval = model.version
                            }
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
                    .fixedSize()
                }
            }

            if let modelStoreMessage {
                Text(modelStoreMessage)
                    .font(.caption)
                    .foregroundStyle(BrandUI.bone)
            }

            if let message = coordinator.engineSwitchMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(BrandUI.bone)
            }
        }
    }

    // MARK: - dictionary

    private var dictionaryTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            // the pane used to open with an unlabelled grid, so the two
            // rules it already keeps — whole words, any capitalisation —
            // were things you found out by being confused.
            Text("When Muninn hears the word on the left, it writes the one on the right. Whole words only, capitals don’t matter — this still applies with cleanup off.")
                .font(.system(size: 11))
                .foregroundStyle(BrandUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            DictionaryEditor(
                store: dictionaryStore,
                settings: settings,
                dictations: browser.items
            )
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 20)
    }

    // MARK: - history

    /// list first: the two things anyone comes here for are "fix a word
    /// in something i said" and "delete something i said". keeping-or-not
    /// is a footer, because it's set once and never looked at again.
    /// drawn by hand rather than by the list's own selection, which only
    /// knows the system accent: a build without an asset catalog has no
    /// bone to give it, and a blue row is the one thing here not in the
    /// palette.
    private func sidebarRow(_ section: MainSection) -> some View {
        let isSelected = section == selection
        return Button {
            selection = section
        } label: {
            Label(section.title, systemImage: section.systemImage)
                .foregroundStyle(isSelected ? BrandUI.bonePale : BrandUI.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? BrandUI.bone.opacity(0.18) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func page(for section: MainSection) -> some View {
        switch section {
        case .meetings: historyPage(.meetings)
        case .dictations: historyPage(.dictations)
        case .dictionary: dictionaryTab
        case .dictationSettings: dictationTab
        case .meetingSettings: meetingsTab
        case .general: generalTab
        }
    }

    private func historyPage(_ historySegment: HistorySegment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Spacer(minLength: 8)

                historySearchField(historySegment)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 10)

            // there is no menu bar to hang a Find item on, so ⌘F is a button
            // with nothing to look at.
            Button("Find in History") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)

            switch historySegment {
            case .dictations:
                ArchiveBrowserView(
                    viewModel: browser,
                    fixAWord: { coordinator.openWordFixer(for: $0) }
                )
                .frame(minHeight: 330, maxHeight: .infinity)
            case .meetings:
                MeetingsBrowserView(viewModel: meetings)
                    .frame(minHeight: 330, maxHeight: .infinity)
            }

            rowDivider
                .padding(.horizontal, 24)

            switch historySegment {
            case .dictations: dictationsFooter
            case .meetings: meetingsFooter
            }
        }
        .padding(.top, 8)
    }

    /// one field for two piles: each model owns its own query, so switching
    /// segments leaves the other search where you left it.
    @ViewBuilder
    private func historySearchField(_ historySegment: HistorySegment) -> some View {
        switch historySegment {
        case .dictations:
            // "what you said" is dictation language on purpose — the other
            // pile holds other people's words.
            searchField("Search what you said", text: $browser.query)
        case .meetings:
            searchField("Search the meetings", text: $meetings.query)
        }
    }

    private func searchField(
        _ prompt: String,
        text: Binding<String>
    ) -> some View {
        TextField("", text: text, prompt: Text(prompt))
            .textFieldStyle(.roundedBorder)
            .frame(width: 220)
            .focused($searchFocused)
            // esc empties the field rather than leaving you to select and
            // delete what you typed.
            .onExitCommand { text.wrappedValue = "" }
            .accessibilityLabel(prompt)
    }

    private var dictationsFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Toggle(
                    "Keep new dictations",
                    isOn: $settings.keepDictations
                )
                .brandToggleStyle()
                .font(BrandUI.bodyFont)

                Spacer(minLength: 8)

                // a count beside a failed read would be a number this pane
                // cannot stand behind, so it offers the file instead.
                if browser.failure == nil {
                    Text(keptCount)
                        .font(.caption)
                        .foregroundStyle(BrandUI.textSecondary)
                } else {
                    Button("Show in Finder") {
                        showInFinder(browser.archiveURL)
                    }
                }

                Button("Delete All") {
                    pendingArchiveWipe = true
                }
                // an archive the app could not read is not one it may erase.
                // with history off the list is empty but the press log is
                // not, and this is the only button that wipes it.
                .disabled(
                    (browser.items.isEmpty && !archive.hasAnythingToDelete)
                        || browser.failure != nil
                )
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            // the list above already says this; twice in one pane reads like
            // two different problems.
            if browser.failure == nil, let failure = archive.failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(BrandUI.attention)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 10)
            }
        }
    }

    /// no keep-or-not switch here: a meeting's transcript is kept until you
    /// delete it, and the folder it lives in is the whole feature. its audio
    /// has a setting of its own, in the meetings tab.
    private var meetingsFooter: some View {
        HStack(spacing: 12) {
            Text(meetingsCount)
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)

            Spacer(minLength: 8)

            Button("Show Folder in Finder") {
                showInFinder(
                    settings.meetingsFolder
                        .appendingPathComponent("meetings", isDirectory: true)
                )
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    /// while a search is on the count says both numbers: what you are looking
    /// at, and what `delete all` beside it would still take.
    private var keptCount: String {
        let kept = browser.items.count
        if browser.isSearching {
            return "\(browser.filtered.count) of \(kept) kept"
        }
        return kept == 1 ? "1 kept" : "\(kept) kept"
    }

    private var meetingsCount: String {
        let all = meetings.items.count
        if meetings.isSearching {
            return "\(meetings.filtered.count) of \(all) meetings"
        }
        return all == 1 ? "1 meeting" : "\(all) meetings"
    }

    // MARK: - meetings

    private var meetingsTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            meetingModelEditor
            rowDivider
            MeetingShortcutRow(settings: settings, coordinator: coordinator)
            rowDivider
            meetingsFolderRow
            rowDivider
            tasksFolderRow
            rowDivider
            meetingAudioRow
            rowDivider
            meetingHookRow
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 20)
    }

    /// the same cards dictation uses — each job picks its own model, and the
    /// card states the consequence (ADR 0040).
    private var meetingModelEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Meeting model")
                    .font(BrandUI.bodyFont.weight(.medium))

                Spacer(minLength: 12)

                Text("What listens in meetings. On this Mac, always.")
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
            }

            MeetingModelChooserView(
                selection: $settings.meetingModel,
                installed: coordinator.installedMeetingModels,
                downloading: coordinator.meetingModelDownloads
            )
        }
    }

    private var meetingsFolderRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Save meetings in")
                    .font(BrandUI.bodyFont.weight(.medium))

                Text(tildePath(settings.meetingsFolder))
                    .font(BrandUI.machineFont(size: 12))
                    .foregroundStyle(BrandUI.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                // the other thing the app cannot do for you: a folder that
                // syncs uploads other people's words, and nothing here can
                // stop it. saying so beats letting it happen quietly.
                if AppSettings.syncsToICloud(settings.meetingsFolder) {
                    Text("This folder syncs to iCloud — meetings will leave the Mac.")
                        .font(.caption)
                        .foregroundStyle(BrandUI.textSecondary)
                }
            }

            Spacer(minLength: 8)

            Button("Change…", action: chooseMeetingsFolder)

            Button("Show in Finder") {
                showInFinder(settings.meetingsFolder)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(BrandUI.textSecondary)
        }
    }

    /// nothing about tasks shows anywhere until this is picked.
    private var tasksFolderRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Your tasks are in")
                    .font(BrandUI.bodyFont.weight(.medium))

                Text(settings.tasksFolder.map(tildePath) ?? "No folder picked")
                    .font(BrandUI.machineFont(size: 12))
                    .foregroundStyle(BrandUI.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Text("Each folder in it is a task. A meeting filed under one is saved in its context/meetings folder.")
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Choose…", action: chooseTasksFolder)

            if settings.tasksFolder != nil {
                Button("Clear") {
                    settings.tasksFolder = nil
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)
            }
        }
    }

    /// ADR 0048: the audio waits a while after the transcript, so a file
    /// that looks wrong can be checked or read again, then goes by itself.
    /// read when a meeting starts, like the folder and the model.
    private var meetingAudioRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Keep meeting audio")
                    .font(BrandUI.bodyFont.weight(.medium))

                Text(settings.keepMeetingAudio.caption)
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Picker("Keep meeting audio", selection: $settings.keepMeetingAudio) {
                ForEach(KeepMeetingAudio.allCases) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    private var meetingHookRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("After a meeting is saved, run")
                        .font(BrandUI.bodyFont.weight(.medium))

                    Text(settings.meetingHook.map(tildePath) ?? "Nothing")
                        .font(BrandUI.machineFont(size: 12))
                        .foregroundStyle(BrandUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                Button("Choose…", action: chooseMeetingHook)

                if settings.meetingHook != nil {
                    Button("Clear") {
                        settings.meetingHook = nil
                        settings.meetingHookLastRunAt = nil
                        settings.meetingHookLastRunLabel = nil
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
                }
            }

            // a hook that failed silently is a hook nobody can fix, so the
            // last run stays on the row until the next one replaces it.
            if let ranAt = settings.meetingHookLastRunAt {
                HStack(spacing: 6) {
                    Text(
                        "Last run: "
                            + ranAt.formatted(
                                .relative(presentation: .named)
                            )
                            + " · "
                            + (settings.meetingHookLastRunLabel ?? "ok")
                    )
                    .font(.caption)
                    .foregroundStyle(
                        hookFailed ? BrandUI.attention : BrandUI.textSecondary
                    )

                    if hookFailed {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(BrandUI.textSecondary)
                            .accessibilityHidden(true)

                        Button("Open Log", action: openHooksLog)
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(BrandUI.bone)
                    }
                }
            }

            Text(
                "Gets the transcript path as $1 and the same details as "
                    + "JSON on stdin."
            )
            .font(.caption)
            .foregroundStyle(BrandUI.textSecondary)
        }
    }

    private var hookFailed: Bool {
        guard let label = settings.meetingHookLastRunLabel else {
            return false
        }
        return label != "ok"
    }

    private func chooseMeetingsFolder() {
        let panel = NSOpenPanel()
        panel.title = "Save Meetings In"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.meetingsFolder

        guard panel.runModal() == .OK, let folder = panel.url else {
            return
        }
        settings.meetingsFolder = folder
    }

    private func chooseTasksFolder() {
        let panel = NSOpenPanel()
        panel.title = "Your Tasks Are In"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.tasksFolder

        guard panel.runModal() == .OK, let folder = panel.url else {
            return
        }
        settings.tasksFolder = folder
    }

    /// any file: the hook is whatever you can run — a shell script, a
    /// binary, a shortcut wrapper. filtering by type would only be a guess
    /// about someone else's toolchain.
    private func chooseMeetingHook() {
        let panel = NSOpenPanel()
        panel.title = "After a Meeting Is Saved, Run"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = settings.meetingHook?.deletingLastPathComponent()

        guard panel.runModal() == .OK, let hook = panel.url else {
            return
        }
        settings.meetingHook = hook
        settings.meetingHookLastRunAt = nil
        settings.meetingHookLastRunLabel = nil
    }

    /// everything the hook printed, in one file beside everything else this
    /// app keeps.
    private func openHooksLog() {
        let log = AppIdentity.supportDirectory
            .appendingPathComponent("hooks.log", isDirectory: false)
        if !NSWorkspace.shared.open(log) {
            showInFinder(log)
        }
    }

    private func tildePath(_ url: URL) -> String {
        (url.path(percentEncoded: false) as NSString)
            .abbreviatingWithTildeInPath
    }

    /// revealing something that isn't there yet opens nothing at all, which
    /// is a button that looks broken. walk up to the nearest folder that
    /// does exist — the meetings folder is made on the first recording.
    private func showInFinder(_ url: URL) {
        var target = url
        while target.pathComponents.count > 1,
              !FileManager.default.fileExists(
                  atPath: target.path(percentEncoded: false)
              ) {
            target = target.deletingLastPathComponent()
        }
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    // MARK: - general

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            SettingsToggleRow(
                "Launch at login",
                explanation: "Starts Muninn when you sign in.",
                isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                )
            )

            if let message = loginItem.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)
            }

            rowDivider

            numbersDashboard

            // leaving lives here, under its own name — it sat inside the
            // history pane as "remove everything…" and nobody could find it.
            if Capabilities.current.canUninstall {
                rowDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Leaving?")
                            .font(BrandUI.bodyFont.weight(.medium))
                        Text("Removes what's on this Mac, piece by piece.")
                            .font(BrandUI.bodyFont)
                            .foregroundStyle(BrandUI.textSecondary)
                    }

                    Spacer(minLength: 8)

                    Button("Remove Muninn…") {
                        showsRemoval = true
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 20)
    }

    /// the numbers, visible. "copy timings" used to be a button whose output
    /// you could only see by pasting it somewhere; the claim it carries now
    /// has a face, and the copy button ships the full report underneath it.
    private var numbersDashboard: some View {
        VStack(alignment: .leading, spacing: 12) {
            BrandSectionHeader("The Numbers")

            HStack(alignment: .top, spacing: 36) {
                statTile(
                    "Words typed",
                    settings.totalWordsDictated.formatted(
                        .number.grouping(.automatic)
                    )
                )
                statTile(
                    "Typical paste",
                    milliseconds(timings?.keyUpToCompletion?.p50)
                )
                statTile(
                    "Worst 1-in-20",
                    milliseconds(timings?.keyUpToCompletion?.p95)
                )
            }

            HStack(spacing: 10) {
                Text(sampleLine)
                    .font(.caption)
                    .foregroundStyle(BrandUI.textSecondary)

                Spacer(minLength: 8)

                if Capabilities.current.canCopyTimings {
                    Button("Copy the Full Report") {
                        coordinator.copyTimings()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(BrandUI.bone)
                }
            }
        }
    }

    private func statTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(BrandUI.machineFont(size: 22, bold: true))
                .foregroundStyle(BrandUI.textPrimary)

            Text(label)
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var sampleLine: String {
        guard let timings, timings.sampleSize > 0 else {
            return "No delivered pastes measured yet — dictate something."
        }
        if timings.sampleSize == 1 {
            return "Measured over 1 delivered paste on this Mac."
        }
        return """
            Measured over \(timings.sampleSize) delivered pastes on this Mac.
            """
    }

    private func milliseconds(_ duration: Duration?) -> String {
        guard let duration else {
            return "—"
        }
        return "\(Int(duration.inMilliseconds.rounded())) ms"
    }

    private func refreshInstalledModels() {
        installedModels = modelStore.installedModels()
    }

    private func removalTitle(_ version: SpeechModel) -> String {
        version == coordinator.activeDictationModel
            ? "Remove the model you dictate with?"
            : "Remove the \(version.shortName) download?"
    }

    /// what removing it costs, for whichever job uses it, and who else
    /// reads the same file.
    private func removalMessage(_ version: SpeechModel) -> String {
        var lines: [String] = []
        if version == coordinator.activeDictationModel {
            lines.append(
                "Dictation stops working until it downloads again. It "
                    + "downloads the next time you dictate, or when you "
                    + "pick it here."
            )
        }
        if version == settings.meetingModel {
            lines.append("Meetings need it too. It downloads again before the next one.")
        }
        if lines.isEmpty {
            lines.append("It downloads again if you pick it.")
        }
        if version.family == .parakeet {
            lines.append(
                "Other apps that use FluidAudio models, like Hex, share "
                    + "this download and may fetch it again too."
            )
        }
        return lines.joined(separator: " ")
    }

    /// the filesystem goes first. unloading the engine up front meant a
    /// failed delete left you with nothing loaded, the model still on
    /// disk, and no idea why — so a failure here must cost nothing.
    private func removeDownload(_ version: SpeechModel) {
        let decision: ModelRemovalDecision
        do {
            decision = try modelStore.remove(version)
            modelStoreMessage = nil
        } catch {
            modelStoreMessage = error.localizedDescription
            refreshInstalledModels()
            return
        }

        refreshInstalledModels()
        coordinator.modelWasRemoved()

        guard decision.requiresRepreparation else {
            return
        }

        Task { @MainActor in
            await coordinator.prepareForActiveModelRemoval(version)
        }
    }
}

/// a decoded import, held between the panel closing and the answer to "add
/// or replace?" — not one byte is written while this is set.
private struct PendingImport {
    let entries: [DictionaryEntry]
    let existingCount: Int
}

private struct DictionaryEditor: View {
    @ObservedObject var store: DictionaryStore
    @ObservedObject var settings: AppSettings
    /// handed in, never re-read: the history pane already holds them.
    let dictations: [Dictation]

    @State private var selection: Set<UUID> = []
    @State private var message: String?
    @State private var pendingImport: PendingImport?
    @State private var suggestions: [RecurringMishearings.Candidate] = []
    @State private var drafts: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // nothing when there is nothing: an empty section above the
            // table would be a row of chrome asking about no words.
            if !suggestions.isEmpty {
                suggestionSection
            }

            Table(store.entries, selection: $selection) {
                TableColumn("Wrong") { entry in
                    DictionaryCellEditor(
                        value: entry.wrong,
                        prompt: "Wrong"
                    ) {
                        store.updateWrong(id: entry.id, wrong: $0)
                    }
                }

                TableColumn("Right") { entry in
                    HStack(spacing: 6) {
                        DictionaryCellEditor(
                            value: entry.right,
                            prompt: "Right"
                        ) {
                            store.updateRight(id: entry.id, right: $0)
                        }
                        // a row the app added is still yours: the mark only
                        // says where it came from. an edit makes it plainly
                        // yours and the mark goes.
                        if entry.learned {
                            Text("Learned")
                                .font(.caption)
                                .foregroundStyle(BrandUI.textSecondary)
                                .help("Muninn added this after you fixed the same word twice. Remove it and it won’t come back.")
                            // one click, and the same never-again as the
                            // menu's undo: the store remembers the pair.
                            Button {
                                selection.remove(entry.id)
                                store.remove(id: entry.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(BrandUI.textSecondary)
                            .help("Remove it. Muninn won’t learn it again.")
                            .accessibilityLabel("Undo learned: \(entry.right)")
                        }
                    }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .background(BrandUI.windowBg.opacity(0.55))
            .frame(minWidth: 420, minHeight: 190)
            .overlay {
                if store.entries.isEmpty {
                    // an unreadable file is not an empty dictionary, and
                    // must never be invited to look like one.
                    Text(store.lastFailure ?? "Teach Muninn a word.")
                        .font(.caption)
                        .foregroundStyle(
                            store.lastFailure == nil
                                ? BrandUI.textSecondary
                                : BrandUI.bone
                        )
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }
            }

            HStack(spacing: 8) {
                Button {
                    let entry = DictionaryEntry(wrong: "", right: "")
                    if store.add(entry) {
                        selection = [entry.id]
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(BrandUI.bone)
                .help("Add row")
                .accessibilityLabel("Add dictionary entry")

                Button {
                    for id in selection {
                        store.remove(id: id)
                    }
                    selection.removeAll()
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(BrandUI.textSecondary)
                .disabled(selection.isEmpty)
                .accessibilityLabel("Remove selected dictionary entries")
                .help("Delete selected row")

                Spacer()

                Button("Import", action: importDictionary)
                    .buttonStyle(.plain)
                    .foregroundStyle(BrandUI.textSecondary)
                Button("Export", action: exportDictionary)
                    .buttonStyle(.plain)
                    .foregroundStyle(BrandUI.textSecondary)
            }
            .padding(.horizontal, 2)
            .padding(.top, 2)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(BrandUI.bone)
            }

            // a dictionary that failed to load, import or save used to
            // look exactly like an empty one. the store says which.
            if let failure = store.lastFailure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(BrandUI.bone)
            }
        }
        .alert(
            "Add these to your dictionary, or replace it?",
            isPresented: Binding(
                get: { pendingImport != nil },
                set: { presented in
                    if !presented {
                        pendingImport = nil
                    }
                }
            ),
            presenting: pendingImport
        ) { pending in
            // ⏎ adds. the safe answer is the one your hands already have.
            Button("Add to Mine") { addImport(pending) }
                .keyboardShortcut(.defaultAction)
            Button("Replace", role: .destructive) {
                replaceWithImport(pending)
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(
                """
                The file has \(words(pending.entries.count)). You’ve taught \
                Muninn \(words(pending.existingCount)).
                """
            )
        }
        // on appear only. this reads every kept dictation, and it is not a
        // thing to do on a keystroke.
        .onAppear(perform: refreshSuggestions)
    }

    /// It asks rather than asserts: the app genuinely cannot tell "swiggy"
    /// (right) from "kunur" (wrong), and nothing here is added for you.
    private var suggestionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandSectionHeader("Did It Get These Right?")

            Text("Words you said more than once that Muninn doesn’t know. Teach it the ones it got wrong.")
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(suggestions) { candidate in
                suggestionRow(candidate)
            }
        }
        .padding(.bottom, 6)
    }

    private func suggestionRow(
        _ candidate: RecurringMishearings.Candidate
    ) -> some View {
        HStack(spacing: 8) {
            Text("Heard “\(candidate.heard)”")
                .font(BrandUI.machineFont(size: 12))
                .foregroundStyle(BrandUI.bonePale)

            Text("· \(candidate.count) times")
                .font(.caption)
                .foregroundStyle(BrandUI.textSecondary)

            TextField(
                "What you meant",
                text: Binding(
                    get: { draft(for: candidate) },
                    set: { drafts[candidate.heard] = $0 }
                )
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 150)
            .onSubmit { teach(candidate) }

            Button("Save") { teach(candidate) }
                .buttonStyle(.plain)
                .foregroundStyle(BrandUI.bone)
                .disabled(
                    draft(for: candidate)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
                )

            Button("Not a Mistake") { dismiss(candidate) }
                .buttonStyle(.plain)
                .foregroundStyle(BrandUI.textSecondary)

            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
    }

    /// a word you spelled out loud near it is the answer you already gave —
    /// the field opens with it.
    private func draft(
        for candidate: RecurringMishearings.Candidate
    ) -> String {
        drafts[candidate.heard] ?? candidate.spelledOut ?? ""
    }

    private func teach(_ candidate: RecurringMishearings.Candidate) {
        let right = draft(for: candidate)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !right.isEmpty,
              store.add(wrong: candidate.heard, right: right) else {
            return
        }
        drafts[candidate.heard] = nil
        suggestions.removeAll { $0.heard == candidate.heard }
    }

    private func dismiss(_ candidate: RecurringMishearings.Candidate) {
        settings.dismissSuggestion(candidate.heard)
        suggestions.removeAll { $0.heard == candidate.heard }
    }

    private func refreshSuggestions() {
        suggestions = RecurringMishearings.scan(
            dictations,
            dictionary: store.entries,
            dismissed: settings.dismissedSuggestions,
            isSuspect: { RecurringMishearings.isSuspect($0) },
            now: Date()
        )
    }

    private func importDictionary() {
        let panel = NSOpenPanel()
        panel.title = "Import Dictionary"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK,
              let sourceURL = panel.url else {
            return
        }

        // a second import must not wear the first one’s receipt.
        message = nil

        guard let imported = store.decodeEntries(from: sourceURL) else {
            // the store publishes the specific reason itself; this is only
            // the fallback for a failure it somehow didn’t record.
            message = store.lastFailure == nil
                ? "Couldn’t import dictionary"
                : nil
            return
        }

        guard !store.entries.isEmpty else {
            // nothing to lose, so nothing to ask.
            guard store.replace(with: imported) else {
                return
            }
            selection.removeAll()
            message = "Added \(words(imported.count))."
            return
        }

        // nothing is written until the alert is answered: "import" is the one
        // word on this row that does not sound like "delete everything".
        pendingImport = PendingImport(
            entries: imported,
            existingCount: store.entries.count
        )
    }

    private func addImport(_ pending: PendingImport) {
        guard let result = store.merge(pending.entries) else {
            return
        }
        selection.removeAll()
        message = "Added \(words(result.added))."
    }

    private func replaceWithImport(_ pending: PendingImport) {
        let lost = pending.existingCount
        guard store.replace(with: pending.entries) else {
            return
        }
        selection.removeAll()
        message = "Replaced \(words(lost)) with \(pending.entries.count)."
    }

    /// "added 1 word.", not "added 1 words." — the deadpan voice stops being
    /// one the moment it reads like a log line.
    private func words(_ count: Int) -> String {
        count == 1 ? "1 word" : "\(count) words"
    }

    private func exportDictionary() {
        let panel = NSSavePanel()
        panel.title = "Export Dictionary"
        panel.prompt = "Export"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "dictionary.json"

        guard panel.runModal() == .OK,
              let destinationURL = panel.url else {
            return
        }

        guard store.exportJSON(to: destinationURL) else {
            message = store.lastFailure == nil
                ? "Couldn’t export dictionary"
                : nil
            return
        }

        message = nil
    }
}

private struct DictionaryCellEditor: View {
    let value: String
    let prompt: String
    /// false means the store refused the edit, and the cell has to say so by
    /// going back to what is still on disk.
    let onCommit: (String) -> Bool

    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(
        value: String,
        prompt: String,
        onCommit: @escaping (String) -> Bool
    ) {
        self.value = value
        self.prompt = prompt
        self.onCommit = onCommit
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField("", text: $draft, prompt: Text(prompt))
            .labelsHidden()
            .font(BrandUI.bodyFont)
            .textFieldStyle(.plain)
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(BrandUI.hairline)
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { wasFocused, isFocused in
                if wasFocused, !isFocused {
                    commit()
                }
            }
            .onChange(of: value) { _, newValue in
                if !isFocused {
                    draft = newValue
                }
            }
    }

    private func commit() {
        guard draft != value else {
            return
        }
        if !onCommit(draft) {
            draft = value
        }
    }
}
