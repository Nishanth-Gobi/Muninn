import Foundation

/// A piece of work a meeting is about: one folder in the tasks folder, named
/// by whoever made it. The app makes no tasks and renames none. It reads
/// their names, and puts a meeting's transcript where the task keeps the rest
/// of what it knows: `<task>/context/meetings/`.
struct MeetingTask: Identifiable, Sendable {
    let folder: URL

    var id: String { folder.standardizedFileURL.path }
    var name: String { folder.lastPathComponent }

    /// What the task knows, for whoever works on it next.
    var context: URL {
        folder.appendingPathComponent(Self.contextName, isDirectory: true)
    }

    var transcripts: URL {
        context.appendingPathComponent(MeetingTranscriptFile.folderName, isDirectory: true)
    }

    private static let contextName = "context"

    init(folder: URL) {
        self.folder = folder
    }

    /// The task a transcript is filed under, told by where it is; nil for one
    /// in the meetings folder, whose own `meetings/` holds months.
    init?(holding transcript: URL) {
        let meetings = transcript.deletingLastPathComponent()
        let context = meetings.deletingLastPathComponent()
        guard meetings.lastPathComponent == MeetingTranscriptFile.folderName,
              context.lastPathComponent == Self.contextName
        else {
            return nil
        }
        self.init(folder: context.deletingLastPathComponent())
    }

    func exists(fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// Every task in `root`, the highest number first: tasks are numbered as
    /// they are made, so that is the newest.
    static func all(in root: URL, fileManager: FileManager = .default) -> [MeetingTask] {
        let names = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        return names
            .filter { !$0.hasPrefix(".") }
            .map { MeetingTask(folder: root.appendingPathComponent($0, isDirectory: true)) }
            .filter { $0.exists(fileManager: fileManager) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
    }
}

/// The same folder is the same task, however its url was put together.
extension MeetingTask: Hashable {
    static func == (one: MeetingTask, other: MeetingTask) -> Bool {
        one.id == other.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
