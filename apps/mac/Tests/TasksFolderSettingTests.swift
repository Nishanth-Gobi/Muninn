import XCTest

/// where your tasks are: nowhere until you say, and remembered after.
@MainActor
final class TasksFolderSettingTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!

    override func setUp() {
        suiteName = "AndrewDictateTests.TasksFolder.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)!
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testThereIsNoTasksFolderUntilOneIsPicked() {
        XCTAssertNil(AppSettings(userDefaults: userDefaults).tasksFolder)
    }

    func testTheFolderSurvivesARelaunchAndSoDoesClearingIt() {
        let settings = AppSettings(userDefaults: userDefaults)
        settings.tasksFolder = URL(fileURLWithPath: "/tmp/my tasks", isDirectory: true)

        XCTAssertEqual(
            AppSettings(userDefaults: userDefaults).tasksFolder?.path, "/tmp/my tasks")

        settings.tasksFolder = nil

        XCTAssertNil(AppSettings(userDefaults: userDefaults).tasksFolder)
    }
}
