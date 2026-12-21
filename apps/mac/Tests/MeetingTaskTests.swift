import XCTest

/// a task is a folder somebody else made. these are what the app may do to
/// it: read its name, and put a transcript in `context/meetings/`.
final class MeetingTaskTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meeting-task-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var docs: URL { dir.appendingPathComponent("docs") }
    private var root: URL { dir.appendingPathComponent("tasks") }

    // MARK: - which there are

    func testTheNewestTaskIsFirstAndOnlyFoldersCount() throws {
        for name in ["task_2_login", "task_10_export", "task_001_setup", ".git"] {
            try make(name)
        }
        try Data().write(to: root.appendingPathComponent("README.md"))

        XCTAssertEqual(
            MeetingTask.all(in: root).map(\.name),
            ["task_10_export", "task_2_login", "task_001_setup"])
    }

    func testAFolderThatIsNotThereHasNoTasks() {
        XCTAssertEqual(MeetingTask.all(in: root), [])
    }

    func testATranscriptSaysWhichTaskItIsUnderByWhereItIs() throws {
        let task = try make("task_7_billing")

        XCTAssertEqual(
            MeetingTask(holding: task.transcripts.appendingPathComponent("a.md")), task)
        XCTAssertNil(MeetingTask(holding: docs.appendingPathComponent("meetings/2026-08/a.md")))
    }

    // MARK: - writing into one

    func testATranscriptIsWrittenIntoItsTaskAndNowhereElse() throws {
        let task = try make("task_7_billing")

        let url = try MeetingTranscriptFile.write(transcript(), in: docs, task: task)

        XCTAssertEqual(MeetingTask(holding: url), task)
        XCTAssertTrue(url.lastPathComponent.hasSuffix("-zoom.md"), url.lastPathComponent)
        XCTAssertEqual(try permissions(of: url), 0o600)
        XCTAssertFalse(FileManager.default.fileExists(atPath: docs.path))
    }

    func testTwoMeetingsInOneMinuteAreTwoFiles() throws {
        let task = try make("task_7_billing")

        let first = try MeetingTranscriptFile.write(transcript(), in: docs, task: task)
        let second = try MeetingTranscriptFile.write(transcript(), in: docs, task: task)

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(MeetingTranscriptFile.listAll(in: docs, tasks: [task]).count, 2)
    }

    /// the task's own folders are not the app's to lock down.
    func testAFolderTheTaskAlreadyHasKeepsItsPermissions() throws {
        let task = try make("task_7_billing")
        try FileManager.default.createDirectory(
            at: task.context, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755])

        try MeetingTranscriptFile.write(transcript(), in: docs, task: task)

        XCTAssertEqual(try permissions(of: task.context), 0o755)
        XCTAssertEqual(try permissions(of: task.transcripts), 0o700)
    }

    func testATaskThatIsGoneCostsTheFilingAndNotTheTranscript() throws {
        let gone = MeetingTask(folder: root.appendingPathComponent("task_9_gone"))

        let url = try MeetingTranscriptFile.write(transcript(), in: docs, task: gone)

        XCTAssertNil(MeetingTask(holding: url))
        XCTAssertEqual(MeetingTranscriptFile.listAll(in: docs).map(\.fileURL), [url])
        XCTAssertFalse(gone.exists())
    }

    /// `context` is a file in this one, so no folder can be made in it.
    func testATaskThatWillNotTakeItCostsTheFilingAndNotTheTranscript() throws {
        let task = try make("task_7_billing")
        try Data("mine".utf8).write(to: task.context)

        let url = try MeetingTranscriptFile.write(transcript(), in: docs, task: task)

        XCTAssertNil(MeetingTask(holding: url))
        XCTAssertEqual(try String(contentsOf: task.context, encoding: .utf8), "mine")
    }

    // MARK: - filing one already written

    func testFilingMovesTheFileAndBackAgain() throws {
        let task = try make("task_7_billing")
        let written = try MeetingTranscriptFile.write(transcript(), in: docs)
        let words = try String(contentsOf: written, encoding: .utf8)

        let filed = try MeetingTranscriptFile.file(written, under: task, meetingsIn: docs)

        XCTAssertEqual(MeetingTask(holding: filed), task)
        XCTAssertEqual(try String(contentsOf: filed, encoding: .utf8), words)
        XCTAssertFalse(FileManager.default.fileExists(atPath: written.path))
        XCTAssertEqual(
            try MeetingTranscriptFile.file(filed, under: nil, meetingsIn: docs).path,
            written.path)
    }

    func testFilingNeverWritesOverAFileOfTheSameName() throws {
        let task = try make("task_7_billing")
        let there = try MeetingTranscriptFile.write(transcript("there first"), in: docs, task: task)
        let written = try MeetingTranscriptFile.write(transcript("second"), in: docs)

        let filed = try MeetingTranscriptFile.file(written, under: task, meetingsIn: docs)

        XCTAssertNotEqual(filed, there)
        XCTAssertTrue(try String(contentsOf: there, encoding: .utf8).contains("there first"))
        XCTAssertTrue(try String(contentsOf: filed, encoding: .utf8).contains("second"))
    }

    func testFilingWhereItAlreadyIsMovesNothing() throws {
        let task = try make("task_7_billing")
        let written = try MeetingTranscriptFile.write(transcript(), in: docs, task: task)

        XCTAssertEqual(
            try MeetingTranscriptFile.file(written, under: task, meetingsIn: docs), written)
    }

    func testAFileThatIsGoneIsNotFiled() throws {
        let task = try make("task_7_billing")
        let gone = docs.appendingPathComponent("meetings/2026-08/gone.md")

        XCTAssertThrowsError(
            try MeetingTranscriptFile.file(gone, under: task, meetingsIn: docs))
    }

    // MARK: -

    @discardableResult
    private func make(_ name: String) throws -> MeetingTask {
        let task = MeetingTask(folder: root.appendingPathComponent(name, isDirectory: true))
        try FileManager.default.createDirectory(
            at: task.folder, withIntermediateDirectories: true)
        return task
    }

    private func transcript(_ words: String = "hello") -> MeetingTranscript {
        MeetingTranscript(
            app: "zoom", started: Date(timeIntervalSince1970: 1_790_000_000),
            duration: .seconds(60), engine: "whisperLargeV3Turbo", gaps: [],
            recovered: false, turns: [.init(speaker: .you, at: .zero, text: words)])
    }

    private func permissions(of url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
}
