import Foundation

/// What a hook is told when a meeting has been saved, or its transcript has
/// been filed somewhere else since. The transcript path
/// goes in as `$1`, this goes in as json on stdin, and the same facts ride
/// along as `MUNINN_*` for one-line shell hooks (ADR 0040).
struct MeetingSavedEvent: Equatable, Sendable {
    enum Kind: String, Sendable {
        case saved = "meeting-saved"
        case filed = "meeting-filed"
    }

    let transcript: URL
    let app: String
    let startedAt: Date
    let durationS: Int
    let complete: Bool
    /// `[began_s, ended_s]` pairs.
    let gaps: [[Double]]
    let recovered: Bool
    /// The file was replaced because you had the meeting transcribed again
    /// from its kept audio, not written for the first time. An agent that
    /// copied the first one should copy this one over it.
    var again = false
    /// Where the transcript was until it was filed: what a hook wrote down
    /// about the file there is now about the one at `transcript`.
    var previous: URL?

    var kind: Kind { previous == nil ? .saved : .filed }
    var folder: URL { transcript.deletingLastPathComponent() }

    func payloadJSON() throws -> Data {
        let object: [String: Any] = [
            "event": kind.rawValue,
            "transcript": transcript.path,
            "folder": folder.path,
            "app": app,
            "started_at": Self.iso8601.string(from: startedAt),
            "duration_s": durationS,
            "complete": complete,
            "gaps": gaps,
            "recovered": recovered,
            "again": again,
            "previous": previous?.path ?? NSNull(),
        ]
        return try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    func environment() -> [String: String] {
        // Formatted by hand: JSONSerialization prints 41.2 as
        // 41.200000000000003, which is true and useless in a shell.
        let gapsJSON = "["
            + gaps.map { pair in
                "[" + pair.map { String(format: "%.1f", $0) }.joined(separator: ",") + "]"
            }.joined(separator: ",")
            + "]"
        return [
            "MUNINN_EVENT": kind.rawValue,
            "MUNINN_TRANSCRIPT": transcript.path,
            "MUNINN_FOLDER": folder.path,
            "MUNINN_APP": app,
            "MUNINN_STARTED_AT": Self.iso8601.string(from: startedAt),
            "MUNINN_DURATION_S": String(durationS),
            "MUNINN_COMPLETE": String(complete),
            "MUNINN_GAPS": gapsJSON,
            "MUNINN_RECOVERED": String(recovered),
            // `0` and `1`, not `false` and `true`: it is the one flag a
            // one-line hook tests with `[ "$MUNINN_AGAIN" = 1 ]`.
            "MUNINN_AGAIN": again ? "1" : "0",
            "MUNINN_PREVIOUS": previous?.path ?? "",
        ]
    }

    private static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}

enum HookOutcome: Equatable, Codable, Sendable {
    case succeeded
    case failed(exitCode: Int32)
    case couldNotLaunch(String)

    /// The words the settings row shows.
    var label: String {
        switch self {
        case .succeeded: "ok"
        case .failed(let code): "exit \(code)"
        case .couldNotLaunch(let reason): "could not launch: \(reason)"
        }
    }
}

struct HookRun: Equatable, Codable, Sendable {
    let finishedAt: Date
    let outcome: HookOutcome
}

/// The payload's road into the hook. `Process` closes our copy of the pipe's
/// read end the moment the child is spawned, so a hook that exits, or closes
/// stdin, before we get to write leaves the pipe with no reader at all — and
/// writing to a pipe nobody reads is SIGPIPE, which kills the app, not the
/// hook. Holding a read end of our own until the write is done means there is
/// always a reader: the payload lands in the pipe's buffer, the hook takes it
/// or does not, and it is thrown away when we let go.
struct HookStdin: @unchecked Sendable {
    private let writer: FileHandle
    private let heldReader: Int32

    init(_ pipe: Pipe) {
        writer = pipe.fileHandleForWriting
        heldReader = dup(pipe.fileHandleForReading.fileDescriptor)
        // ours, not the hook's: it must not leak into the child.
        _ = fcntl(heldReader, F_SETFD, FD_CLOEXEC)
    }

    /// Writes the lot, then closes so `cat` sees EOF.
    func feed(_ payload: Data) {
        try? writer.write(contentsOf: payload)
        letGo()
    }

    /// Closes both ends without writing — the hook never launched.
    func letGo() {
        try? writer.close()
        if heldReader >= 0 { Darwin.close(heldReader) }
    }
}

/// Runs the one hook. No timeout, on purpose: a summariser talking to a local
/// model may take minutes, and killing it would be the app deciding how long
/// your script is allowed to take. Everything it prints lands in the log.
struct HookRunner: Sendable {
    let logURL: URL

    static var defaultLogURL: URL {
        AppIdentity.supportDirectory.appendingPathComponent("hooks.log")
    }

    func run(executable: URL, event: MeetingSavedEvent) async -> HookRun {
        let header = "=== \(Self.stamp()) \(event.kind.rawValue) \(event.transcript.path) ===\n"

        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            let reason = FileManager.default.fileExists(atPath: executable.path)
                ? "not executable"
                : "no such file"
            append(header + "could not launch \(executable.path): \(reason)\n=== exit — ===\n")
            return HookRun(finishedAt: Date(), outcome: .couldNotLaunch(reason))
        }

        let payload: Data
        do {
            payload = try event.payloadJSON()
        } catch {
            append(header + "could not encode the event: \(error)\n=== exit — ===\n")
            return HookRun(
                finishedAt: Date(), outcome: .couldNotLaunch("could not encode the event"))
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = [event.transcript.path]
        process.environment = ProcessInfo.processInfo.environment
            .merging(event.environment()) { _, new in new }
        process.currentDirectoryURL = event.folder

        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        let stdin = HookStdin(input)

        // Drain stdout/stderr while the hook runs: a pipe holds 64 KB, and a
        // hook that prints more would block on write and never exit — with
        // no timeout, forever.
        let reader = output.fileHandleForReading
        let drained = Task.detached(priority: .utility) {
            (try? reader.readToEnd()) ?? Data()
        }

        let status: Int32? = await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                stdin.letGo()
                append(header + "could not launch \(executable.path): \(error.localizedDescription)\n=== exit — ===\n")
                continuation.resume(returning: nil)
                return
            }
            // Feed stdin on a background queue so a hook that never reads it
            // cannot stall us, then close so `cat` sees EOF.
            DispatchQueue.global(qos: .utility).async {
                stdin.feed(payload)
            }
        }

        guard let status else {
            return HookRun(finishedAt: Date(), outcome: .couldNotLaunch("could not start"))
        }

        let printed = await drained.value
        var text = header
        text += String(decoding: printed, as: UTF8.self)
        if !text.hasSuffix("\n") { text += "\n" }
        text += "=== exit \(status) ===\n"
        append(text)

        return HookRun(
            finishedAt: Date(),
            outcome: status == 0 ? .succeeded : .failed(exitCode: status))
    }

    private func append(_ text: String) {
        let fm = FileManager.default
        try? fm.createDirectory(
            at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }

    private static func stamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
