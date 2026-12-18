import Foundation
import XCTest
@testable import RelayboxCore

#if os(Windows)
/// A pool on a network share (`\\Server\Freigabe\pool`), Spike RF-35 (a): Foundation's `standardizedFileURL` made
/// `/Server/Freigabe/pool` of it – a folder on the current drive. Here a real share: the administrative share of the
/// own machine (`\\localhost\C$\…`), the same folder as a temp folder on `C:`. Without it (not every Windows offers
/// it) the test is skipped with a note.
final class WindowsNetworkPathTests: XCTestCase {
    private var local: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        local = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-unc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetReaderForTests()
    }

    override func tearDownWithError() throws {
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: local)
    }

    /// The temp folder as a path on the administrative share – `\\localhost\C$\…` or the long form
    /// `\\?\UNC\localhost\C$\…`; skipped when the share doesn't answer.
    private func sharePath(long: Bool) throws -> String {
        let native = PathRules.windowsNativePath(PathRules.resolvingSymlinks(local).path)
        guard PathRules.hasDrivePrefix(native, separatorRequired: true) else {
            throw XCTSkip("Temp-Ordner liegt nicht auf einem Laufwerk: \(native)")
        }
        let drive = native.prefix(1)
        let share = (long ? #"\\?\UNC\localhost\"# : #"\\localhost\"#) + "\(drive)$"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: share + #"\"#, isDirectory: &isDir), isDir.boolValue,
              FileManager.default.fileExists(atPath: share + native.dropFirst(2)) else {
            throw XCTSkip("Die Admin-Freigabe \(share) ist auf diesem Rechner nicht erreichbar – Netzwerkpfade ungeprüft.")
        }
        return share + native.dropFirst(2)
    }

    func testPoolOnAShareIsReadAndWrittenThroughThePoolCode() throws {
        try checkPool(at: try sharePath(long: false))
    }

    func testPoolOnAShareInLongFormIsReadAndWrittenThroughThePoolCode() throws {
        try checkPool(at: try sharePath(long: true))
    }

    private func checkPool(at path: String) throws {
        let root = URL(fileURLWithPath: path)
        print("Netzwerkpfad: \(path) → \(root.path), standardisiert \(PathRules.standardizedPath(root)), aufgelöst "
              + PathRules.resolvingSymlinks(root).path)
        XCTAssertTrue(PathRules.standardizedPath(root).hasPrefix("//"), PathRules.standardizedPath(root))
        XCTAssertTrue(PathRules.equal(PathRules.standardizedPath(root), path, style: .windows))
        let resolved = PathRules.resolvingSymlinks(root).path
        XCTAssertTrue(PathRules.equal(resolved, path, style: .windows)
                      || PathRules.equal(resolved, PathRules.resolvingSymlinks(local).path, style: .windows), resolved)

        // PoolFile: a folder, a file written atomically, read, listed, looked at, moved, removed
        let folder = root.appendingPathComponent("projects/demo/tasks")
        try PoolFile.makeFolder(folder, root: root)
        let file = folder.appendingPathComponent("V-1.json")
        PoolFile.lastWindowsReplace = nil
        try PoolFile.write(Data(#"{"a":1}"#.utf8), to: file, root: root)
        try PoolFile.write(Data(#"{"a":2}"#.utf8), to: file, root: root)
        print("Netzwerkpfad: ersetzt über \(PoolFile.lastWindowsReplace ?? "?")")
        XCTAssertEqual(try PoolFile.read(file, root: root), Data(#"{"a":2}"#.utf8))
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .local)
        XCTAssertTrue(try PoolFile.exists(file, root: root))
        XCTAssertEqual(try PoolFile.list(folder, root: root).map(\.lastPathComponent), ["V-1.json"])
        // the same bytes in the folder on the drive
        let onDrive = local.appendingPathComponent("projects/demo/tasks/V-1.json")
        XCTAssertEqual(try Data(contentsOf: onDrive), Data(#"{"a":2}"#.utf8))
        let moved = folder.appendingPathComponent("V-2.json")
        try PoolFile.move(file, to: moved, root: root)
        XCTAssertNil(try PoolFile.readIfPresent(file, root: root))
        XCTAssertTrue(try PoolFile.remove(moved, root: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: onDrive.deletingLastPathComponent().appendingPathComponent("V-2.json").path))
        XCTAssertNil(try PoolFile.notLocalSummary(below: root))
        XCTAssertFalse(PoolFile.stalled)

        // the pool itself: a project, an item, read back – also from the folder on the drive
        let pool = TaskPool(poolPath: path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "demo")])
        let item = try pool.createItem(project: "demo", title: "Über die Freigabe")
        XCTAssertEqual(pool.loadItems(project: "demo").map(\.id), [item.id])
        XCTAssertEqual(TaskPool(poolPath: local.path, machineName: "m").loadItems(project: "demo").map(\.title), ["Über die Freigabe"])
        XCTAssertEqual(pool.loadProjects().map(\.name), ["demo"])
    }
}
#endif
