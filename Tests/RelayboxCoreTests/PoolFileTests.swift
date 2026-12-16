import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Paths a test looked at – shared with `@Sendable` overrides.
final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []

    func add(_ path: String) {
        lock.lock()
        seen.append(path)
        lock.unlock()
    }

    func count(_ path: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return seen.filter { $0 == path }.count
    }
}

final class PoolFileTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-poolfile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        PoolFile.lstatOverride = nil
        PoolFile.ubiquitousOverride = nil
        PoolFile.beforeOpenHook = nil
        PoolFile.descriptorPresenceOverride = nil
        env.restore()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ name: String, _ text: String = "x") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    // MARK: pure rules

    func testKDriveStatusValues() {
        XCTAssertEqual(PoolFile.kDrivePresence(status: "O"), .onlineOnly(.kDrive))
        XCTAssertEqual(PoolFile.kDrivePresence(status: "H30"), .loading(.kDrive))
        XCTAssertEqual(PoolFile.kDrivePresence(status: "H"), .loading(.kDrive))
        XCTAssertNil(PoolFile.kDrivePresence(status: "F"))
        XCTAssertNil(PoolFile.kDrivePresence(status: ""))
        XCTAssertNil(PoolFile.kDrivePresence(status: nil))
    }

    func testSuffixService() {
        XCTAssertEqual(PoolFile.suffixService(fileName: "V-1.json.nextcloud"), .nextcloud)
        XCTAssertEqual(PoolFile.suffixService(fileName: "projects.conf.owncloud"), .ownCloud)
        XCTAssertNil(PoolFile.suffixService(fileName: "V-1.json"))
        XCTAssertNil(PoolFile.suffixService(fileName: ".nextcloud"), "only the ending alone is no placeholder of a file")
    }

    func testFileProviderServiceFromSystemFoldersAnywhereInThePath() {
        let cases: [(String, OnDemandService?)] = [
            ("/Users/anna/Library/CloudStorage/OneDrive-Privat/Pool", .oneDrive),
            ("/Users/anna/Library/CloudStorage/Dropbox/Pool", .dropbox),
            ("/Users/anna/Library/CloudStorage/GoogleDrive-anna@example.org/Meine Ablage/Pool", .googleDrive),
            ("/Users/anna/Library/CloudStorage/Box-Box/Pool", .box),
            ("/Users/anna/Library/CloudStorage/Nextcloud-anna@cloud.example/Pool", .nextcloud),
            ("/Users/anna/Library/CloudStorage/ownCloud-anna/Pool", .ownCloud),
            ("/Users/anna/Library/CloudStorage/kDrive-anna/Pool", .kDrive),
            ("/Users/anna/Library/CloudStorage/ProtonDrive-anna/Pool", .other(name: "ProtonDrive")),
            ("/Volumes/Daten/Library/CloudStorage/OneDrive-Firma/Pool", .oneDrive),
            ("/Users/anna/Library/Mobile Documents/com~apple~CloudDocs/Pool", .iCloud),
            ("/Users/anna/OneDrive/Pool", nil),
            ("/Users/anna/Dropbox/Pool", nil),
            ("/home/ben/Nextcloud/Pool", nil),
        ]
        for (path, expected) in cases {
            XCTAssertEqual(PoolFile.fileProviderService(path: path), expected, path)
        }
    }

    func testDebugVariableWithAndWithoutService() {
        let env1 = [PoolFile.debugOnlineOnlyVariable: "abc:onedrive"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "xabcx.json", environment: env1), .oneDrive)
        XCTAssertNil(PoolFile.debugOnlineOnly(name: "other.json", environment: env1))
        let env2 = [PoolFile.debugOnlineOnlyVariable: "abc"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "abc.json", environment: env2), .kDrive, "kDrive is the default")
        let env3 = [PoolFile.debugOnlineOnlyVariable: "abc:unbekannt"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "abc.json", environment: env3), .other(name: nil))
        let env4 = [PoolFile.debugOnlineOnlyVariable: "a:b"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "xa:by", environment: env4), .kDrive, "an unknown word after the colon is part of the name")
        XCTAssertNil(PoolFile.debugOnlineOnly(name: "abc.json", environment: [:]))
    }

    func testDebugVariableActsOnPresence() throws {
        let url = try write("projects.conf")
        env.set(PoolFile.debugOnlineOnlyVariable, "projects:dropbox")
        XCTAssertEqual(try PoolFile.presence(of: url), .onlineOnly(.dropbox))
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
    }

    func testOverrideWins() throws {
        let url = try write("a.json")
        PoolFile.presenceOverride = { $0.lastPathComponent == "a.json" ? .loading(.box) : nil }
        XCTAssertEqual(try PoolFile.presence(of: url), .loading(.box))
    }

    // MARK: files on disk

    func testLocalAndMissingFile() throws {
        let url = try write("organize.json", "{}")
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("fehlt.json")), .missing)
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("ordner/fehlt.json"), root: tmp), .missing)
    }

    func testMissingFileWithNextcloudPlaceholderNextToItIsOnlineOnly() throws {
        for name in ["UMGEZOGEN.json", "projects/demo/features/f1.json", "projects.conf"] {
            _ = try write(name + ".nextcloud", "")
            XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent(name), root: tmp), .onlineOnly(.nextcloud), name)
        }
        _ = try write("archive/x.json.owncloud", "")
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("archive/x.json"), root: tmp), .onlineOnly(.ownCloud))
        // the placeholder file itself
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("projects.conf.nextcloud")), .onlineOnly(.nextcloud))
    }

    func testDatalessParentFolderMakesEverythingInsideOnlineOnlyWithoutLookingAtTheFile() throws {
        let root = URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/OneDrive-Privat/Pool")
        let file = root.appendingPathComponent("projects/demo/tasks/abc.json")
        let log = PathLog()
        PoolFile.lstatOverride = { path in
            log.add(path)
            if path == root.path || path == root.appendingPathComponent("projects").path
                || path == root.appendingPathComponent("projects/demo").path {
                return .found(dataless: false, directory: true)
            }
            if path == root.appendingPathComponent("projects/demo/tasks").path { return .found(dataless: true, directory: true) }
            return .found(dataless: false, directory: false)
        }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.oneDrive))
        XCTAssertEqual(log.count(file.path), 0, "the file in a dataless folder is never looked up")

        // a memo looks at each folder once per run
        let memo = PoolFile.FolderMemo()
        _ = try PoolFile.presence(of: file, root: root, memo: memo)
        _ = try PoolFile.presence(of: root.appendingPathComponent("projects/demo/tasks/def.json"), root: root, memo: memo)
        XCTAssertEqual(log.count(root.path), 2, "once without memo, once with it")
    }

    func testDatalessFileGetsTheServiceOfItsFolderOrAsksICloud() throws {
        let root = URL(fileURLWithPath: "/Users/anna/Documents/Pool")
        let file = root.appendingPathComponent("projects.conf")
        PoolFile.lstatOverride = { path in
            path == file.path ? .found(dataless: true, directory: false) : .found(dataless: false, directory: true)
        }
        PoolFile.ubiquitousOverride = { _ in true }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.iCloud))
        PoolFile.ubiquitousOverride = { _ in false }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.other(name: nil)))

        let dropbox = URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/Dropbox/Pool")
        PoolFile.lstatOverride = { path in
            path.hasSuffix(".json") ? .found(dataless: true, directory: false) : .found(dataless: false, directory: true)
        }
        XCTAssertEqual(try PoolFile.presence(of: dropbox.appendingPathComponent("organize.json"), root: dropbox), .onlineOnly(.dropbox))
    }

    func testFailingLookIsNeverLocal() {
        let file = URL(fileURLWithPath: "/Users/anna/Pool/projects.conf")
        PoolFile.lstatOverride = { _ in .failed(EIO) }
        XCTAssertThrowsError(try PoolFile.presence(of: file)) { error in
            guard case TaskPool.PoolError.unreadable("projects.conf", _) = error else { return XCTFail("\(error)") }
        }
        // a folder above that can't be looked at
        PoolFile.lstatOverride = { path in path == "/Users/anna/Pool" ? .failed(EIO) : .found(dataless: false, directory: false) }
        XCTAssertThrowsError(try PoolFile.presence(of: file, root: URL(fileURLWithPath: "/Users/anna/Pool")))
    }

    #if canImport(Darwin)
    private func setAttribute(_ name: String, _ value: String, at url: URL) {
        let bytes = Array(value.utf8)
        XCTAssertEqual(setxattr(url.path, name, bytes, bytes.count, 0, 0), 0)
    }

    func testKDriveAttributeOnARealFile() throws {
        let url = try write("V-1.json")
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .onlineOnly(.kDrive))
        setAttribute(PoolFile.kDriveStatusAttribute, "H12", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .loading(.kDrive))
        setAttribute(PoolFile.kDriveStatusAttribute, "F", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
    }

    func testKeptLocalFromKDrivePinState() throws {
        let folder = tmp.appendingPathComponent("Pool")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(PoolFile.keptLocal(folder: folder))
        setAttribute(PoolFile.kDrivePinAttribute, "P", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), true)
        setAttribute(PoolFile.kDrivePinAttribute, "U", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), false)
        setAttribute(PoolFile.kDrivePinAttribute, "E", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), false)
    }
    #endif

    // MARK: reading and listing (RF-2)

    func testReadLocalMissingAndZeroBytes() throws {
        let url = try write("organize.json", "{\"a\":1}")
        XCTAssertEqual(try PoolFile.read(url), Data("{\"a\":1}".utf8))
        XCTAssertNil(try PoolFile.readIfPresent(tmp.appendingPathComponent("fehlt.json")))
        XCTAssertThrowsError(try PoolFile.read(tmp.appendingPathComponent("fehlt.json"))) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoSuchFile)
        }
        XCTAssertEqual(try PoolFile.read(try write("leer.json", "")), Data(), "empty is the parser's business")
        let zeros = tmp.appendingPathComponent("nullen.json")
        try Data(repeating: 0, count: 64).write(to: zeros)
        XCTAssertThrowsError(try PoolFile.read(zeros)) { error in
            guard case TaskPool.PoolError.unreadable("nullen.json", PoolFile.notFullyLoadedReason) = error else { return XCTFail("\(error)") }
        }
    }

    func testOnlineOnlyFileIsNeverOpened() throws {
        let url = try write("V-1.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        PoolFile.presenceOverride = { $0.lastPathComponent == "V-1.json" ? .onlineOnly(.dropbox) : nil }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("V-1.json", .dropbox) = error else { return XCTFail("\(error)") }
        }
        PoolFile.presenceOverride = nil
        guard getuid() != 0 else { return }  // root reads files without rights
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.unreadable("V-1.json", "keine Leserechte") = error else { return XCTFail("\(error)") }
        }
    }

    func testStateThatChangesBetweenLookAndOpenIsCaughtAtTheOpenFile() throws {
        let url = try write("projects.conf", "")
        PoolFile.descriptorPresenceOverride = { _ in .onlineOnly(.oneDrive) }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .oneDrive) = error else { return XCTFail("\(error)") }
        }
    }

    #if canImport(Darwin)
    func testKDriveAttributeSetAfterTheFirstLookIsCaughtAtTheOpenFile() throws {
        let url = try write("projects.conf", "Demo\t-\n")
        PoolFile.beforeOpenHook = { opened in
            let bytes = Array("O".utf8)
            _ = setxattr(opened.path, PoolFile.kDriveStatusAttribute, bytes, bytes.count, 0, 0)
        }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .kDrive) = error else { return XCTFail("\(error)") }
        }
    }

    func testKDriveOnlineOnlyFileIsNotOpened() throws {
        // (macOS needs read rights for the attribute itself, so „mode 000“ is shown with the override above; here the
        // hook before opening proves it)
        let url = try write("V-2.json")
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: url)
        let log = PathLog()
        PoolFile.beforeOpenHook = { log.add($0.path) }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("V-2.json", .kDrive) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(log.count(url.path), 0, "never got as far as opening")
        setAttribute(PoolFile.kDriveStatusAttribute, "F", at: url)
        XCTAssertEqual(try PoolFile.read(url), Data("x".utf8))
        XCTAssertEqual(log.count(url.path), 1)
    }
    #endif

    func testFIFOReturnsInsteadOfHanging() throws {
        let url = tmp.appendingPathComponent("rohr.json")
        XCTAssertEqual(mkfifo(url.path, 0o644), 0)
        let start = Date()
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.unreadable("rohr.json", _) = error else { return XCTFail("\(error)") }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testOnlineOnlyFolderIsNotListed() throws {
        let dir = tmp.appendingPathComponent("tasks")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        PoolFile.presenceOverride = { $0.lastPathComponent == "tasks" ? .onlineOnly(.googleDrive) : nil }
        XCTAssertThrowsError(try PoolFile.list(dir, root: tmp)) { error in
            guard case TaskPool.PoolError.notLocal("tasks", .googleDrive) = error else { return XCTFail("\(error)") }
        }
        PoolFile.presenceOverride = nil
        XCTAssertEqual(try PoolFile.list(tmp.appendingPathComponent("fehlt"), root: tmp), [])
        guard getuid() != 0 else { return }  // root lists folders without rights
        XCTAssertThrowsError(try PoolFile.list(dir, root: tmp), "listed: no rights") { error in
            guard case TaskPool.PoolError.unreadable("tasks", _) = error else { return XCTFail("\(error)") }
        }
    }

    func testFirstNotLocalBelowAFolder() throws {
        _ = try write("a/b/c.json")
        _ = try write("a/d.json")
        XCTAssertNil(PoolFile.firstNotLocal(below: tmp))
        PoolFile.presenceOverride = { $0.lastPathComponent == "c.json" ? .loading(.box) : nil }
        let hit = try XCTUnwrap(PoolFile.firstNotLocal(below: tmp))
        XCTAssertEqual(hit.path, "a/b/c.json")
        XCTAssertEqual(hit.service, .box)
        PoolFile.presenceOverride = { $0.lastPathComponent == "b" ? .onlineOnly(.iCloud) : nil }
        XCTAssertEqual(PoolFile.firstNotLocal(below: tmp)?.path, "a/b")
    }
}
