import Foundation
import XCTest
@testable import RelayboxCore

/// Folders, configuration and line ends on every system (RF-36b): the Windows choice of home, configuration and state
/// folder as pure functions (`style: .windows`, injected environment), files written under Windows (`\r\n`) read and
/// written back with `\n`, sync folder suggestions from the environment.
final class PlatformFilesTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: folders in the Windows style

    private let anna = ["USERPROFILE": "C:\\Users\\anna", "LOCALAPPDATA": "C:\\Users\\anna\\AppData\\Local"]

    func testWindowsFoldersComeFromUserProfileAndLocalAppData() {
        XCTAssertEqual(RelayboxPaths.home(environment: anna, style: .windows), "C:\\Users\\anna")
        XCTAssertEqual(RelayboxPaths.configDirPath(environment: anna, style: .windows), "C:\\Users\\anna\\AppData\\Local\\Relaybox")
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: anna, style: .windows),
                       "C:\\Users\\anna\\AppData\\Local\\Relaybox\\state")
        XCTAssertNil(RelayboxPaths.stateVariableProblem(environment: anna, style: .windows))
    }

    func testWindowsHomeTakesHomeOnlyAsAWindowsPath() {
        var withHome = anna
        withHome["HOME"] = "D:\\heim\\"
        XCTAssertEqual(RelayboxPaths.home(environment: withHome, style: .windows), "D:\\heim")
        // Git Bash sets HOME=/c/Users/anna – no Windows path, USERPROFILE wins
        withHome["HOME"] = "/c/Users/anna"
        XCTAssertEqual(RelayboxPaths.home(environment: withHome, style: .windows), "C:\\Users\\anna")
        withHome["HOME"] = "relativ"
        XCTAssertEqual(RelayboxPaths.home(environment: withHome, style: .windows), "C:\\Users\\anna")
        // a drive root keeps its separator; a network share counts as absolute
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": "C:\\"], style: .windows), "C:\\")
        XCTAssertEqual(RelayboxPaths.home(environment: ["USERPROFILE": "\\\\srv\\heime\\anna\\"], style: .windows),
                       "\\\\srv\\heime\\anna")
        // nothing usable: what the system says
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": "/c/Users/anna"], style: .windows), NSHomeDirectory())
    }

    func testWindowsConfigWithoutLocalAppDataLiesBelowTheUserProfile() {
        let profileOnly = ["USERPROFILE": "C:\\Users\\anna\\"]
        XCTAssertEqual(RelayboxPaths.configDirPath(environment: profileOnly, style: .windows),
                       "C:\\Users\\anna\\AppData\\Local\\Relaybox")
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: profileOnly, style: .windows),
                       "C:\\Users\\anna\\AppData\\Local\\Relaybox\\state")
        // a LOCALAPPDATA that is no Windows path is ignored
        let relative = ["USERPROFILE": "C:\\Users\\anna", "LOCALAPPDATA": "AppData"]
        XCTAssertEqual(RelayboxPaths.configDirPath(environment: relative, style: .windows),
                       "C:\\Users\\anna\\AppData\\Local\\Relaybox")
        // names of environment variables don't depend on case under Windows
        let mixed = ["UserProfile": "C:\\Users\\anna", "LocalAppData": "E:\\Lokal"]
        XCTAssertEqual(RelayboxPaths.configDirPath(environment: mixed, style: .windows), "E:\\Lokal\\Relaybox")
        XCTAssertEqual(RelayboxPaths.home(environment: mixed, style: .windows), "C:\\Users\\anna")
    }

    func testWindowsRelayboxStateMustBeAWindowsPath() {
        var state = anna
        state["RELAYBOX_STATE"] = "D:\\zustand\\"
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: state, style: .windows), "D:\\zustand")
        state["RELAYBOX_STATE"] = "~\\zustand"
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: state, style: .windows), "C:\\Users\\anna\\zustand")
        for raw in ["", "relativ", "/tmp/zustand"] {
            state["RELAYBOX_STATE"] = raw
            XCTAssertNil(RelayboxPaths.stateDirPath(environment: state, style: .windows), raw)
            XCTAssertNotNil(RelayboxPaths.stateVariableProblem(environment: state, style: .windows), raw)
        }
    }

    func testPosixChoiceStaysAsItWas() {
        let h = ["HOME": "/tmp/h/"]
        XCTAssertEqual(RelayboxPaths.home(environment: h, style: .posix), "/tmp/h")
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": "~/z/"], style: .posix), "/tmp/h/z")
        XCTAssertNil(RelayboxPaths.stateDirPath(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": "C:\\z"], style: .posix))
        #if !os(Windows)
        XCTAssertEqual(RelayboxPaths.configDirPath(environment: ["HOME": "/tmp/h"], style: .posix),
                       RelayboxPaths.configDir(environment: ["HOME": "/tmp/h"]).path)
        XCTAssertEqual(RelayboxPaths.stateDirPath(environment: ["HOME": "/tmp/h"], style: .posix),
                       RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h"]).path)
        #endif
    }

    // MARK: line ends

    func testTextLinesSplitsEveryLineEnd() {
        XCTAssertEqual(TextLines.split("a\r\nb\nc\rd"), ["a", "b", "c", "d"])
        XCTAssertEqual(TextLines.split("a\r\n"), ["a", ""])
        XCTAssertTrue(TextLines.endsWithLineEnd("a\r\n"))
        XCTAssertTrue(TextLines.endsWithLineEnd(""))
        XCTAssertFalse(TextLines.endsWithLineEnd("a"))
    }

    func testConfigWrittenUnderWindowsIsReadAndWrittenBackWithNewlines() throws {
        let file = tmp.appendingPathComponent("config")
        try Data("# Relaybox\r\nPOOL=\"/tmp/pool\"\r\nPROJECTS=/tmp/projekte\r\n# eigene Zeile\r\n".utf8).write(to: file)
        let map = RelayboxConfig.loadFile(from: file)
        XCTAssertEqual(map["POOL"], "/tmp/pool")
        XCTAssertEqual(map["PROJECTS"], "/tmp/projekte")

        try RelayboxConfig.saveFile(pool: nil, projects: nil, machine: "buero-mac", to: file)
        let written = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(written.contains("\r"))
        XCTAssertEqual(written, "# Relaybox\nPOOL=\"/tmp/pool\"\nPROJECTS=/tmp/projekte\n# eigene Zeile\nMACHINE=\"buero-mac\"\n")

        // a key written under Windows is replaced, not added a second time
        try Data("POOL=\"/alt\"\r\n".utf8).write(to: file)
        try RelayboxConfig.saveFile(pool: "/neu", projects: nil, machine: nil, to: file)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "POOL=\"/neu\"\n")
    }

    func testProjectsConfWrittenUnderWindowsIsReadAndWrittenBackWithNewlines() throws {
        let raw = "# Relaybox projects\r\nwetterstation\thttps://example.com/wetterstation.git\twetterstation\r\nbauserver\t-\r\n"
            + "alt ordner-alt git@example.com:alt.git\r\n"
        let entries = TaskPool.parseProjectsConf(raw)
        XCTAssertEqual(entries.map(\.name), ["wetterstation", "bauserver", "alt"])
        XCTAssertEqual(entries[0].remote, "https://example.com/wetterstation.git")
        XCTAssertEqual(entries[0].relativePath, "wetterstation")
        XCTAssertEqual(entries[1].remote, "")
        XCTAssertNil(entries[1].relativePath)
        XCTAssertEqual(entries[2].remote, "git@example.com:alt.git")
        XCTAssertEqual(entries[2].relativePath, "ordner-alt")

        let poolDir = tmp.appendingPathComponent("pool")
        try FileManager.default.createDirectory(at: poolDir, withIntermediateDirectories: true)
        try Data(raw.utf8).write(to: poolDir.appendingPathComponent("projects.conf"))
        let pool = TaskPool(poolPath: poolDir.path, machineName: "buero-mac")
        let read = try pool.readProjects()
        XCTAssertEqual(read.map(\.name), ["wetterstation", "bauserver", "alt"])
        try pool.saveProjects(read)
        let written = try String(contentsOf: poolDir.appendingPathComponent("projects.conf"), encoding: .utf8)
        XCTAssertFalse(written.contains("\r"))
        XCTAssertTrue(written.contains("wetterstation\thttps://example.com/wetterstation.git\twetterstation\n"))
    }

    func testExcludeWrittenUnderWindowsGetsTheMirrorOnce() throws {
        let project = tmp.appendingPathComponent("wetterstation")
        let info = project.appendingPathComponent(".git/info")
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        let exclude = info.appendingPathComponent("exclude")
        try Data("# git ls-files\r\n*.o\r\n".utf8).write(to: exclude)
        TaskPool.excludeBacklogMirror(in: project.path)
        XCTAssertEqual(try String(contentsOf: exclude, encoding: .utf8), "# git ls-files\r\n*.o\r\n\(GitSync.backlogMirror)\n")

        // already listed with a Windows line end: nothing added
        let listed = "*.o\r\n\(GitSync.backlogMirror)\r\n"
        try Data(listed.utf8).write(to: exclude)
        TaskPool.excludeBacklogMirror(in: project.path)
        XCTAssertEqual(try String(contentsOf: exclude, encoding: .utf8), listed)

        // the last line without a line end: the entry starts on a new line
        try Data("*.o".utf8).write(to: exclude)
        TaskPool.excludeBacklogMirror(in: project.path)
        XCTAssertEqual(try String(contentsOf: exclude, encoding: .utf8), "*.o\n\(GitSync.backlogMirror)\n")
    }

    // MARK: sync folder suggestions

    func testDetectSyncFoldersKnowsICloudDriveAndTheOneDriveVariables() throws {
        let home = tmp.appendingPathComponent("home")
        let fm = FileManager.default
        for dir in ["iCloudDrive", "OneDrive"] {
            try fm.createDirectory(at: home.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let firma = tmp.appendingPathComponent("anderswo/OneDrive - Firma")
        try fm.createDirectory(at: firma, withIntermediateDirectories: true)
        let environment = [
            "OneDrive": home.appendingPathComponent("OneDrive").path,  // the folder already found below home: once
            "OneDriveCommercial": firma.path,
        ]
        let found = PoolMigration.detectSyncFolders(home: home.path, environment: environment, style: .posix)
        XCTAssertEqual(found.map(\.service), ["OneDrive", "iCloud Drive", "OneDrive"])
        XCTAssertEqual(found.map(\.path), [home.appendingPathComponent("OneDrive").path,
                                           home.appendingPathComponent("iCloudDrive").path, firma.path])
        XCTAssertEqual(found.map { PoolMigration.displayName(of: $0, among: found) },
                       ["OneDrive (OneDrive)", "iCloud Drive", "OneDrive (OneDrive - Firma)"])

        // variables that are no absolute path or name no folder are no suggestion
        let none = PoolMigration.detectSyncFolders(home: tmp.appendingPathComponent("leer").path,
                                                   environment: ["OneDrive": "relativ", "OneDriveCommercial": tmp.appendingPathComponent("fehlt").path],
                                                   style: .posix)
        XCTAssertEqual(none, [])
    }

    func testSameSyncFolderUnderWindowsIgnoresCaseAndSeparators() {
        XCTAssertEqual(PoolMigration.folderKey("C:\\Users\\Anna\\OneDrive", style: .windows),
                       PoolMigration.folderKey("c:/users/anna/onedrive/", style: .windows))
        XCTAssertNotEqual(PoolMigration.folderKey("/Users/Anna/OneDrive", style: .posix),
                          PoolMigration.folderKey("/users/anna/onedrive", style: .posix))
    }

    // MARK: trash

    #if os(Windows)
    func testTrashUnderWindowsLeavesTheFolderForNow() throws {
        let folder = tmp.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(Trash.moveToTrash(folder), .leftForGood(Trash.windowsNotYet))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }
    #endif
}
