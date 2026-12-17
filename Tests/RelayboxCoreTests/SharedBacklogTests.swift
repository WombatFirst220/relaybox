import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// `TaskPool` reading and writing the copy of a shared backlog in the state folder (RF-17). The copies are laid out by
/// hand here (`SharedBacklog.connect`/`create` come with RF-18) – no git, no network.
final class SharedBacklogTests: XCTestCase {
    private var tmp: URL!
    private var poolDir: URL!
    private var state: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-shared-\(UUID().uuidString)")
        poolDir = tmp.appendingPathComponent("pool")
        state = tmp.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: poolDir, withIntermediateDirectories: true)
        env.isolateState(at: tmp.appendingPathComponent("state-from-env"))
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: helpers

    private let remote = "https://github.com/anna/wetterstation.git"

    /// A pool with the project `wetterstation` (address `remote`) whose backlog is shared, and – unless `copy` is false –
    /// a copy of it in `state` (marker with `format`, origin `origin`).
    @discardableResult
    private func sharedPool(pool: URL? = nil, state: URL? = nil, remote: String? = nil, copy: Bool = true, format: Int = 1,
                            origin: String? = nil) throws -> TaskPool {
        let p = TaskPool(poolPath: (pool ?? poolDir).path, machineName: "buero-mac", stateDir: state ?? self.state)
        try p.saveProjects([ProjectEntry(name: "wetterstation", remote: remote ?? self.remote), ProjectEntry(name: "privat")])
        try p.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        if copy {
            let dir = SharedBacklog.copyDir(project: "wetterstation", stateDir: state ?? self.state)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"angelegt": "2026-12-16T10:00:00Z", "format": \#(format)}"#
                .write(to: dir.appendingPathComponent(SharedBacklog.markerFileName), atomically: true, encoding: .utf8)
            try (SharedBacklog.normalizedRemote(origin ?? remote ?? self.remote) + "\n")
                .write(to: SharedBacklog.originFile(project: "wetterstation", stateDir: state ?? self.state), atomically: true, encoding: .utf8)
        }
        // a fresh instance: the setting is read once per instance
        return TaskPool(poolPath: (pool ?? poolDir).path, machineName: "buero-mac", stateDir: state ?? self.state)
    }

    private var copyDir: URL { SharedBacklog.copyDir(project: "wetterstation", stateDir: state) }

    /// Every regular file below `dir`, relative, sorted.
    private func files(below dir: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [String] = []
        let base = dir.resolvingSymlinksInPath().path
        for case let url as URL in walker {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                out.append(String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1)))
            }
        }
        return out.sorted()
    }

    /// The pool's files except the settings Relaybox writes there anyway.
    private func itemFilesInPool() -> [String] {
        files(below: poolDir).filter { $0 != "organize.json" && $0 != "projects.conf" }
    }

    private func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    // MARK: where things land

    func testItemsFeaturesAndAttachmentsOfASharedProjectLandInTheCopy() throws {
        let pool = try sharedPool()
        XCTAssertEqual(try pool.projectRoot("wetterstation").path, copyDir.path)
        XCTAssertEqual(try pool.projectRoot("privat").path, poolDir.appendingPathComponent("projects/privat").path)

        let item = try pool.createItem(project: "wetterstation", title: "Regenmesser")
        XCTAssertEqual(item.number, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyDir.appendingPathComponent("tasks/\(item.id).json").path))
        let withPicture = try pool.saveAttachment(data: Data("bild".utf8), filename: "skizze.png", to: item)
        XCTAssertEqual(withPicture.attachments, ["skizze.png"])
        XCTAssertEqual(try Data(contentsOf: copyDir.appendingPathComponent("attachments/\(item.id)/skizze.png")), Data("bild".utf8))
        XCTAssertEqual(try pool.listAttachments(of: withPicture), ["skizze.png"])
        XCTAssertEqual(try pool.readAttachment(filename: "skizze.png", of: withPicture), Data("bild".utf8))
        XCTAssertEqual(pool.attachmentURL(filename: "skizze.png", of: withPicture)?.path,
                       copyDir.appendingPathComponent("attachments/\(item.id)/skizze.png").path)
        let feature = try pool.createFeature(project: "wetterstation", title: "Messwerte")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyDir.appendingPathComponent("features/\(feature.id).json").path))
        XCTAssertEqual(pool.loadFeatures(project: "wetterstation").map(\.title), ["Messwerte"])
        XCTAssertEqual(pool.scanItems(project: "wetterstation").items.map(\.title), ["Regenmesser"])
        XCTAssertEqual(try pool.update(id: item.id, project: "wetterstation") { $0.stage = .build }?.stage, .build)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.stage, .build)
        XCTAssertEqual(itemFilesInPool(), [], "nothing of the shared project lies in the pool")

        // a private project and the inbox stay in the pool
        let own = try pool.createItem(project: "privat", title: "Eigenes")
        let idea = try pool.createItem(project: nil, title: "Idee")
        XCTAssertEqual(itemFilesInPool(), ["inbox/\(idea.id).json", "projects/privat/tasks/\(own.id).json"].sorted())
    }

    func testMovingAnItemBetweenThePoolAndASharedBacklogCopiesItAndItsAttachments() throws {
        let pool = try sharedPool()
        let idea = try pool.createItem(project: nil, title: "Windfahne")
        _ = try pool.saveAttachment(data: Data("a".utf8), filename: "a.png", to: idea)
        let moved = try XCTUnwrap(try pool.moveItem(id: idea.id, from: nil, to: "wetterstation"))
        XCTAssertEqual(moved.project, "wetterstation")
        XCTAssertEqual(moved.number, 1)
        XCTAssertEqual(files(below: copyDir).filter { $0 != SharedBacklog.markerFileName },
                       ["attachments/\(idea.id)/a.png", "tasks/\(idea.id).json"])
        XCTAssertEqual(itemFilesInPool(), [], "the source went once the copy was there")
        XCTAssertEqual(try pool.readAttachment(filename: "a.png", of: moved), Data("a".utf8))

        // and on into a private project of the pool
        let back = try XCTUnwrap(try pool.moveItem(id: idea.id, from: "wetterstation", to: "privat"))
        XCTAssertEqual(back.project, "privat")
        XCTAssertEqual(itemFilesInPool(), ["projects/privat/attachments/\(idea.id)/a.png", "projects/privat/tasks/\(idea.id).json"])
        XCTAssertEqual(files(below: copyDir), [SharedBacklog.markerFileName])
        XCTAssertTrue(pool.scanItems(project: "wetterstation").items.isEmpty)
    }

    // MARK: no copy, no setting, a foreign copy, a newer format

    func testSharedWithoutACopyReadsNothingAndWritesNowhere() throws {
        let pool = try sharedPool(copy: false)
        let scan = pool.scanItems(project: "wetterstation")
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertTrue(scan.notConnected)
        XCTAssertFalse(scan.settingUnreadable)
        XCTAssertTrue(pool.scanFeatures(project: "wetterstation").notConnected)
        XCTAssertThrowsError(try pool.createItem(project: "wetterstation", title: "x")) { error in
            guard case TaskPool.PoolError.sharedBacklogMissing("wetterstation") = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("noch nicht geholt"), error.localizedDescription)
            XCTAssertFalse((error as? TaskPool.PoolError)?.appMessage.contains("rb ") ?? true)
        }
        XCTAssertThrowsError(try pool.saveItem(WorkItem(project: "wetterstation", title: "x")))
        XCTAssertThrowsError(try pool.saveFeature(Feature(project: "wetterstation", title: "f")))
        XCTAssertThrowsError(try pool.createFeature(project: "wetterstation", title: "f"))
        XCTAssertThrowsError(try pool.saveAttachment(data: Data(), filename: "a.png", to: WorkItem(project: "wetterstation", title: "x")))
        XCTAssertThrowsError(try pool.projectRoot("wetterstation"))
        let idea = try pool.createItem(project: nil, title: "Idee")
        XCTAssertThrowsError(try pool.moveItem(id: idea.id, from: nil, to: "wetterstation"))
        XCTAssertEqual(itemFilesInPool(), ["inbox/\(idea.id).json"], "never silently into the pool")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyDir.path))
    }

    func testUnreadableSettingReadsNothingAndWritesNowhere() throws {
        let pool = try sharedPool()
        let organize = poolDir.appendingPathComponent("organize.json")
        for setup in ["nur online", "kaputt"] {
            let fresh = TaskPool(poolPath: poolDir.path, machineName: "m", stateDir: state)
            if setup == "nur online" {
                PoolFile.presenceOverride = { $0.lastPathComponent == "organize.json" ? .onlineOnly(.kDrive) : nil }
            } else {
                PoolFile.presenceOverride = nil
                try Data(#"{"backlogs":{"wetterstation":"#.utf8).write(to: organize)
            }
            for project in ["wetterstation", "privat"] {
                let scan = fresh.scanItems(project: project)
                XCTAssertTrue(scan.items.isEmpty, setup)
                XCTAssertTrue(scan.settingUnreadable, "\(setup): unknown is never private (\(project))")
                // the folder problem is what kept organize.json from being read – the notices about the pool still fit
                if setup == "nur online" {
                    guard case .notLocal("organize.json", .kDrive)? = scan.folderProblem else { return XCTFail("\(String(describing: scan.folderProblem))") }
                    XCTAssertEqual(fresh.unreadItems(in: [project]).notLocalFolders, 1, setup)
                } else {
                    XCTAssertEqual(fresh.unreadItems(in: [project]).unreadableFolders, 1, setup)
                }
                XCTAssertThrowsError(try fresh.createItem(project: project, title: "x")) { error in
                    guard case TaskPool.PoolError.backlogSettingUnreadable(project) = error else { return XCTFail("\(setup): \(error)") }
                    XCTAssertTrue(error.localizedDescription.contains("nicht lesbar"), error.localizedDescription)
                }
            }
            XCTAssertEqual(fresh.scanItems(project: nil).settingUnreadable, false, "the inbox always lies in the pool")
            XCTAssertEqual(itemFilesInPool(), [], setup)
            XCTAssertEqual(files(below: copyDir), [SharedBacklog.markerFileName], setup)
        }
        _ = pool
    }

    func testNoOrganizeJSONAtAllIsPrivate() throws {
        let pool = TaskPool(poolPath: poolDir.path, machineName: "m", stateDir: state)
        let item = try pool.createItem(project: "neu", title: "x")
        XCTAssertEqual(itemFilesInPool(), ["projects/neu/tasks/\(item.id).json"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path), "a private project never touches the state folder")
    }

    /// Two pools with a project `wetterstation` each (different repositories) on one machine: the second never reads or
    /// writes the copy of the first.
    func testACopyOfAnotherRepositoryIsNeitherReadNorWritten() throws {
        let first = try sharedPool()
        let item = try first.createItem(project: "wetterstation", title: "vom ersten Pool")
        let otherPool = tmp.appendingPathComponent("pool2")
        try FileManager.default.createDirectory(at: otherPool, withIntermediateDirectories: true)
        let second = TaskPool(poolPath: otherPool.path, machineName: "m", stateDir: state)
        try second.saveProjects([ProjectEntry(name: "wetterstation", remote: "git@tfs.example:Firma/Wetterstation.git")])
        try second.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        let fresh = TaskPool(poolPath: otherPool.path, machineName: "m", stateDir: state)
        let scan = fresh.scanItems(project: "wetterstation")
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertTrue(scan.notConnected)
        XCTAssertThrowsError(try fresh.createItem(project: "wetterstation", title: "x")) { error in
            guard case TaskPool.PoolError.sharedBacklogForeign("wetterstation", "github.com/anna/wetterstation") = error else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("anderen Repo"), error.localizedDescription)
        }
        XCTAssertThrowsError(try fresh.update(id: item.id, project: "wetterstation") { $0.title = "überschrieben" })
        XCTAssertEqual(first.loadItem(id: item.id, project: "wetterstation")?.title, "vom ersten Pool")
        XCTAssertEqual(files(below: copyDir).count, 2, "marker and the one item")
        // the same address written another way is no foreign copy
        try second.saveProjects([ProjectEntry(name: "wetterstation", remote: "git@github.com:Anna/Wetterstation.git")])
        XCTAssertEqual(TaskPool(poolPath: otherPool.path, machineName: "m", stateDir: state)
            .scanItems(project: "wetterstation").items.map(\.title), ["vom ersten Pool"])
        // without an address in the pool, nothing is compared here
        try second.saveProjects([ProjectEntry(name: "wetterstation")])
        XCTAssertFalse(TaskPool(poolPath: otherPool.path, machineName: "m", stateDir: state).scanItems(project: "wetterstation").notConnected)
    }

    func testANewerFormatIsOnlyRead() throws {
        let pool = try sharedPool()
        let item = try pool.createItem(project: "wetterstation", title: "schon da")
        let newer = try sharedPool(format: 2)
        XCTAssertEqual(newer.scanItems(project: "wetterstation").items.map(\.title), ["schon da"])
        XCTAssertFalse(newer.scanItems(project: "wetterstation").notConnected)
        XCTAssertThrowsError(try newer.update(id: item.id, project: "wetterstation") { $0.title = "neu" }) { error in
            guard case TaskPool.PoolError.sharedBacklogNewer("wetterstation") = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("neueren Relaybox"), error.localizedDescription)
        }
        XCTAssertThrowsError(try newer.createItem(project: "wetterstation", title: "x"))
        XCTAssertThrowsError(try newer.saveFeature(Feature(project: "wetterstation", title: "f")))
        XCTAssertEqual(newer.loadItem(id: item.id, project: "wetterstation")?.title, "schon da")
    }

    // MARK: keys this version doesn't know

    func testUnknownKeysOfASharedItemSurviveUpdateAndSave() throws {
        let pool = try sharedPool()
        let item = try pool.createItem(project: "wetterstation", title: "Regenmesser",
                                       criteria: [Criterion(id: "k1", text: "misst"), Criterion(id: "k2", text: "zeigt")])
        _ = try pool.update(id: item.id, project: "wetterstation") {
            $0.notes.append(ItemNote(id: "n1", machine: "buero-mac", text: "erste Notiz"))
            $0.featureID = "feature-1"
        }
        // a newer version on another machine added keys at the top, in a note and in a criterion
        let url = copyDir.appendingPathComponent("tasks/\(item.id).json")
        var raw = try json(url)
        raw["dienst"] = ["lauf": 3]
        var notes = try XCTUnwrap(raw["notes"] as? [[String: Any]])
        notes[0]["person"] = "Ben"
        raw["notes"] = notes
        var criteria = try XCTUnwrap(raw["criteria"] as? [[String: Any]])
        criteria[1]["gewicht"] = 2
        raw["criteria"] = criteria
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: url)

        _ = try pool.update(id: item.id, project: "wetterstation") {
            $0.title = "Regenmesser 2"
            $0.featureID = nil
            $0.criteria[1].checked = true
            $0.notes.append(ItemNote(id: "n2", machine: "buero-mac", text: "zweite"))
        }
        raw = try json(url)
        XCTAssertEqual(raw["title"] as? String, "Regenmesser 2")
        XCTAssertEqual(raw["dienst"] as? [String: Int], ["lauf": 3], "an unknown key at the top stays")
        XCTAssertNil(raw["featureID"], "a known key this version leaves out is removed, not kept")
        let notesAfter = try XCTUnwrap(raw["notes"] as? [[String: Any]])
        XCTAssertEqual(notesAfter.map { $0["id"] as? String }, ["n1", "n2"])
        XCTAssertEqual(notesAfter[0]["person"] as? String, "Ben", "an unknown key in a note stays")
        XCTAssertEqual(notesAfter[0]["text"] as? String, "erste Notiz")
        let criteriaAfter = try XCTUnwrap(raw["criteria"] as? [[String: Any]])
        XCTAssertEqual(criteriaAfter[1]["gewicht"] as? Int, 2, "an unknown key in a criterion stays")
        XCTAssertEqual(criteriaAfter[1]["checked"] as? Bool, true)

        // saveItem of a loaded copy keeps them as well
        var loaded = try XCTUnwrap(pool.loadItem(id: item.id, project: "wetterstation"))
        loaded.details = "neu"
        try pool.saveItem(loaded)
        raw = try json(url)
        XCTAssertEqual(raw["dienst"] as? [String: Int], ["lauf": 3])
        XCTAssertEqual((raw["notes"] as? [[String: Any]])?.first?["person"] as? String, "Ben")
        XCTAssertEqual(raw["details"] as? String, "neu")
    }

    func testUnknownKeysOfASharedFeatureSurvive() throws {
        let pool = try sharedPool()
        var feature = try pool.createFeature(project: "wetterstation", title: "Messwerte")
        let url = copyDir.appendingPathComponent("features/\(feature.id).json")
        var raw = try json(url)
        raw["updated"] = "2026-12-16T10:00:00Z"
        try JSONSerialization.data(withJSONObject: raw).write(to: url)
        feature.title = "Messwerte 2"
        try pool.saveFeature(feature)
        raw = try json(url)
        XCTAssertEqual(raw["updated"] as? String, "2026-12-16T10:00:00Z")
        XCTAssertEqual(raw["title"] as? String, "Messwerte 2")
    }

    /// Without anything unknown in the file, a shared item is written byte for byte like a private one.
    func testWithoutUnknownKeysTheBytesAreThoseOfTheEncoder() throws {
        let pool = try sharedPool()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let item = WorkItem(id: "fest", number: 1, project: "wetterstation", title: "x", created: date, updated: date)
        try pool.saveItem(item, keepUpdated: true)
        try pool.saveItem(item, keepUpdated: true)
        let shared = try Data(contentsOf: copyDir.appendingPathComponent("tasks/fest.json"))
        var own = item
        own.project = "privat"
        try pool.saveItem(own, keepUpdated: true)
        let pooled = try Data(contentsOf: poolDir.appendingPathComponent("projects/privat/tasks/fest.json"))
        XCTAssertEqual(String(decoding: shared, as: UTF8.self),
                       String(decoding: pooled, as: UTF8.self).replacingOccurrences(of: "\"privat\"", with: "\"wetterstation\""))
    }

    // MARK: the setting is read once

    func testOrganizeJSONIsReadOncePerInstance() throws {
        let pool = try sharedPool()
        _ = try pool.createItem(project: "wetterstation", title: "x")
        let counter = Counter()
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "organize.json" { counter.add() }
            return nil
        }
        let fresh = TaskPool(poolPath: poolDir.path, machineName: "m", stateDir: state)
        _ = fresh.scanItems(project: "wetterstation")
        let afterOne = counter.value
        XCTAssertGreaterThan(afterOne, 0)
        for i in 0..<100 {
            if i % 2 == 0 {
                _ = fresh.scanItems(project: i % 4 == 0 ? "wetterstation" : "privat")
            } else {
                _ = fresh.loadFeatures(project: "wetterstation")
            }
        }
        XCTAssertEqual(counter.value, afterOne, "100 accesses, one read of organize.json")
        // setting it forgets what was learned
        try fresh.setBacklogSetting(.private, for: "wetterstation")
        XCTAssertTrue(fresh.scanItems(project: "wetterstation").items.isEmpty, "private now: the pool's empty folder")
        try fresh.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        XCTAssertEqual(fresh.scanItems(project: "wetterstation").items.count, 1)
    }

    // MARK: the lock

    func testASecondLockRunsIntoTheTimeLimit() throws {
        // held by another process (another open file description of the lock file)
        try SharedBacklog.makeBacklogsDir(stateDir: state)
        let lockPath = SharedBacklog.lockFile(project: "wetterstation", stateDir: state).path
        let fd = open(lockPath, O_RDWR | O_CREAT, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let start = Date()
        XCTAssertThrowsError(try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) { XCTFail("ran") }) { error in
            guard case TaskPool.PoolError.sharedBacklogBusy("wetterstation") = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("gerade"), error.localizedDescription)
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.3)
        // another project isn't held
        XCTAssertEqual(try SharedBacklog.withLock(project: "andere", stateDir: state, timeout: 0.3) { 7 }, 7)
        flock(fd, LOCK_UN)
        close(fd)
        XCTAssertEqual(try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) { 1 }, 1)
    }

    func testTheLockIsReentrantOnItsThreadAndWaitedForByAnother() throws {
        let inner = try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) {
            try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) { "innen" }
        }
        XCTAssertEqual(inner, "innen")
        let other = Counter()
        try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) {
            let done = DispatchSemaphore(value: 0)
            let stateDir = state!
            Thread.detachNewThread {
                do {
                    try SharedBacklog.withLock(project: "wetterstation", stateDir: stateDir, timeout: 0.2) {}
                } catch {
                    other.add()
                }
                done.signal()
            }
            done.wait()
        }
        XCTAssertEqual(other.value, 1, "another thread waits like another process")
        // released again
        XCTAssertNoThrow(try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) {})
    }

    func testWritesIntoASharedProjectWaitForItsLock() throws {
        let pool = try sharedPool()
        let item = try pool.createItem(project: "wetterstation", title: "x")
        let lockPath = SharedBacklog.lockFile(project: "wetterstation", stateDir: state).path
        let fd = open(lockPath, O_RDWR | O_CREAT, 0o600)
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        defer { flock(fd, LOCK_UN); close(fd) }
        // the private project doesn't wait
        XCTAssertNoThrow(try pool.createItem(project: "privat", title: "y"))
        let start = Date()
        XCTAssertThrowsError(try pool.update(id: item.id, project: "wetterstation") { $0.title = "z" }) { error in
            guard case TaskPool.PoolError.sharedBacklogBusy = error else { return XCTFail("\(error)") }
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), SharedBacklog.lockTimeout - 0.5)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.title, "x")
    }

    #if !os(Windows)
    func testTheBacklogsFolderIsOnlyForItsOwner() throws {
        try SharedBacklog.makeBacklogsDir(stateDir: state)
        let dir = SharedBacklog.backlogsDir(stateDir: state).path
        let rights = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: dir)[.posixPermissions] as? Int)
        XCTAssertEqual(rights & 0o777, 0o700)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        try SharedBacklog.makeBacklogsDir(stateDir: state)
        XCTAssertEqual(try XCTUnwrap(FileManager.default.attributesOfItem(atPath: dir)[.posixPermissions] as? Int) & 0o777, 0o700)
    }
    #endif

    // MARK: addresses

    func testNormalizedRemote() {
        let cases: [(String, String)] = [
            ("https://github.com/anna/wetterstation.git", "github.com/anna/wetterstation"),
            ("https://Anna:geheim@GitHub.com/Anna/Wetterstation.git/", "github.com/anna/wetterstation"),
            ("git@github.com:anna/wetterstation.git", "github.com/anna/wetterstation"),
            ("ssh://git@github.com/anna/wetterstation", "github.com/anna/wetterstation"),
            ("ssh://git@bauserver:2222/repos/wetter.git", "bauserver:2222/repos/wetter"),
            ("https://anna@dev.azure.com/firma/Projekt/_git/Wetter", "dev.azure.com/firma/projekt/_git/wetter"),
            ("http://tfs.example:8080/tfs/Sammlung/_git/Wetter", "tfs.example:8080/tfs/sammlung/_git/wetter"),
            ("bauserver:/srv/git/wetter.git", "bauserver/srv/git/wetter"),
            ("/srv/git/wetter.git", "/srv/git/wetter"),
            ("file:///srv/git/wetter.git", "/srv/git/wetter"),
            ("  https://github.com/anna/x  ", "github.com/anna/x"),
            ("C:\\Repos\\Wetter.git", "c:/repos/wetter"),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(SharedBacklog.normalizedRemote(raw), expected, raw)
        }
        XCTAssertFalse(SharedBacklog.normalizedRemote("https://anna:token123@github.com/a/b").contains("token123"))
    }

    func testOverlayKeepsUnknownKeysAndTakesKnownOnesFromTheFreshVersion() {
        let old: [String: Any] = ["a": 1, "b": 2, "x": "fremd", "list": [["id": "1", "t": "alt", "y": true], ["id": "2", "t": "weg"]]]
        let fresh: [String: Any] = ["a": 10, "list": [["id": "3", "t": "neu"], ["id": "1", "t": "geändert"]]]
        let out = TaskPool.overlay(fresh, on: old, known: ["a", "b", "list"], nested: ["list": ["id", "t"]])
        XCTAssertEqual(out["a"] as? Int, 10)
        XCTAssertNil(out["b"], "known, left out by the fresh version: removed")
        XCTAssertEqual(out["x"] as? String, "fremd")
        let list = out["list"] as? [[String: Any]] ?? []
        XCTAssertEqual(list.map { $0["id"] as? String }, ["3", "1"], "order and entries of the fresh version")
        XCTAssertEqual(list[1]["t"] as? String, "geändert")
        XCTAssertEqual(list[1]["y"] as? Bool, true)
    }
}

/// A counter several threads may add to.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
