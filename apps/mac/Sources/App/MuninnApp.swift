import AppKit
import SwiftUI

extension Notification.Name {
    /// Posted by a second copy on its way out, so the copy already living in
    /// the menu bar can say where it is. The bundle id is interpolated
    /// because this is a machine-wide bus: the development build and the
    /// release build must not answer each other.
    static let muninnAlreadyRunning = Notification.Name(
        "\(AppIdentity.bundleID).alreadyRunning"
    )
}

/// a menu-bar app is never "opened" twice — double-clicking it in
/// /Applications sends a reopen to the instance already running. that is the
/// user coming back to us, and the moment to re-verify what we're allowed to do.
@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    var onReopen: (() -> Void)?
    var onTerminate: (() -> NSApplication.TerminateReply)?

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        onReopen?()
        return true
    }

    /// One archive, one spool, one pasteboard. A second copy — the dmg you
    /// opened to see what changed, still running from /Volumes — sweeps the
    /// live meeting spool as an orphan and deletes it out from under the copy
    /// recording into it. `willFinish`, not `didFinish`: the coordinator that
    /// opens the archive, installs the monitors and sweeps the spool is built
    /// when the scene body first runs, so there is nothing here to unwind.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard Capabilities.current.refusesASecondInstance,
              let other = Self.otherRunningCopy()
        else {
            return
        }
        // it cannot say anything itself — it is about to be gone — so the
        // copy that is running draws the pill.
        DistributedNotificationCenter.default().postNotificationName(
            .muninnAlreadyRunning,
            object: nil,
            deliverImmediately: true
        )
        _ = other.activate()
        exit(0)
    }

    /// A copy of this app that is neither this process nor already gone.
    private static func otherRunningCopy() -> NSRunningApplication? {
        let mine = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: AppIdentity.bundleID)
            .first { $0.processIdentifier != mine && !$0.isTerminated }
    }

    /// on upgrade day the quit does not come from the menu: brew asks the app
    /// to go so it can replace the bundle under it. that request can land in
    /// the middle of a meeting, so it goes through the coordinator, which
    /// stops the recording and waits for the markdown before answering.
    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        onTerminate?() ?? .terminateNow
    }
}

@main
@MainActor
struct MuninnApp: App {
    @StateObject private var coordinator = DictationCoordinator()
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self)
    private var lifecycleDelegate

    /// the badge carries hue and corner and nothing else. voiceover gets the
    /// sentence: what the meeting is doing, or the call nobody records.
    private var menuBarLabel: String {
        if coordinator.needsAttention {
            return "Muninn — setup needed"
        }
        if let meeting = coordinator.meetings.phase.spoken {
            return "Muninn — \(meeting)"
        }
        if let call = coordinator.unrecordedCall {
            return "Muninn — call in \(MeetingApps.displayName(call)), not recording"
        }
        return "Muninn"
    }

    /// `record meeting`, then `record meeting for task ▸` once there are
    /// tasks. holding ⌥ turns `record meeting` into `record with ▸` when
    /// another meeting model is on this mac: the models other than the
    /// default, for this one meeting. they come and go with the record row,
    /// so none shows while a meeting records.
    @ViewBuilder
    private var recordAMeeting: some View {
        let others = coordinator.recordWithChoices
        if others.isEmpty {
            Button("Record Meeting") {
                coordinator.startMeeting()
            }
        } else {
            Button("Record Meeting") {
                coordinator.startMeeting()
            }
            .modifierKeyAlternate(.option) {
                Menu("Record Meeting With") {
                    ForEach(others, id: \.model) { choice in
                        Button(choice.title) {
                            coordinator.startMeeting(model: choice.model)
                        }
                    }
                }
            }
        }

        let tasks = coordinator.meetingTasks.prefix(Self.tasksInTheMenu)
        if !tasks.isEmpty {
            Menu("Record Meeting for Task") {
                ForEach(tasks) { task in
                    Button(task.name) {
                        coordinator.startMeeting(task: task)
                    }
                }
            }
        }
    }

    /// the first line of the menu. a meeting's own line takes over while
    /// there is one, and a call nobody records has its own, so this is
    /// dictation's: its state, or how to start when it is ready.
    private var statusLine: String? {
        if coordinator.meetings.phase.menuLine(elapsed: coordinator.meetings.elapsed) != nil
            || coordinator.unrecordedCall != nil {
            return nil
        }
        if coordinator.needsAttention {
            return "Setup isn’t finished"
        }
        if coordinator.state == .idle {
            return "Ready — hold \(coordinator.settings.dictationHotkey.displayName) to dictate"
        }
        return coordinator.state.displayName
    }

    /// the newest few: a call is about what you are working on now, and a
    /// menu taller than the screen helps nobody. history lists every task.
    private static let tasksInTheMenu = 20

    /// what the meeting being recorded is about. the pill and the shortcut
    /// start one without asking, so it is picked here, or changed, for as
    /// long as it records.
    @ViewBuilder
    private var taskOfThisMeeting: some View {
        let picked = coordinator.meetings.task
        let tasks = coordinator.meetingTasks.prefix(Self.tasksInTheMenu)
        if picked != nil || !tasks.isEmpty {
            Menu(picked.map { "Task: \($0.name)" } ?? "File Under Task") {
                ForEach(tasks) { task in
                    Button(task.name) {
                        coordinator.meetings.file(under: task)
                    }
                    .disabled(task == picked)
                }
                if picked != nil {
                    Divider()
                    Button("No Task") {
                        coordinator.meetings.file(under: nil)
                    }
                }
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            // two menu bar icons that look identical is a bad time. the badge
            // itself stays untouched — the logo is the logo (ADR 0013) — so the
            // marker goes in the menu instead.
            if Capabilities.current.announcesItself {
                Text("Dev build — \(AppIdentity.bundleID)")
                    .foregroundStyle(.secondary)
                    .disabled(true)
                Divider()
            }

            // the menu opens on where things stand: a meeting's line or a
            // call's when there is one, otherwise dictation's state, and when
            // that is ready, how to start. prewarming and idle draw the same
            // badge, so this line is the one place that tells them apart.
            if let line = statusLine {
                Text(line)
                    .foregroundStyle(.secondary)
                    .disabled(true)
            }

            // what the meeting is doing, in words, first (ticket 27): getting
            // ready, recording and its clock, a problem until it clears,
            // writing it out — or an unsaved recording a crash left, being
            // written out at launch. the badge and the lamp read the same
            // phase. after a save there is none, and `show last meeting in
            // finder` below leads for ten minutes.
            if let line = coordinator.meetings.phase.menuLine(
                elapsed: coordinator.meetings.elapsed
            ) {
                Text(line)
                    .foregroundStyle(.secondary)
                    .disabled(true)
            }

            // a meeting owns the mic and the menu while it runs (ADR 0023):
            // the stop and the live view, from the press, getting ready
            // included — a stop then keeps the words, because the file waits
            // for the model. dictation's row goes, because dictation is
            // refused until you stop.
            if coordinator.meetings.isRecording {
                Button("Stop Recording") {
                    coordinator.stopMeeting()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])

                taskOfThisMeeting

                Button(
                    coordinator.isLiveTranscriptShown
                        ? "Hide Live Transcript"
                        : "Show Live Transcript"
                ) {
                    coordinator.toggleLiveTranscript()
                }
            } else {
                // a call is on and nothing is recording it (ADR 0047). the
                // pill offered it once, for fifteen seconds; the menu leads
                // with it for as long as the call lasts, the way it leads
                // with a recording while one runs.
                if let call = coordinator.unrecordedCall {
                    Text("Call in \(MeetingApps.displayName(call)) · not recording")
                        .foregroundStyle(.secondary)
                        .disabled(true)

                    recordAMeeting
                }

                // a meeting leaves one file and no other trace on screen.
                // for ten minutes it is the thing you came back for; after
                // that the menu is the hand it was.
                if coordinator.showsLastMeetingRow {
                    Button("Show Last Meeting in Finder") {
                        coordinator.revealLastMeeting()
                    }

                    // one the pill or the shortcut started has no task yet,
                    // and now is when you know which it was.
                    let tasks = coordinator.meetingTasks.prefix(Self.tasksInTheMenu)
                    if coordinator.lastMeeting?.task == nil, !tasks.isEmpty {
                        Menu("File Last Meeting Under") {
                            ForEach(tasks) { task in
                                Button(task.name) {
                                    coordinator.fileLastMeeting(under: task)
                                }
                            }
                        }
                    }
                }

                // The only action here that is time-sensitive: you just
                // watched it mishear a name. Everything else the app can do
                // is configuration or curiosity, and lives in settings
                // (ADR 0030).
                Button("Correct a Word…") {
                    coordinator.openWordFixer()
                }
                .disabled(coordinator.lastHeard == nil)
                // the only disabled case left is an empty archive, and a
                // dead row with no sentence explains nothing.
                .help("After your first dictation, this teaches Muninn a word it got wrong.")

                // the second time-sensitive row, and it disappears on its
                // own: the samples of the sentence the model threw on are
                // still in memory for two minutes.
                if coordinator.canRetryLastFailure {
                    Button("Try That Again") {
                        coordinator.retryLastFailure()
                    }
                }

                // the third, and it goes on its own too: a word the app
                // just learned from your fixes, taken back in one click for
                // two minutes. after that it is a row in the dictionary tab.
                if let learned = coordinator.undoableLearning {
                    Button("Undo Learning “\(learned.right)”") {
                        coordinator.undoLearning()
                    }
                }

                // nothing starts a recording but the user (ADR 0023, 0047),
                // and there is no app to pick: a meeting hears the whole mac
                // (ADR 0049). it is named after the call that is on, if one
                // is, and then it sits under that call's line above.
                if coordinator.unrecordedCall == nil {
                    recordAMeeting
                }

                // one row, and only while it is needed: the tap would not
                // open, and the window that can fix it was closed.
                if coordinator.meetingsNeedAttention {
                    Button("Fix System Audio…") {
                        coordinator.runOnboardingAgain(
                            scope: .meetingsOnly, openAt: .permissions)
                    }
                }
            }

            Divider()

            OpenMainWindowButton(title: "Open Muninn…")
                .keyboardShortcut(",")

            // Zero rows when everything works, one click when it does not.
            // SPEC §5 makes settings the router; this is the shortcut for the
            // case where the user has no reason to go looking.
            if coordinator.needsAttention {
                Button("Finish Setup…") {
                    coordinator.runOnboardingAgain()
                }
            }

            if Capabilities.current.canResetInPlace {
                Button("Reset & Relaunch (Dev)") {
                    coordinator.resetInPlaceForDevelopment()
                }
            }

            #if DEBUG
            if Capabilities.current.hasLampLab {
                Button("Lamp Lab (Dev)") {
                    coordinator.openLampLab()
                }
                Button("Rehearse the Lamp (Dev)") {
                    coordinator.rehearseHUDForDevelopment()
                }
            }
            #endif

            Divider()

            // back from settings (reversing part of ADR 0030, recorded in
            // 0034): the mac-standard home for a menu bar app's identity.
            // ⌥ turns it into copy diagnostics: what a friend sends instead
            // of a story, the last fifty presses and how each ended, never a
            // word of what was said. a tool for a bad day, so it is out of
            // sight on the others, the way about this mac hides system
            // information.
            Button("About Muninn") {
                coordinator.openAbout()
            }
            .modifierKeyAlternate(.option) {
                Button("Copy Diagnostics") {
                    coordinator.copyDiagnostics()
                }
            }

            Button("Quit Muninn") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            // the badge wears what the coordinator says it is: a take, a
            // meeting's rim, a call nobody records, or a setup gap.
            MenuBarBadge(
                coordinator: coordinator,
                lifecycleDelegate: lifecycleDelegate,
                accessibilityLabel: menuBarLabel)
        }

        // the app's one window, the way raycast keeps one: muninn lives in
        // the menu bar, and this is where you go to look something up or
        // change it. it never opens on its own at launch; the menu, ⌘, and
        // opening muninn again from spotlight or finder bring it up.
        Window("Muninn", id: MainWindow.id) {
            SettingsView(
                coordinator: coordinator,
                meetingsLoader: {
                    MeetingTranscriptFile.listAll(
                        in: coordinator.settings.meetingsFolder,
                        tasks: coordinator.meetingTasks)
                }
            )
            .modifier(MainWindow.DockWhileOpen())
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1000, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .commands {
            CommandGroup(replacing: .appSettings) {
                OpenMainWindowButton(title: "Settings…")
                    .keyboardShortcut(",")
            }
        }
    }
}

/// the badge in the menu bar, and the one view that is always there to
/// hear a reopen: opening muninn from spotlight or finder while it runs
/// shows setup if it is unfinished, and the main window otherwise.
private struct MenuBarBadge: View {
    @ObservedObject var coordinator: DictationCoordinator
    let lifecycleDelegate: AppLifecycleDelegate
    let accessibilityLabel: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // the badge wears what the coordinator says it is: a take, a
        // meeting's rim, a call nobody records, or a setup gap.
        Image(nsImage: MenuBarBrandIcon.image(for: coordinator.badgeLook))
            .accessibilityLabel(accessibilityLabel)
            .task {
                lifecycleDelegate.onReopen = { [weak coordinator, openWindow] in
                    guard let coordinator, !coordinator.handleReopen() else { return }
                    MainWindow.open(with: openWindow)
                }
                lifecycleDelegate.onTerminate = { [weak coordinator] in
                    coordinator?.prepareToQuit() ?? .terminateNow
                }
            }
    }
}

private struct OpenMainWindowButton: View {
    let title: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            MainWindow.open(with: openWindow)
        }
    }
}

enum MainWindow {
    static let id = "main"

    @MainActor
    static func open(with openWindow: OpenWindowAction) {
        openWindow(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// muninn is in the dock and in ⌘-tab while its window is open, like
    /// any app you are using, and back to the menu bar alone once it closes.
    struct DockWhileOpen: ViewModifier {
        func body(content: Content) -> some View {
            content
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    NSApp.setActivationPolicy(.accessory)
                }
        }
    }
}
