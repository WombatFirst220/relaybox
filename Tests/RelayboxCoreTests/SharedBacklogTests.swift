import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
import WinSDK
#endif

/// `TaskPool` reading and writing the copy of a shared backlog in the state folder (RF-17) – copies laid out by hand,
/// no git – and connecting, creating and carrying it with real git against bare repositories in temp folders
/// (RF-18, RF-19; never over the network, `GIT_CONFIG_GLOBAL` points at a test file).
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
        // git sees only a test configuration: no settings, helpers or signing of the machine running the tests
        let gitConfig = tmp.appendingPathComponent("gitconfig")
        try "[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n"
            .write(to: gitConfig, atomically: true, encoding: .utf8)
        env.set("GIT_CONFIG_GLOBAL", gitConfig.path)
        env.set("GIT_CONFIG_NOSYSTEM", "1")
        env.set("GIT_TERMINAL_PROMPT", "0")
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

    func testAWindowKeepingItsInstanceSeesASwitchMadeElsewhereAfterForgetting() throws {
        let open = try sharedPool()
        XCTAssertTrue(open.place("wetterstation").isShared)
        // another terminal switches it back to private: the open window still has the setting it read once …
        try again(open).setBacklogSetting(.private, for: "wetterstation")
        XCTAssertTrue(open.place("wetterstation").isShared)
        // … until it reads anew (Cockpit at `r`): new items then land where the setting says
        open.forgetBacklogPlaces()
        XCTAssertFalse(open.place("wetterstation").isShared)
        let item = try open.createItem(project: "wetterstation", title: "Privat")
        XCTAssertEqual(itemFilesInPool(), ["projects/wetterstation/tasks/\(item.id).json"])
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
        raw["zukunft"] = "2026-12-16T10:00:00Z"
        try JSONSerialization.data(withJSONObject: raw).write(to: url)
        feature.title = "Messwerte 2"
        try pool.saveFeature(feature)
        raw = try json(url)
        XCTAssertEqual(raw["zukunft"] as? String, "2026-12-16T10:00:00Z")
        XCTAssertEqual(raw["title"] as? String, "Messwerte 2")
        XCTAssertNotNil(raw["updated"] as? String, "saving stamps the feature (RF-19)")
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
        let foreign = try XCTUnwrap(ForeignLock(lockPath))
        let start = Date()
        XCTAssertThrowsError(try SharedBacklog.withLock(project: "wetterstation", stateDir: state, timeout: 0.3) { XCTFail("ran") }) { error in
            guard case TaskPool.PoolError.sharedBacklogBusy("wetterstation") = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("gerade"), error.localizedDescription)
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.3)
        // another project isn't held
        XCTAssertEqual(try SharedBacklog.withLock(project: "andere", stateDir: state, timeout: 0.3) { 7 }, 7)
        foreign.release()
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
        let foreign = try XCTUnwrap(ForeignLock(lockPath))
        defer { foreign.release() }
        // the private project doesn't wait
        XCTAssertNoThrow(try pool.createItem(project: "privat", title: "y"))
        let start = Date()
        XCTAssertThrowsError(try pool.update(id: item.id, project: "wetterstation") { $0.title = "z" }) { error in
            guard case TaskPool.PoolError.sharedBacklogBusy = error else { return XCTFail("\(error)") }
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), SharedBacklog.lockTimeout - 0.5)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.title, "x")
    }

    func testTheWindowsLockAsksWithoutWaitingAndRetriesOnlyWhenAnotherHoldsIt() {
        XCTAssertEqual(SharedBacklog.windowsLockFlags, 3)  // LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY
        XCTAssertTrue(SharedBacklog.windowsLockBusy(33))  // ERROR_LOCK_VIOLATION
        XCTAssertTrue(SharedBacklog.windowsLockBusy(997))  // ERROR_IO_PENDING
        XCTAssertFalse(SharedBacklog.windowsLockBusy(5))  // ERROR_ACCESS_DENIED – an error, no waiting
        XCTAssertFalse(SharedBacklog.windowsLockBusy(6))
    }

    // MARK: every system (RF-43)

    func testAnItemWithUmlautsAndLineBreaksTravelsByteForByteDespiteAutocrlf() throws {
        // a machine (typically under Windows) that converts line ends everywhere
        try "[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n"
            .appending("[core]\n\tautocrlf = true\n")
            .write(to: tmp.appendingPathComponent("gitconfig"), atomically: true, encoding: .utf8)
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Grüße aus Zürich")
        _ = try anna.pool.update(id: x.id, project: "wetterstation") { $0.details = "Zeile eins\nZeile zwei – äöü ß\n" }
        XCTAssertTrue(sync(anna).ok)
        let path = "tasks/\(x.id).json"
        let annaBytes = try Data(contentsOf: anna.copy.appendingPathComponent(path))
        XCTAssertFalse(annaBytes.contains(13), "kein \\r in der Datei")
        XCTAssertEqual(Data(try SharedBacklog.git(["cat-file", "blob", "\(BacklogSetting.defaultBranch):\(path)"], in: server).stdout.utf8),
                       annaBytes, "auf dem Server byte-gleich")

        let ben = try person("ben-mac", server: server)
        XCTAssertEqual(try Data(contentsOf: ben.copy.appendingPathComponent(path)), annaBytes, "hin: byte-gleich")
        XCTAssertEqual(item(ben, x.id)?.details, "Zeile eins\nZeile zwei – äöü ß\n")
        _ = try ben.pool.update(id: x.id, project: "wetterstation") { $0.title = "Grüße zurück" }
        XCTAssertTrue(sync(ben).ok)
        XCTAssertTrue(sync(anna).ok)
        let benBytes = try Data(contentsOf: ben.copy.appendingPathComponent(path))
        XCTAssertFalse(benBytes.contains(13))
        XCTAssertEqual(try Data(contentsOf: anna.copy.appendingPathComponent(path)), benBytes, "zurück: byte-gleich")
        XCTAssertEqual(item(anna, x.id)?.title, "Grüße zurück")
        XCTAssertEqual(try git(["status", "--porcelain"], in: anna.copy), "", "nichts gilt als geändert")
    }

    func testANameThatDoesntWorkOnEverySystemNeverGoesOnTheBranch() throws {
        let server = try makeServer()
        let item = WorkItem(number: 1, project: "wetterstation", title: "Regenmesser")
        for bad in ["a:b.png", "NUL.png", "bild?.png", "skizze. "] {
            let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
            let r = SharedBacklog.create(remote: server.path, into: copy, items: [item], features: [],
                                         attachments: [BacklogAttachment(itemID: item.id, filename: bad, data: Data([1]))],
                                         project: "wetterstation")
            XCTAssertFalse(r.ok, bad)
            XCTAssertTrue(r.message.contains("kein gültiger Name"), r.message)
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "keine halbe Kopie: \(bad)")
            XCTAssertEqual(try git(["branch", "--list"], in: server), "", "nichts auf dem Server: \(bad)")
        }
        XCTAssertTrue(SharedBacklog.isBranchName("skizze.png"))
        XCTAssertTrue(SharedBacklog.isBranchName("Grüße 2.png"))
        XCTAssertFalse(SharedBacklog.isBranchName("con"))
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
    // MARK: - git helpers (RF-18, RF-19)

    @discardableResult
    private func git(_ args: [String], in dir: URL) throws -> String {
        let r = SharedBacklog.git(args, in: dir)
        guard r.ok else { throw NSError(domain: "git", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "git \(args): \(r.stderr)"]) }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An empty bare repository standing in for the project's server.
    private func makeServer(_ name: String = "server.git") throws -> URL {
        let dir = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git(["init", "--quiet", "--bare"], in: dir)
        return dir
    }

    /// A project folder (a git repository with `origin` = `remote`) of a person called `user`.
    private func makeProjectFolder(_ name: String, user: String, remote: String) throws -> URL {
        let dir = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git(["init", "--quiet"], in: dir)
        try git(["config", "user.name", user], in: dir)
        try git(["remote", "add", "origin", remote], in: dir)
        return dir
    }

    /// The files on `branch` of the bare repository, sorted.
    private func filesOnServer(_ server: URL, branch: String = BacklogSetting.defaultBranch) throws -> [String] {
        try git(["ls-tree", "-r", "--name-only", branch], in: server).split(separator: "\n").map(String.init).sorted()
    }

    // MARK: - connecting and creating (RF-18)

    func testCreateMakesTheBranchWithMarkerReadmeAndAttributesAndNothingElseOfTheCode() throws {
        let server = try makeServer()
        let item = WorkItem(number: 1, project: "wetterstation", title: "Regenmesser")
        let feature = Feature(number: 1, project: "wetterstation", title: "Messwerte")
        let picture = BacklogAttachment(itemID: item.id, filename: "skizze.png", data: Data([0, 1, 2, 255]))
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        let r = SharedBacklog.create(remote: server.path, into: copy, items: [item], features: [feature],
                                     attachments: [picture], project: "wetterstation")
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.issue, .none)
        XCTAssertEqual(r.sent, 2)
        XCTAssertEqual(try filesOnServer(server), [".gitattributes", "LIESMICH.md", SharedBacklog.markerFileName,
                                                   "attachments/\(item.id)/skizze.png", "features/\(feature.id).json",
                                                   "tasks/\(item.id).json"].sorted())
        XCTAssertEqual(try git(["rev-list", "--count", BacklogSetting.defaultBranch], in: server), "1", "one first commit, no history of the code")
        XCTAssertEqual(try git(["show", "\(BacklogSetting.defaultBranch):.gitattributes"], in: server), "* -text")
        XCTAssertTrue(try git(["show", "\(BacklogSetting.defaultBranch):LIESMICH.md"], in: server).contains("gemeinsame Backlog"))
        let marker = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try git(["show", "\(BacklogSetting.defaultBranch):\(SharedBacklog.markerFileName)"], in: server).utf8)) as? [String: Any])
        XCTAssertEqual(marker["format"] as? Int, 1)
        XCTAssertNotNil(marker["angelegt"] as? String)
        let message = try git(["log", "-1", "--format=%B", BacklogSetting.defaultBranch], in: server)
        XCTAssertTrue(message.contains("[skip ci]") && message.contains("***NO_CI***"), message)
        // the copy: the same files, its origin, synced just now, settings of its own
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("attachments/\(item.id)/skizze.png")), Data([0, 1, 2, 255]))
        XCTAssertEqual(try String(contentsOf: SharedBacklog.originFile(project: "wetterstation", stateDir: state), encoding: .utf8),
                       SharedBacklog.normalizedRemote(server.path) + "\n")
        XCTAssertNotNil(SharedBacklog.lastSync(in: copy))
        XCTAssertEqual(try git(["config", "--local", "core.autocrlf"], in: copy), "false")
        XCTAssertEqual(try git(["rev-parse", "--abbrev-ref", "HEAD"], in: copy), BacklogSetting.defaultBranch)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: copy), try git(["rev-parse", "origin/\(BacklogSetting.defaultBranch)"], in: copy))
        // read through the pool like every other caller
        let pool = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        try pool.saveProjects([ProjectEntry(name: "wetterstation", remote: server.path)])
        try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        let fresh = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        XCTAssertEqual(fresh.loadItems(project: "wetterstation").map(\.title), ["Regenmesser"])
        XCTAssertEqual(fresh.loadFeatures(project: "wetterstation").map(\.title), ["Messwerte"])
    }

    func testASecondPersonConnectsAndSeesTheSameItems() throws {
        let server = try makeServer()
        let anna = try makeProjectFolder("anna-wetter", user: "Anna", remote: server.path)
        let ben = try makeProjectFolder("ben-wetter", user: "Ben", remote: server.path)
        let item = WorkItem(number: 4, project: "wetterstation", title: "Windfahne")
        let annaCopy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        XCTAssertTrue(SharedBacklog.create(remote: server.path, into: annaCopy, items: [item], features: [], attachments: [],
                                           configFrom: anna).ok)
        XCTAssertEqual(try git(["config", "--local", "user.name"], in: annaCopy), "Anna")

        let benState = tmp.appendingPathComponent("state-ben")
        let benCopy = SharedBacklog.copyDir(project: "wetter", stateDir: benState)
        let r = SharedBacklog.connect(remote: server.path, into: benCopy, configFrom: ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.received, 1)
        XCTAssertEqual(r.message, "wetter: gemeinsames Backlog abgeglichen (1 geholt, 0 übertragen).")
        XCTAssertEqual(try git(["config", "--local", "user.name"], in: benCopy), "Ben")
        XCTAssertEqual(try git(["config", "--local", "user.email"], in: benCopy), "test@example.invalid", "global when the project has none")
        XCTAssertEqual(try git(["config", "--local", "commit.gpgsign"], in: benCopy), "false")
        XCTAssertEqual(try String(contentsOf: SharedBacklog.originFile(copy: benCopy), encoding: .utf8),
                       SharedBacklog.normalizedRemote(server.path) + "\n")
        // Ben names the project differently: the files don't care
        let benPool = TaskPool(poolPath: tmp.appendingPathComponent("pool-ben").path, machineName: "laptop", stateDir: benState)
        try FileManager.default.createDirectory(at: benPool.rootURL, withIntermediateDirectories: true)
        try benPool.saveProjects([ProjectEntry(name: "wetter", remote: server.path)])
        try benPool.setBacklogSetting(BacklogSetting(isShared: true), for: "wetter")
        let fresh = TaskPool(poolPath: benPool.rootURL.path, machineName: "laptop", stateDir: benState)
        XCTAssertEqual(fresh.loadItems(project: "wetter").map(\.tag), ["V-4"])
        // a copy is never made twice
        let again = SharedBacklog.connect(remote: server.path, into: benCopy, configFrom: ben)
        XCTAssertFalse(again.ok)
        XCTAssertTrue(again.message.contains("schon eine Backlog-Kopie"), again.message)
    }

    // Windows: die git-Attrappe ist ein sh-Skript vorn im PATH (":"-getrennt) – ausgenommen.
    #if !os(Windows)
    func testConnectTakesOverTheProjectFoldersOwnSettingsForTheCloneItself() throws {
        let server = try makeServer()
        let address = "https://tfs.example/sammlung/_git/wetter"
        XCTAssertTrue(SharedBacklog.create(remote: server.path, into: SharedBacklog.copyDir(project: "erst", stateDir: state),
                                           items: [], features: [], attachments: []).ok)
        let project = try makeProjectFolder("projekt", user: "Anna", remote: address)
        // only in the project folder's .git/config – without taking it over the clone would go to tfs.example
        try git(["config", "url.\(TestEnvironment.insteadOfAddress(server, slash: false)).insteadOf", address], in: project)
        try git(["config", "--add", "http.https://tfs.example/.extraHeader", "X-Eins: 1"], in: project)
        try git(["config", "--add", "http.https://tfs.example/.extraHeader", "X-Zwei: 2"], in: project)
        try git(["config", "http.emptyAuth", "true"], in: project)
        try git(["config", "user.signingkey", "ABC"], in: project)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: tmp.appendingPathComponent("state-zwei"))
        // every git started on the way notes its arguments: a value (it may carry a token) never stands on a command
        // line, where the process list shows it to every user of the machine
        let realGit = try XCTUnwrap(["/usr/bin/git", "/usr/local/bin/git", "/opt/homebrew/bin/git"]
            .first { FileManager.default.isExecutableFile(atPath: $0) })
        let bin = tmp.appendingPathComponent("bin")
        let calls = tmp.appendingPathComponent("git-aufrufe.txt")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try "#!/bin/sh\necho \"$*\" >> '\(calls.path)'\nexec '\(realGit)' \"$@\"\n"
            .write(to: bin.appendingPathComponent("git"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("git").path)
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        env.set("PATH", bin.path + ":" + path)
        let r = SharedBacklog.connect(remote: address, into: copy, configFrom: project)
        env.set("PATH", path)
        XCTAssertTrue(r.ok, r.message)
        let logged = try String(contentsOf: calls, encoding: .utf8)
        XCTAssertTrue(logged.contains("fetch"), logged)
        XCTAssertFalse(logged.contains("X-Eins") || logged.contains("X-Zwei") || logged.contains(" -c "), logged)
        XCTAssertEqual(try git(["config", "--local", "--get-all", "http.https://tfs.example/.extraheader"], in: copy), "X-Eins: 1\nX-Zwei: 2")
        XCTAssertEqual(try git(["config", "--local", "http.emptyauth"], in: copy), "true")
        XCTAssertEqual(try git(["config", "--local", "url.\(server.path).insteadof"], in: copy), address)
        XCTAssertFalse(GitSync.runGit(["config", "--local", "user.signingkey"], cwd: copy.path).ok, "not a setting for login or connection")
        XCTAssertFalse(r.message.contains("X-Eins"), "values of settings never stand in a message")
        XCTAssertEqual(try String(contentsOf: SharedBacklog.originFile(copy: copy), encoding: .utf8), "tfs.example/sammlung/_git/wetter\n")
    }
    #endif

    func testSettingsGoIntoTheCopysConfigFileAsGitReadsThem() throws {
        let settings: [(key: String, value: String)] = [
            ("http.https://tfs.example/.extraheader", "AUTHORIZATION: bearer \"x\\y\""),
            ("http.https://tfs.example/.extraheader", "X-Zwei: 2"),
            ("url./srv/git \"a\"/.insteadof", "https://tfs.example/"),
            ("core.autocrlf", "false"),
            ("user.name", "Anna\tBeispiel"),
            ("kaputt", "weg"),
        ]
        let copy = tmp.appendingPathComponent("kopie")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try git(["init", "--quiet"], in: copy)
        XCTAssertTrue(SharedBacklog.addLocalConfig(settings, in: copy))
        XCTAssertEqual(try git(["config", "--local", "--get-all", "http.https://tfs.example/.extraheader"], in: copy),
                       "AUTHORIZATION: bearer \"x\\y\"\nX-Zwei: 2")
        XCTAssertEqual(try git(["config", "--local", "url./srv/git \"a\"/.insteadof"], in: copy), "https://tfs.example/")
        XCTAssertEqual(try git(["config", "--local", "core.autocrlf"], in: copy), "false")
        XCTAssertEqual(try git(["config", "--local", "user.name"], in: copy), "Anna\tBeispiel")
        XCTAssertFalse(SharedBacklog.configFileText(settings).contains("kaputt"))
    }

    func testWhichGitSettingsACopyTakesOver() {
        let lines = [
            "http.emptyauth true",
            "http.https://tfs.example/.extraheader AUTHORIZATION: bearer eins",
            "http.https://tfs.example/.extraheader AUTHORIZATION: bearer zwei",
            "http.sslVerify false",
            "credential.helper store",
            "core.askPass /usr/local/bin/frag",
            "core.sshcommand ssh -i ~/.ssh/firma",
            "url./srv/git/.insteadof https://tfs.example/",
            "http.version\nHTTP/1.1",
            "http.schannelcheckrevoke",
            "user.signingkey ABC",
            "remote.origin.url https://tfs.example/x",
            "branch.main.merge refs/heads/main",
            "core.autocrlf true",
            "core.bare false",
            "httpx.foo bar",
            "",
        ]
        let taken = SharedBacklog.configKeysToCopy(lines)
        XCTAssertEqual(taken.map(\.key), ["http.emptyauth", "http.https://tfs.example/.extraheader",
                                          "http.https://tfs.example/.extraheader", "http.sslVerify", "credential.helper",
                                          "core.askPass", "core.sshcommand", "url./srv/git/.insteadof", "http.version",
                                          "http.schannelcheckrevoke"])
        XCTAssertEqual(taken.map(\.value), ["true", "AUTHORIZATION: bearer eins", "AUTHORIZATION: bearer zwei", "false", "store",
                                            "/usr/local/bin/frag", "ssh -i ~/.ssh/firma", "https://tfs.example/", "HTTP/1.1", "true"])
    }

    #if !os(Windows)
    func testTheFolderOfACopyIsOnlyForItsOwner() throws {
        let server = try makeServer()
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        XCTAssertTrue(SharedBacklog.create(remote: server.path, into: copy, items: [], features: [], attachments: []).ok)
        let rights = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: SharedBacklog.backlogsDir(stateDir: state).path)[.posixPermissions] as? Int)
        XCTAssertEqual(rights & 0o777, 0o700)
    }
    #endif

    func testALoginProblemNamesLsRemoteAndNotTheProjectFolder() {
        let stderr = "fatal: could not read Username for 'https://tfs.example': terminal prompts disabled"
        XCTAssertEqual(SharedBacklog.networkIssue(GitSync.ShellResult(exitCode: 128, stdout: "", stderr: stderr)), .needsLogin)
        let r = SharedBacklog.result(.needsLogin, project: "wetterstation", remote: "https://anna:token123@tfs.example/s/_git/wetter")
        XCTAssertEqual(r.message, "wetterstation: Anmeldung beim Git-Server nötig – das gemeinsame Backlog wurde nicht abgeglichen.")
        XCTAssertEqual(r.techHint, "Einmal im Terminal `git ls-remote -- https://tfs.example/s/_git/wetter` ausführen und anmelden; "
                       + "git merkt sich die Anmeldung danach.")
        XCTAssertFalse(r.techHint?.contains("Projektordner") ?? true)
        XCTAssertFalse(r.techHint?.contains("token123") ?? true)
        XCTAssertEqual(r.appMessage, "Die Anmeldung am Git-Server fehlt auf diesem Mac.")
        XCTAssertEqual(r.appHint, SharedBacklog.loginAppHint)
        XCTAssertFalse(r.appMessage.contains("git") || (r.appHint ?? "").contains("git "))
        XCTAssertEqual(SharedBacklog.displayRemote("git@github.com:anna/wetter.git"), "git@github.com:anna/wetter.git")
    }

    func testTheSentencesOfTheTable() {
        func r(_ issue: BacklogIssue, pending: Int = 0, received: Int = 0, sent: Int = 0) -> BacklogSyncResult {
            SharedBacklog.result(issue, project: "wetterstation", reason: "TF402455: Pushes to this branch are not permitted",
                                 address: "github.com/ben/wetterstation", received: received, sent: sent, pending: pending)
        }
        XCTAssertEqual(r(.none, received: 3, sent: 1).message, "wetterstation: gemeinsames Backlog abgeglichen (3 geholt, 1 übertragen).")
        XCTAssertEqual(r(.none, received: 3, sent: 1).appMessage, "Backlog abgeglichen: 3 geholt, 1 übertragen.")
        XCTAssertEqual(r(.none, received: 3, sent: 1).shortMessage, "Backlog abgeglichen (3 geholt, 1 übertragen)")
        XCTAssertTrue(r(.none).ok)
        XCTAssertEqual(r(.offline, pending: 2).message, "wetterstation: Der Git-Server ist nicht erreichbar (VPN an?). 2 Änderungen "
                       + "am gemeinsamen Backlog sind hier gespeichert und werden beim nächsten „Stand holen“ übertragen.")
        XCTAssertEqual(r(.offline, pending: 2).appMessage, "Server nicht erreichbar (VPN an?) – 2 Änderungen warten.")
        XCTAssertEqual(r(.offline, pending: 2).shortMessage, "Server nicht erreichbar (VPN an?) – 2 warten")
        XCTAssertEqual(r(.offline, pending: 1).appMessage, "Server nicht erreichbar (VPN an?) – 1 Änderung wartet.")
        XCTAssertEqual(r(.timedOut, pending: 2).message, "wetterstation: Der Git-Server hat 20 Sekunden lang nicht geantwortet – 2 Änderungen warten.")
        XCTAssertEqual(r(.timedOut, pending: 2).appMessage, "Server antwortet nicht – 2 warten.")
        XCTAssertEqual(r(.rejected).message, "wetterstation: Der Server nimmt Änderungen am Zweig „relaybox/backlog“ nicht an "
                       + "(TF402455: Pushes to this branch are not permitted). Bitte die Verwaltung des Repos fragen: Für diesen "
                       + "Zweig muss direktes Hochladen erlaubt sein. Deine Änderungen bleiben hier gespeichert.")
        XCTAssertFalse(r(.rejected).appMessage.contains("TF402455"), "the reason only behind „Details“")
        XCTAssertEqual(r(.rejected).shortMessage, "Server nimmt das Backlog nicht an – Näheres: rb sync wetterstation")
        XCTAssertTrue(r(.branchGone).message.hasSuffix("wiederherstellen: rb projekt backlog wetterstation gemeinsam --wiederherstellen"))
        XCTAssertEqual(r(.newerFormat).appMessage, r(.newerFormat).message)
        XCTAssertEqual(r(.notConnected).shortMessage, "Backlog noch nicht geholt – [s] Stand holen")
        XCTAssertTrue(r(.notConnected).appMessage.contains("auf diesem Mac"))
        XCTAssertTrue(r(.foreignCopy).message.contains("(github.com/ben/wetterstation)"))
        XCTAssertEqual(r(.settingUnreadable).appMessage, "Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß "
                       + "nicht, wo das Backlog liegt, und hat nichts geändert.")
        XCTAssertEqual(r(.busy).shortMessage, "Backlog wird gerade abgeglichen – gleich nochmal")
        for issue in [BacklogIssue.offline, .timedOut, .needsLogin, .rejected, .branchGone, .newerFormat, .notConnected,
                      .foreignCopy, .settingUnreadable, .busy] {
            XCTAssertFalse(r(issue).ok)
            XCTAssertFalse(r(issue).appMessage.contains("rb "), "the app's sentence has no commands: \(issue)")
        }
    }

    func testTheCockpitLineSaysTheShortFormsAndKeepsTheNumberOfWaitingChanges() {
        func r(_ issue: BacklogIssue, _ project: String = "wetterstation", pending: Int = 0, received: Int = 0,
               sent: Int = 0) -> BacklogSyncResult {
            SharedBacklog.result(issue, project: project, received: received, sent: sent, pending: pending)
        }
        let offline = r(.offline, pending: 1)
        // one project: its short form, no name in front
        XCTAssertEqual(BacklogCockpitLine.text([("wetterstation", offline)], width: 80),
                       "Server nicht erreichbar (VPN an?) – 1 wartet")
        // too narrow: cut at the back with „…“, the number stays at the end
        let narrow = BacklogCockpitLine.text([("wetterstation", offline)], width: 30)
        XCTAssertEqual(narrow, "Server nicht errei… – 1 wartet")
        XCTAssertEqual(TerminalText.width(narrow), 30)
        // several projects: names in front; cut, the waiting ones of all of them stand at the end
        let two = [("wetterstation", r(.offline, pending: 2)), ("bauserver", r(.timedOut, "bauserver", pending: 1))]
        XCTAssertEqual(BacklogCockpitLine.text(two, width: 200),
                       "wetterstation: Server nicht erreichbar (VPN an?) – 2 warten · bauserver: Server antwortet nicht – 1 wartet")
        let cut = BacklogCockpitLine.text(two, width: 50)
        XCTAssertTrue(cut.hasPrefix("wetterstation: Server"), cut)
        XCTAssertTrue(cut.hasSuffix("… – 3 warten"), cut)
        XCTAssertLessThanOrEqual(TerminalText.width(cut), 50)
        // a short form without its own number still gets it when cut
        let rejected = BacklogCockpitLine.text([("wetterstation", r(.rejected, pending: 2))], width: 40)
        XCTAssertTrue(rejected.hasSuffix("… – 2 warten"), rejected)
        // nothing waiting: just cut
        XCTAssertEqual(BacklogCockpitLine.text([("wetterstation", r(.none, received: 3, sent: 1))], width: 20),
                       "Backlog abgeglichen…")
        // far too narrow: at least the number
        XCTAssertEqual(BacklogCockpitLine.text([("wetterstation", offline)], width: 9), "1 wartet")
        // what is worth a line: problems, and successes that brought or sent something
        XCTAssertTrue(BacklogCockpitLine.worthSaying(offline))
        XCTAssertTrue(BacklogCockpitLine.worthSaying(r(.none, received: 1)))
        XCTAssertTrue(BacklogCockpitLine.worthSaying(r(.none, sent: 1)))
        XCTAssertFalse(BacklogCockpitLine.worthSaying(r(.none)))
    }

    func testTheResultForAStatusWithAnIssue() {
        XCTAssertNil(SharedBacklog.issueResult(BacklogStatus(isShared: true), project: "wetterstation"))
        let missing = SharedBacklog.issueResult(BacklogStatus(isShared: true, issue: .notConnected), project: "wetterstation")
        XCTAssertEqual(missing?.shortMessage, "Backlog noch nicht geholt – [s] Stand holen")
        XCTAssertEqual(missing?.message, SharedBacklog.issueMessage(BacklogStatus(isShared: true, issue: .notConnected),
                                                                   project: "wetterstation"))
        let foreign = SharedBacklog.issueResult(BacklogStatus(isShared: true, issue: .foreignCopy,
                                                              foreignAddress: "github.com/ben/wetterstation"),
                                                project: "wetterstation")
        XCTAssertTrue(foreign?.message.contains("(github.com/ben/wetterstation)") == true)
        XCTAssertFalse(foreign?.ok ?? true)
    }

    func testABranchInTheWayOnTheServerAsksForAnotherName() throws {
        let server = try makeServer()
        let other = try makeProjectFolder("anderes", user: "Anna", remote: server.path)
        try "x".write(to: other.appendingPathComponent("x"), atomically: true, encoding: .utf8)
        try git(["add", "x"], in: other)
        try git(["commit", "--quiet", "-m", "x"], in: other)
        try git(["push", "--quiet", "origin", "HEAD:refs/heads/relaybox"], in: other)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        let r = SharedBacklog.create(remote: server.path, into: copy, items: [], features: [], attachments: [],
                                     project: "wetterstation")
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.message, "Auf dem Server gibt es schon einen Zweig „relaybox“ – bitte einen anderen Namen wählen: "
                       + "rb projekt backlog wetterstation gemeinsam --zweig <Name>")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "no half copy stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(copy: copy).path))
        // with another name it works
        XCTAssertTrue(SharedBacklog.create(remote: server.path, branch: "team/backlog", into: copy, items: [], features: [],
                                           attachments: []).ok)
        XCTAssertEqual(try git(["rev-parse", "--abbrev-ref", "HEAD"], in: copy), "team/backlog")
    }

    func testAnAddressWithoutARepositoryIsOfflineAndLeavesNoCopy() throws {
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        let missing = tmp.appendingPathComponent("gibt-es-nicht.git").path
        let r = SharedBacklog.connect(remote: missing, into: copy, project: "wetterstation")
        XCTAssertEqual(r.issue, .offline, r.message)
        XCTAssertEqual(r.message, "wetterstation: Der Git-Server ist nicht erreichbar (VPN an?).")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(copy: copy).path))
        guard case .unknown(let asked) = SharedBacklog.exists(remote: missing, project: "wetterstation") else {
            return XCTFail("a missing address can't answer")
        }
        XCTAssertEqual(asked.issue, .offline)
        let created = SharedBacklog.create(remote: missing, into: copy, items: [], features: [], attachments: [])
        XCTAssertEqual(created.issue, .offline, created.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testExistsAsksTheServerAndConnectSaysWhenThereIsNoBacklog() throws {
        let server = try makeServer()
        guard case .absent = SharedBacklog.exists(remote: server.path) else { return XCTFail("no branch yet") }
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        let none = SharedBacklog.connect(remote: server.path, into: copy, project: "wetterstation")
        XCTAssertEqual(none.issue, .other)
        XCTAssertEqual(none.message, "wetterstation: Auf dem Server gibt es kein gemeinsames Backlog (Zweig „relaybox/backlog“) – es wurde nichts geholt.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(SharedBacklog.create(remote: server.path, into: copy, items: [], features: [], attachments: []).ok)
        guard case .present = SharedBacklog.exists(remote: server.path) else { return XCTFail("the branch is there now") }
        guard case .absent = SharedBacklog.exists(remote: server.path, branch: "anderer/zweig") else { return XCTFail("only that branch") }
        XCTAssertFalse(SharedBacklog.create(remote: server.path, branch: "-x", into: tmp.appendingPathComponent("b/c"),
                                            items: [], features: [], attachments: []).ok, "never a branch that can't be one")
    }
    // MARK: - carrying (RF-19)

    /// One person working on the shared backlog of `wetterstation`: an own pool, state folder and copy.
    private struct Person {
        let name: String
        let pool: TaskPool
        let copy: URL
    }

    /// A person with `wetterstation` set to shared; `creates` makes the branch on `server`, else connects to it.
    private func person(_ name: String, server: URL, creates: Bool = false) throws -> Person {
        let poolURL = tmp.appendingPathComponent("pool-\(name)")
        let stateURL = tmp.appendingPathComponent("state-\(name)")
        try FileManager.default.createDirectory(at: poolURL, withIntermediateDirectories: true)
        let setup = TaskPool(poolPath: poolURL.path, machineName: name, stateDir: stateURL)
        try setup.saveProjects([ProjectEntry(name: "wetterstation", remote: server.path)])
        try setup.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: stateURL)
        let made = creates
            ? SharedBacklog.create(remote: server.path, into: copy, items: [], features: [], attachments: [], project: "wetterstation")
            : SharedBacklog.connect(remote: server.path, into: copy, project: "wetterstation")
        XCTAssertTrue(made.ok, made.message)
        return Person(name: name, pool: TaskPool(poolPath: poolURL.path, machineName: name, stateDir: stateURL), copy: copy)
    }

    @discardableResult
    private func sync(_ p: Person, file: StaticString = #filePath, line: UInt = #line) -> BacklogSyncResult {
        SharedBacklog.sync(project: "wetterstation", in: p.copy, pool: p.pool)
    }

    private func item(_ p: Person, _ id: String) -> WorkItem? {
        p.pool.loadItem(id: id, project: "wetterstation")
    }

    /// Every commit on the server's backlog branch has at most one parent.
    private func assertNoMergeCommits(_ server: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let parents = try git(["log", "--format=%P", BacklogSetting.defaultBranch], in: server).split(separator: "\n")
        for p in parents { XCTAssertLessThanOrEqual(p.split(separator: " ").count, 1, "\(p)", file: file, line: line) }
    }

    private func serverHead(_ server: URL) throws -> String {
        try git(["rev-parse", BacklogSetting.defaultBranch], in: server)
    }

    func testTwoPeopleChangingDifferentItemsBothArrive() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let y = try anna.pool.createItem(project: "wetterstation", title: "Windfahne")
        let first = sync(anna)
        XCTAssertTrue(first.ok, first.message)
        XCTAssertEqual(first.sent, 2)
        XCTAssertEqual(try git(["log", "-1", "--format=%s", BacklogSetting.defaultBranch], in: server),
                       "Backlog: V-1 angelegt, V-2 angelegt [skip ci]")
        let ben = try person("ben-mac", server: server)
        XCTAssertEqual(ben.pool.loadItems(project: "wetterstation").count, 2)

        _ = try anna.pool.update(id: x.id, project: "wetterstation") { $0.title = "Regenmesser (beheizt)" }
        XCTAssertTrue(sync(anna).ok)
        _ = try ben.pool.update(id: y.id, project: "wetterstation") { $0.stage = .build }
        let merged = sync(ben)
        XCTAssertTrue(merged.ok, merged.message)
        XCTAssertEqual(merged.received, 1)
        XCTAssertEqual(merged.sent, 1)
        XCTAssertEqual(merged.message, "wetterstation: gemeinsames Backlog abgeglichen (1 geholt, 1 übertragen).")
        let back = sync(anna)
        XCTAssertTrue(back.ok, back.message)
        XCTAssertEqual(back.received, 1)
        for p in [anna, ben] {
            XCTAssertEqual(item(p, x.id)?.title, "Regenmesser (beheizt)", p.name)
            XCTAssertEqual(item(p, y.id)?.stage, .build, p.name)
            XCTAssertEqual(SharedBacklog.pendingCount(in: p.copy), 0, p.name)
        }
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: anna.copy), try serverHead(server))
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: ben.copy), try serverHead(server))
        XCTAssertTrue(sync(anna).message.hasSuffix("(nichts Neues)."))
        XCTAssertNotNil(SharedBacklog.lastSync(in: anna.copy))
        try assertNoMergeCommits(server)
    }

    func testTheSameItemChangedByBothKeepsNotesCriteriaAndTheOtherTitle() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        _ = try anna.pool.update(id: x.id, project: "wetterstation") {
            $0.title = "Regenmesser Anna"
            $0.notes.append(ItemNote(machine: "anna-mac", text: "Notiz von Anna"))
            $0.criteria.append(Criterion(text: "misst Regen"))
        }
        XCTAssertTrue(sync(anna).ok)
        // Ben's change is the newer one (a minute later – the files keep whole seconds)
        var bens = try XCTUnwrap(item(ben, x.id))
        bens.title = "Regenmesser Ben"
        bens.notes.append(ItemNote(machine: "ben-mac", text: "Notiz von Ben"))
        bens.criteria.append(Criterion(text: "meldet Frost"))
        bens.updated = Date().addingTimeInterval(60)
        try ben.pool.saveItem(bens, keepUpdated: true)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertTrue(sync(anna).ok)
        for p in [anna, ben] {
            let merged = try XCTUnwrap(item(p, x.id))
            XCTAssertEqual(merged.title, "Regenmesser Ben", "the newer version wins the title")
            XCTAssertEqual(merged.number, 1)
            XCTAssertTrue(merged.notes.contains { $0.text == "Notiz von Anna" }, p.name)
            XCTAssertTrue(merged.notes.contains { $0.text == "Notiz von Ben" }, p.name)
            XCTAssertTrue(merged.notes.contains { $0.text.contains("Titel: „Regenmesser Anna“") }, "the other title as a note")
            XCTAssertEqual(Set(merged.criteria.map(\.text)), ["misst Regen", "meldet Frost"])
        }
        try assertNoMergeCommits(server)
    }

    func testRemovedAgainstChangedKeepsTheChangedItem() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let y = try anna.pool.createItem(project: "wetterstation", title: "Windfahne")
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        // Anna removes x and changes y; Ben changes x and removes y
        try FileManager.default.removeItem(at: anna.copy.appendingPathComponent("tasks/\(x.id).json"))
        _ = try anna.pool.update(id: y.id, project: "wetterstation") { $0.title = "Windfahne neu" }
        XCTAssertTrue(sync(anna).ok)
        XCTAssertEqual(try git(["log", "-1", "--format=%s", BacklogSetting.defaultBranch], in: server),
                       "Backlog: V-1 entfernt, V-2 geändert [skip ci]")
        _ = try ben.pool.update(id: x.id, project: "wetterstation") { $0.title = "Regenmesser neu" }
        try FileManager.default.removeItem(at: ben.copy.appendingPathComponent("tasks/\(y.id).json"))
        XCTAssertTrue(sync(ben).ok)
        XCTAssertTrue(sync(anna).ok)
        for p in [anna, ben] {
            XCTAssertEqual(item(p, x.id)?.title, "Regenmesser neu", p.name)
            XCTAssertEqual(item(p, y.id)?.title, "Windfahne neu", p.name)
        }
    }

    /// A path as a hook script (`sh` – under Windows the one of Git for Windows) wants it: under Windows with `/` and
    /// without the `/` Foundation may put in front of the drive (`C:/Users/…`).
    private func shPath(_ url: URL) -> String {
        #if os(Windows)
        return PathRules.windowsNativePath(url.path).replacingOccurrences(of: "\\", with: "/")
        #else
        return url.path
        #endif
    }

    /// Makes a hook runnable: the executable bit under macOS/Linux; Git for Windows runs a hook by its `#!` line.
    private func makeExecutable(_ hook: URL) throws {
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        #endif
    }

    /// A `pre-receive` hook on the server that slips in a commit of someone else before the upload lands – the first
    /// time only, or every time.
    private func raceHook(on server: URL, everyTime: Bool) throws {
        let flag = shPath(tmp.appendingPathComponent("race-done"))
        let script = """
        #!/bin/sh
        \(everyTime ? "" : "[ -e '\(flag)' ] && exit 0\ntouch '\(flag)'")
        unset GIT_QUARANTINE_PATH GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
        ref=refs/heads/\(BacklogSetting.defaultBranch)
        cur=$(git rev-parse "$ref") || exit 0
        tree=$(git rev-parse "$cur^{tree}")
        new=$(echo "jemand anderes" | GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@example.invalid GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@example.invalid git commit-tree "$tree" -p "$cur")
        git update-ref "$ref" "$new" "$cur"
        exit 0
        """
        let hook = server.appendingPathComponent("hooks/pre-receive")
        try script.write(to: hook, atomically: true, encoding: .utf8)
        try makeExecutable(hook)
    }

    func testSomeoneFasterMeansAnotherRoundAndAfterThreeRoundsLater() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        try raceHook(on: server, everyTime: false)
        let r = sync(anna)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertTrue(try filesOnServer(server).contains("tasks/\(x.id).json"))
        XCTAssertEqual(try git(["log", "-1", "--format=%P", BacklogSetting.defaultBranch], in: server).split(separator: " ").count, 1)
        XCTAssertEqual(try git(["log", "--format=%an", BacklogSetting.defaultBranch], in: server).split(separator: "\n").filter { $0 == "x" }.count,
                       1, "the commit slipped in stays")
        try assertNoMergeCommits(server)

        try raceHook(on: server, everyTime: true)
        _ = try anna.pool.update(id: x.id, project: "wetterstation") { $0.title = "zu schnell" }
        let tooFast = sync(anna)
        XCTAssertEqual(tooFast.issue, .other)
        XCTAssertEqual(tooFast.pending, 1)
        XCTAssertEqual(tooFast.message, "wetterstation: Das gemeinsame Backlog ändert sich gerade zu schnell – 1 Änderung wartet, später nochmal.")
        XCTAssertEqual(item(anna, x.id)?.title, "zu schnell", "nothing lost")
    }

    func testAServerRuleThatRefusesTheBranchIsRejectedWithItsReason() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        _ = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let hook = server.appendingPathComponent("hooks/update")
        try "#!/bin/sh\necho 'TF402455: Pushes to this branch are not permitted; you must use a pull request to update this branch.' >&2\nexit 1\n"
            .write(to: hook, atomically: true, encoding: .utf8)
        try makeExecutable(hook)
        let r = sync(anna)
        XCTAssertEqual(r.issue, .rejected, r.message)
        XCTAssertEqual(r.reason, "TF402455: Pushes to this branch are not permitted; you must use a pull request to update this branch.")
        XCTAssertTrue(r.message.contains("(TF402455: Pushes to this branch are not permitted;"), r.message)
        XCTAssertEqual(r.pending, 1)
    }

    func testWithoutTheServerEverythingWaitsAndIsCarriedLater() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let y = try anna.pool.createItem(project: "wetterstation", title: "Windfahne")
        try git(["remote", "set-url", "origin", tmp.appendingPathComponent("weg.git").path], in: anna.copy)
        let before = files(below: anna.copy).filter { !$0.hasPrefix(".git/") }
        let r = sync(anna)
        XCTAssertEqual(r.issue, .offline, r.message)
        XCTAssertEqual(r.pending, 2)
        XCTAssertEqual(r.message, "wetterstation: Der Git-Server ist nicht erreichbar (VPN an?). 2 Änderungen am gemeinsamen "
                       + "Backlog sind hier gespeichert und werden beim nächsten „Stand holen“ übertragen.")
        XCTAssertEqual(files(below: anna.copy).filter { !$0.hasPrefix(".git/") }, before, "the files stay as they are")
        XCTAssertEqual(SharedBacklog.pendingCount(in: anna.copy), 2)
        XCTAssertEqual(SharedBacklog.pendingItemIDs(in: anna.copy), [x.id, y.id].sorted())
        XCTAssertEqual(try git(["rev-list", "--count", BacklogSetting.defaultBranch], in: server), "1", "nothing reached the server")
        // reachable again: everything goes
        try git(["remote", "set-url", "origin", server.path], in: anna.copy)
        let later = sync(anna)
        XCTAssertTrue(later.ok, later.message)
        XCTAssertEqual(later.sent, 2)
        XCTAssertTrue(try filesOnServer(server).contains("tasks/\(y.id).json"))
        XCTAssertEqual(SharedBacklog.pendingCount(in: anna.copy), 0)
    }

    func testReadingTakesNoIndexLockAndALeftOverOneDoesNotBlockCarrying() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        _ = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let lock = anna.copy.appendingPathComponent(".git/index.lock")
        // a reader would refresh the index (and take its lock) after a file changed: not with `GIT_OPTIONAL_LOCKS=0`
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)],
                                              ofItemAtPath: anna.copy.appendingPathComponent(SharedBacklog.markerFileName).path)
        try Data().write(to: lock)
        XCTAssertEqual(SharedBacklog.pendingCount(in: anna.copy), 1, "reading works while another git holds the index")
        try FileManager.default.removeItem(at: lock)
        _ = SharedBacklog.pendingCount(in: anna.copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lock.path))

        // a fresh lock (a git at work) stays; one left over by a stopped git goes before carrying
        try Data().write(to: lock)
        SharedBacklog.removeStaleIndexLock(in: anna.copy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: lock.path)
        let r = sync(anna)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.sent, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lock.path))
    }

    func testAServerThatDoesNotAnswerNeverKeepsWritesWaitingForTheLock() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        _ = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        // a server that takes three seconds and then doesn't answer (no network: git starts this instead of ssh)
        try git(["remote", "set-url", "origin", "ssh://bauserver.example.invalid/wetterstation.git"], in: anna.copy)
        try git(["config", "core.sshCommand",
                 "sleep 3; echo 'ssh: connect to host bauserver.example.invalid port 22: Operation timed out' >&2; false"],
                in: anna.copy)
        let box = ResultBox()
        let started = Date()
        let pool = anna.pool, copy = anna.copy
        let carrying = Thread { box.value = SharedBacklog.sync(project: "wetterstation", in: copy, pool: pool) }
        carrying.start()
        Thread.sleep(forTimeInterval: 0.5)
        // meanwhile the person goes on writing: the lock is free, nobody waits for the server
        let lockStart = Date()
        let written = try anna.pool.createItem(project: "wetterstation", title: "Windfahne")
        XCTAssertLessThan(Date().timeIntervalSince(lockStart), 1.5, "the write didn't wait for the fetch")
        while box.value == nil, Date().timeIntervalSince(started) < 30 { Thread.sleep(forTimeInterval: 0.05) }
        let r = try XCTUnwrap(box.value)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 2.5, "the fetch did take its time")
        XCTAssertEqual(r.issue, .offline, r.message)
        XCTAssertEqual(r.pending, 2, "both items wait")
        XCTAssertTrue(SharedBacklog.pendingItemIDs(in: anna.copy).contains(written.id))
        // reachable again: everything goes, also what wasn't committed yet
        try git(["remote", "set-url", "origin", server.path], in: anna.copy)
        let later = sync(anna)
        XCTAssertTrue(later.ok, later.message)
        XCTAssertEqual(later.sent, 2)
        XCTAssertEqual(SharedBacklog.pendingCount(in: anna.copy), 0)
    }

    func testOnlyOwnCommitsAreUploaded() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        XCTAssertTrue(sync(anna).ok)
        _ = try anna.pool.update(id: x.id, project: "wetterstation") { $0.title = "zweiter Commit" }
        // committed here already (an earlier run that couldn't upload), the server unchanged
        XCTAssertNil(SharedBacklog.commitLocalChanges(in: anna.copy))
        let local = try git(["rev-parse", "HEAD"], in: anna.copy)
        XCTAssertNotEqual(local, try serverHead(server))
        XCTAssertEqual(SharedBacklog.pendingItemIDs(in: anna.copy), [x.id], "a commit the server lacks waits")
        let r = sync(anna)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.sent, 1)
        XCTAssertEqual(try serverHead(server), local, "exactly the own commit, nothing merged")
    }

    func testABranchGoneFromTheServerIsSaidAndTheCopyStays() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        XCTAssertTrue(sync(anna).ok)
        try git(["update-ref", "-d", "refs/heads/\(BacklogSetting.defaultBranch)"], in: server)
        let r = sync(anna)
        XCTAssertEqual(r.issue, .branchGone, r.message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: anna.copy.appendingPathComponent("tasks/\(x.id).json").path))
        XCTAssertTrue(GitSync.runGit(["rev-parse", "--verify", "refs/heads/\(BacklogSetting.defaultBranch)"], cwd: server.path).exitCode != 0,
                      "nothing made anew")
    }

    func testABacklogOfANewerFormatChangesNothing() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let ben = try person("ben-mac", server: server)
        // Anna's newer Relaybox moved the branch to format 2
        try #"{"angelegt": "2026-12-16T10:00:00Z", "format": 2}"#.write(to: anna.copy.appendingPathComponent(SharedBacklog.markerFileName),
                                                                       atomically: true, encoding: .utf8)
        try git(["commit", "--quiet", "-am", "Format 2"], in: anna.copy)
        try git(["push", "--quiet", "origin", "HEAD:refs/heads/\(BacklogSetting.defaultBranch)"], in: anna.copy)
        let y = try ben.pool.createItem(project: "wetterstation", title: "Windfahne")
        let headBefore = try git(["rev-parse", "HEAD"], in: ben.copy)
        let r = sync(ben)
        XCTAssertEqual(r.issue, .newerFormat, r.message)
        XCTAssertEqual(r.message, "Das gemeinsame Backlog von „wetterstation“ wurde mit einer neueren Relaybox angelegt – "
                       + "bitte Relaybox aktualisieren. Es wurde nichts geändert.")
        XCTAssertFalse(try filesOnServer(server).contains("tasks/\(y.id).json"))
        XCTAssertNotEqual(try git(["rev-parse", "HEAD^{tree}"], in: ben.copy), try git(["rev-parse", "\(headBefore)^{tree}"], in: ben.copy),
                          "Ben's change is kept as a commit of his copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ben.copy.appendingPathComponent("tasks/\(y.id).json").path))
        XCTAssertEqual(SharedBacklog.pendingItemIDs(in: ben.copy), [y.id])
    }

    func testTheCommitMessage() {
        let two = SharedBacklog.commitMessage([("V-12", .created), ("B-3", .changed)])
        XCTAssertEqual(two, "Backlog: V-12 angelegt, B-3 geändert [skip ci]\n\n***NO_CI***")
        let seven = SharedBacklog.commitMessage((1...7).map { ("V-\($0)", BacklogChange.removed) })
        XCTAssertEqual(seven.split(separator: "\n").first, "Backlog: V-1 entfernt, V-2 entfernt, V-3 entfernt, V-4 entfernt, V-5 entfernt und 2 weitere [skip ci]")
        XCTAssertTrue(seven.hasSuffix("***NO_CI***"))
        XCTAssertEqual(SharedBacklog.commitMessage([]), "Backlog: abgeglichen [skip ci]\n\n***NO_CI***")
        XCTAssertTrue(SharedBacklog.tagOrder("V-2") < SharedBacklog.tagOrder("V-10"))
    }

    /// Anna and Ben change different items, so Ben's next carrying has to merge.
    private func twoPeopleApart(_ server: URL) throws -> (anna: Person, ben: Person, x: WorkItem, y: WorkItem) {
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let y = try anna.pool.createItem(project: "wetterstation", title: "Windfahne")
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        _ = try anna.pool.update(id: x.id, project: "wetterstation") { $0.title = "Anna war da" }
        XCTAssertTrue(sync(anna).ok)
        _ = try ben.pool.update(id: y.id, project: "wetterstation") { $0.title = "Ben war da" }
        return (anna, ben, x, y)
    }

    func testACrashBetweenTheMergedCommitAndMovingTheBranchLosesNothing() throws {
        let server = try makeServer()
        let (_, ben, x, y) = try twoPeopleApart(server)
        defer { SharedBacklog.afterMergeCommitHook = nil }
        SharedBacklog.afterMergeCommitHook = { throw NSError(domain: "absturz", code: 1) }
        let crashed = sync(ben)
        XCTAssertFalse(crashed.ok)
        SharedBacklog.afterMergeCommitHook = nil
        let note = try String(contentsOf: SharedBacklog.mergeNoteFile(in: ben.copy), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: ben.copy), String(note[0]), "the branch still stands on Ben's own commit")
        XCTAssertEqual(item(ben, y.id)?.title, "Ben war da")
        XCTAssertEqual(try git(["status", "--porcelain"], in: ben.copy), "", "no file missing or changed")
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.mergeNoteFile(in: ben.copy).path))
        XCTAssertEqual(item(ben, x.id)?.title, "Anna war da")
        XCTAssertEqual(item(ben, y.id)?.title, "Ben war da")
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: ben.copy), try serverHead(server), "everything carried")
        try assertNoMergeCommits(server)
    }

    func testACrashWhileMovingTheBranchIsRepairedByTheNextRun() throws {
        // the branch already moved, the files only half
        let server = try makeServer()
        let (_, ben, x, y) = try twoPeopleApart(server)
        defer { SharedBacklog.afterMergeCommitHook = nil }
        SharedBacklog.afterMergeCommitHook = { throw NSError(domain: "absturz", code: 1) }
        XCTAssertFalse(sync(ben).ok)
        SharedBacklog.afterMergeCommitHook = nil
        let note = try String(contentsOf: SharedBacklog.mergeNoteFile(in: ben.copy), encoding: .utf8).split(separator: "\n").map(String.init)
        try git(["update-ref", "refs/heads/\(BacklogSetting.defaultBranch)", note[1]], in: ben.copy)
        // Anna's change to x was never written into Ben's files: git sees it as a change back
        XCTAssertFalse(try git(["status", "--porcelain"], in: ben.copy).isEmpty)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(item(ben, x.id)?.title, "Anna war da", "the half move is finished, not taken for Ben's change")
        XCTAssertEqual(item(ben, y.id)?.title, "Ben war da")
        let onServer = try XCTUnwrap(TaskPool.decodeItem(Data(try git(["show", "\(BacklogSetting.defaultBranch):tasks/\(x.id).json"], in: server).utf8), fileDate: nil))
        XCTAssertEqual(onServer.title, "Anna war da")
    }

    func testACrashBeforeTheBranchMovedWithHalfTheFilesWrittenIsRepaired() throws {
        let server = try makeServer()
        let (_, ben, x, y) = try twoPeopleApart(server)
        defer { SharedBacklog.afterMergeCommitHook = nil }
        SharedBacklog.afterMergeCommitHook = { throw NSError(domain: "absturz", code: 1) }
        XCTAssertFalse(sync(ben).ok)
        SharedBacklog.afterMergeCommitHook = nil
        let note = try String(contentsOf: SharedBacklog.mergeNoteFile(in: ben.copy), encoding: .utf8).split(separator: "\n").map(String.init)
        // the move wrote one file and broke off before moving the branch; later Ben adds an item by hand
        try git(["checkout", note[1], "--", "tasks/\(x.id).json"], in: ben.copy)
        let z = try ben.pool.createItem(project: "wetterstation", title: "Thermometer")
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        for id in [x.id, y.id, z.id] { XCTAssertTrue(try filesOnServer(server).contains("tasks/\(id).json")) }
        XCTAssertEqual(item(ben, x.id)?.title, "Anna war da")
        XCTAssertEqual(item(ben, y.id)?.title, "Ben war da")
        XCTAssertEqual(item(ben, z.id)?.title, "Thermometer", "a change made after the crash stays")
        try assertNoMergeCommits(server)
    }

    func testServiceSettingsKeepTheNewerEntryPerServiceAndRunFilesTheServers() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        func write(_ p: Person, _ path: String, _ text: String) throws {
            let url = p.copy.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write(anna, "dienst.json", #"{"version": 1, "bauen": "claude", "dienste": {"bauserver": {"am": "2026-12-16T10:00:00Z", "erlaubt": true}, "nachtserver": {"am": "2026-12-16T10:00:00Z", "erlaubt": true}}}"#)
        try write(anna, "dienst-laeufe/x.bauserver.json", #"{"phase": "wartet"}"#)
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        try write(anna, "dienst.json", #"{"version": 1, "bauen": "codex", "dienste": {"bauserver": {"am": "2026-12-16T11:00:00Z", "erlaubt": false}, "nachtserver": {"am": "2026-12-16T10:00:00Z", "erlaubt": true}}}"#)
        try write(anna, "dienst-laeufe/x.bauserver.json", #"{"phase": "bauen"}"#)
        XCTAssertTrue(sync(anna).ok)
        try write(ben, "dienst.json", #"{"version": 1, "bauen": "agy", "dienste": {"bauserver": {"am": "2026-12-16T10:30:00Z", "erlaubt": true, "ausliefern": true}, "nachtserver": {"am": "2026-12-16T12:00:00Z", "erlaubt": false}, "neu": {"am": "2026-12-16T09:00:00Z", "erlaubt": true}}}"#)
        try write(ben, "dienst-laeufe/x.bauserver.json", #"{"phase": "pruefen"}"#)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        let settings = try json(ben.copy.appendingPathComponent("dienst.json"))
        XCTAssertEqual(settings["bauen"] as? String, "codex", "other keys: the server's")
        let services = try XCTUnwrap(settings["dienste"] as? [String: [String: Any]])
        XCTAssertEqual(services["bauserver"]?["erlaubt"] as? Bool, false, "Anna's entry is newer")
        XCTAssertNil(services["bauserver"]?["ausliefern"])
        XCTAssertEqual(services["nachtserver"]?["erlaubt"] as? Bool, false, "only Ben changed it")
        XCTAssertEqual(services["neu"]?["erlaubt"] as? Bool, true, "only Ben added it")
        XCTAssertEqual(try String(contentsOf: ben.copy.appendingPathComponent("dienst-laeufe/x.bauserver.json"), encoding: .utf8),
                       #"{"phase": "bauen"}"#, "someone was faster")
        XCTAssertEqual(try git(["log", "-1", "--format=%s", BacklogSetting.defaultBranch], in: server),
                       "Backlog: dienst.json geändert [skip ci]")
    }

    /// KI and models of a person – for all projects as per project – stay in that person's pool; only `dienst.json` (the
    /// dienst's AIs and models) and the notes (what was worked with) travel (RF-84).
    func testAIsAndModelsOfAPersonNeverTravelOnlyThoseOfTheDienst() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        try anna.pool.setModel("persoenlich-fable", role: .planen, drive: "claude", project: nil)
        try anna.pool.setModel("persoenlich-opus", role: .bauen, drive: "claude", project: "wetterstation")
        try anna.pool.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: [.claude, .codex, .agy])
        try anna.pool.updateDienstPermission(project: "wetterstation") {
            $0.allow("bauserver", by: "anna-mac")
            XCTAssertTrue($0.setModel("dienst-sonnet", role: .bauen, drive: .claude))
        }
        _ = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let r = sync(anna)
        XCTAssertTrue(r.ok, r.message)

        var everything = ""
        for file in try filesOnServer(server) {
            everything += try git(["show", "\(BacklogSetting.defaultBranch):\(file)"], in: server) + "\n"
        }
        for personal in ["persoenlich", "kiJeProjekt", "modelleJeProjekt"] {
            XCTAssertFalse(everything.contains(personal), personal)
        }
        XCTAssertTrue(everything.contains("dienst-sonnet"), "the dienst's model is for everyone to see")

        let ben = try person("ben-mac", server: server)
        XCTAssertEqual(ben.pool.drives(project: "wetterstation").config.develop, .claude, "Anna's AI for the project stays hers")
        XCTAssertEqual(ben.pool.loadOrganization().models, ModelSettings())
        XCTAssertEqual(try ben.pool.dienstPermission(project: "wetterstation").model(role: .bauen, drive: "claude"), "dienst-sonnet")
    }

    func testFeaturesAttachmentsAndUnreadableItemsWhenBothChangedThem() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "Regenmesser")
        let broken = try anna.pool.createItem(project: "wetterstation", title: "kaputt")
        let older = Feature(id: "f-alt", number: 1, project: "wetterstation", title: "Anfang", updated: Date(timeIntervalSince1970: 1_000))
        let undated = Feature(id: "f-ohne", number: 2, project: "wetterstation", title: "Anfang")
        for f in [older, undated] {
            try FileManager.default.createDirectory(at: anna.copy.appendingPathComponent("features"), withIntermediateDirectories: true)
            try TaskPool.encoder.encode(f).write(to: anna.copy.appendingPathComponent("features/\(f.id).json"))
        }
        _ = try anna.pool.saveAttachment(data: Data("eins".utf8), filename: "skizze.png", to: x)
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        func feature(_ p: Person, _ f: Feature, title: String, updated: Date?) throws {
            var g = f
            g.title = title
            g.updated = updated
            try TaskPool.encoder.encode(g).write(to: p.copy.appendingPathComponent("features/\(f.id).json"))
        }
        // Anna (first on the server): f-alt older than Ben's, f-ohne without date
        try feature(anna, older, title: "Anna", updated: Date(timeIntervalSince1970: 2_000))
        try feature(anna, undated, title: "Anna", updated: nil)
        try Data("anna".utf8).write(to: anna.copy.appendingPathComponent("attachments/\(x.id)/skizze.png"))
        try "{ kaputt von Anna".write(to: anna.copy.appendingPathComponent("tasks/\(broken.id).json"), atomically: true, encoding: .utf8)
        XCTAssertTrue(sync(anna).ok)
        try feature(ben, older, title: "Ben", updated: Date(timeIntervalSince1970: 3_000))
        try feature(ben, undated, title: "Ben", updated: Date(timeIntervalSince1970: 3_000))
        try Data("ben".utf8).write(to: ben.copy.appendingPathComponent("attachments/\(x.id)/skizze.png"))
        try "{ kaputt von Ben".write(to: ben.copy.appendingPathComponent("tasks/\(broken.id).json"), atomically: true, encoding: .utf8)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        let features = Dictionary(uniqueKeysWithValues: ben.pool.loadFeatures(project: "wetterstation").map { ($0.id, $0.title) })
        XCTAssertEqual(features["f-alt"], "Ben", "the newer date wins")
        XCTAssertEqual(features["f-ohne"], "Anna", "without a date on one side: the server's")
        XCTAssertEqual(try Data(contentsOf: ben.copy.appendingPathComponent("attachments/\(x.id)/skizze.png")), Data("anna".utf8))
        XCTAssertEqual(try Data(contentsOf: ben.copy.appendingPathComponent("attachments/\(x.id)/skizze-ben-mac.png")), Data("ben".utf8))
        XCTAssertEqual(item(ben, x.id)?.attachments, ["skizze.png", "skizze-ben-mac.png"])
        XCTAssertEqual(try String(contentsOf: ben.copy.appendingPathComponent("tasks/\(broken.id).json"), encoding: .utf8), "{ kaputt von Anna")
        XCTAssertEqual(try String(contentsOf: ben.copy.appendingPathComponent("tasks/\(broken.id).konflikt-ben-mac.json"), encoding: .utf8),
                       "{ kaputt von Ben")
        try assertNoMergeCommits(server)
    }

    func testCreatingWhenSomeoneElseJustCreatedTheBranchMergesInsteadOfOverwriting() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let x = try anna.pool.createItem(project: "wetterstation", title: "von Anna")
        XCTAssertTrue(sync(anna).ok)
        // Ben thought there was no backlog yet
        let mine = WorkItem(number: 7, project: "wetterstation", title: "von Ben")
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: tmp.appendingPathComponent("state-ben"))
        let r = SharedBacklog.create(remote: server.path, into: copy, items: [mine], features: [], attachments: [],
                                     project: "wetterstation")
        XCTAssertTrue(r.ok, r.message)
        XCTAssertTrue(try filesOnServer(server).contains("tasks/\(x.id).json"), "Anna's backlog stays")
        XCTAssertTrue(try filesOnServer(server).contains("tasks/\(mine.id).json"))
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: copy), try serverHead(server))
        XCTAssertTrue(FileManager.default.fileExists(atPath: SharedBacklog.originFile(copy: copy).path))
        try assertNoMergeCommits(server)
    }

    func testSyncSaysWhatKeepsItFromCarrying() throws {
        let server = try makeServer()
        // no copy yet
        let pool = try sharedPool(remote: server.path, copy: false)
        XCTAssertEqual(SharedBacklog.sync(project: "wetterstation", in: copyDir, pool: pool).issue, .notConnected)
        // a copy of another repository
        let foreign = try sharedPool(remote: server.path, origin: "https://github.com/ben/wetterstation.git")
        let r = SharedBacklog.sync(project: "wetterstation", in: copyDir, pool: foreign)
        XCTAssertEqual(r.issue, .foreignCopy)
        XCTAssertTrue(r.message.contains("github.com/ben/wetterstation"), r.message)
        // the settings can't be read
        try "{ kaputt".write(to: poolDir.appendingPathComponent("organize.json"), atomically: true, encoding: .utf8)
        let unreadable = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        XCTAssertEqual(SharedBacklog.sync(project: "wetterstation", in: copyDir, pool: unreadable).issue, .settingUnreadable)
        // another window carries it right now
        let anna = try person("anna-mac", server: server, creates: true)
        let busy = try SharedBacklog.withLock(copy: anna.copy) {
            let done = DispatchSemaphore(value: 0)
            let box = ResultBox()
            let p = anna
            Thread.detachNewThread {
                box.value = SharedBacklog.carry(project: "wetterstation", copy: p.copy, branch: BacklogSetting.defaultBranch,
                                                machine: "x", lockTimeout: 0.3)
                done.signal()
            }
            done.wait()
            return box.value
        }
        XCTAssertEqual(busy?.issue, .busy)
    }

    func testMergedItemsKeepUnknownKeysOfBothFiles() throws {
        let newer: [String: Any] = ["id": "a", "title": "neu", "zukunft": 1, "notes": [["id": "n1", "text": "x", "farbe": "rot"]]]
        let older: [String: Any] = ["id": "a", "title": "alt", "alt": true, "notes": [["id": "n2", "text": "y", "stern": true]]]
        let fresh = try JSONSerialization.data(withJSONObject: ["id": "a", "title": "neu",
                                                                "notes": [["id": "n1", "text": "x"], ["id": "n2", "text": "y"]]])
        let out = try XCTUnwrap(JSONSerialization.jsonObject(with: SharedBacklog.overlaid(fresh, newer: newer, older: older,
                                                                                          known: ["id", "title", "notes"],
                                                                                          nested: ["notes": ["id", "text"]])) as? [String: Any])
        XCTAssertEqual(out["zukunft"] as? Int, 1, "unknown keys of the newer file stay")
        XCTAssertNil(out["alt"])
        let notes = out["notes"] as? [[String: Any]] ?? []
        XCTAssertEqual(notes.first?["farbe"] as? String, "rot")
        XCTAssertEqual(notes.last?["stern"] as? Bool, true, "a note keeps its unknown keys from whichever file had it")
    }
    // MARK: - numbers (RF-20)

    private func item(_ number: Int, bug: Bool = false, id: String = UUID().uuidString, created: TimeInterval = 0) -> WorkItem {
        WorkItem(id: id, number: number, project: "wetterstation", title: "Nr. \(number)", isBug: bug,
                 created: Date(timeIntervalSince1970: created), updated: Date(timeIntervalSince1970: created))
    }

    func testRenumberGivesOnlyNewItemsWhoseNumberIsTakenTheNextFreeOne() {
        let server = (1...5).map { item($0) }
        let mine = [item(5, id: "b"), item(6, id: "a")]
        let (items, changes) = SharedBacklog.renumber(localNew: mine, server: server, machine: "ben-mac",
                                                      date: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(items.map(\.number), [7, 6], "V-6 is free and stays; V-5 is taken and gets the next after the highest")
        XCTAssertEqual(changes.map { "\($0.from)→\($0.to)" }, ["V-5→V-7"])
        XCTAssertEqual(items[0].notes.map(\.text), ["Nummer V-5 war im gemeinsamen Backlog schon vergeben – jetzt V-7"])
        XCTAssertEqual(items[0].notes.first?.machine, "ben-mac")
        XCTAssertTrue(items[1].notes.isEmpty)
        XCTAssertEqual(SharedBacklog.renumberedMessage(project: "wetterstation", from: "V-5", to: "V-7"),
                       "wetterstation: V-5 war schon vergeben (jemand war schneller) – dein Vorhaben heißt jetzt V-7.")
    }

    func testRenumberCountsVAndBTogetherAndOrdersByCreationThenID() {
        let server = [item(1), item(2, bug: true)]
        let mine = [item(2, id: "z", created: 5), item(1, bug: true, id: "y", created: 5), item(2, id: "x", created: 9)]
        let (items, changes) = SharedBacklog.renumber(localNew: mine, server: server)
        // y and z (same time, y first by id) collide with the server; x collides with z
        XCTAssertEqual(items.map(\.tag), ["V-4", "B-3", "V-5"])
        XCTAssertEqual(changes.map { "\($0.from)→\($0.to)" }, ["B-1→B-3", "V-2→V-4", "V-2→V-5"])
        let none = SharedBacklog.renumber(localNew: [item(3)], server: server)
        XCTAssertTrue(none.changes.isEmpty)
        XCTAssertEqual(none.items.map(\.number), [3])
    }

    func testJoiningRenumberedChainsKeepsTheFirstAndTheLastTag() {
        let joined = SharedBacklog.joinRenumbered([("V-5", "V-6"), ("B-2", "B-7")], [("V-6", "V-9"), ("V-1", "V-10")])
        XCTAssertEqual(joined.map { "\($0.from)→\($0.to)" }, ["V-5→V-9", "B-2→B-7", "V-1→V-10"])
    }

    /// A small generator with a fixed start (the same runs on every machine).
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testANumberOnceOnTheServerNeverChanges() {
        var rng = SplitMix(state: 20_261_216)
        for run in 1...20 {
            var server: [WorkItem] = []
            var carried: [String: Int] = [:]
            var known = [[WorkItem]](repeating: [], count: 3)
            var waiting = [[WorkItem]](repeating: [], count: 3)
            for step in 0..<40 {
                let who = Int.random(in: 0..<3, using: &rng)
                if Bool.random(using: &rng) {
                    // a new item here: numbered against what this person has seen and has waiting
                    let n = ((known[who] + waiting[who]).compactMap(\.number).max() ?? 0) + 1
                    waiting[who].append(item(n, bug: Bool.random(using: &rng), created: TimeInterval(step)))
                } else {
                    let (items, _) = SharedBacklog.renumber(localNew: waiting[who], server: server, machine: "p\(who)")
                    server += items
                    waiting[who] = []
                    known[who] = server
                }
                for it in server {
                    if let before = carried[it.id] {
                        XCTAssertEqual(it.number, before, "run \(run), step \(step): \(it.tag) changed its number")
                    } else {
                        carried[it.id] = it.number
                    }
                }
                let numbers = server.compactMap(\.number)
                XCTAssertEqual(Set(numbers).count, numbers.count, "run \(run), step \(step): a number twice on the server")
            }
        }
    }

    func testBothCreateV5AndTheSecondToCarryGetsV6WithANote() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        for title in ["eins", "zwei", "drei", "vier"] { try anna.pool.createItem(project: "wetterstation", title: title) }
        XCTAssertTrue(sync(anna).ok)
        let ben = try person("ben-mac", server: server)
        let annas = try anna.pool.createItem(project: "wetterstation", title: "von Anna")
        let bens = try ben.pool.createItem(project: "wetterstation", title: "von Ben")
        XCTAssertEqual(annas.tag, "V-5")
        XCTAssertEqual(bens.tag, "V-5")
        XCTAssertTrue(sync(anna).ok)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.renumbered.map { "\($0.from)→\($0.to)" }, ["V-5→V-6"])
        XCTAssertEqual(item(ben, bens.id)?.tag, "V-6")
        XCTAssertEqual(item(ben, bens.id)?.notes.last?.text, "Nummer V-5 war im gemeinsamen Backlog schon vergeben – jetzt V-6")
        XCTAssertEqual(item(ben, annas.id)?.tag, "V-5", "what lay on the server keeps its number")
        XCTAssertTrue(sync(anna).ok)
        XCTAssertEqual(item(anna, annas.id)?.tag, "V-5")
        XCTAssertEqual(item(anna, bens.id)?.tag, "V-6")
        XCTAssertEqual(SharedBacklog.pendingCount(in: ben.copy), 0)
        XCTAssertTrue(try git(["log", "-1", "--format=%s", BacklogSetting.defaultBranch], in: server).contains("V-6"))
        try assertNoMergeCommits(server)
    }

    func testBothCreateF1AndTheSecondToCarryGetsF2() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let ben = try person("ben-mac", server: server)
        let annas = try anna.pool.createFeature(project: "wetterstation", title: "Messwerte")
        let bens = try ben.pool.createFeature(project: "wetterstation", title: "Anzeige")
        XCTAssertEqual([annas.tag, bens.tag], ["F-1", "F-1"])
        XCTAssertTrue(sync(anna).ok)
        let r = sync(ben)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.renumbered.map { "\($0.from)→\($0.to)" }, ["F-1→F-2"])
        XCTAssertEqual(SharedBacklog.renumberedMessage(project: "wetterstation", from: "F-1", to: "F-2"),
                       "wetterstation: F-1 war schon vergeben (jemand war schneller) – dein Feature heißt jetzt F-2.")
        func tags(_ p: Person) -> [String: String] {
            Dictionary(uniqueKeysWithValues: p.pool.loadFeatures(project: "wetterstation").map { ($0.id, $0.tag) })
        }
        XCTAssertEqual(tags(ben), [annas.id: "F-1", bens.id: "F-2"])
        XCTAssertTrue(sync(anna).ok)
        XCTAssertEqual(tags(anna), [annas.id: "F-1", bens.id: "F-2"], "what lay on the server keeps its number")
        XCTAssertTrue(try git(["log", "-1", "--format=%s", BacklogSetting.defaultBranch], in: server).contains("F-2"))
        try assertNoMergeCommits(server)
    }

    func testAddingOwnFeaturesToABranchThereGivesThemFreeNumbers() throws {
        let server = try makeServer()
        let anna = try privatePool("anna-mac", server: server)
        _ = try anna.createFeature(project: "wetterstation", title: "von Anna")
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(anna), pool: anna, date: day).ok)
        let ben = try privatePool("ben-mac", server: server)
        let mine = try ben.createFeature(project: "wetterstation", title: "von Ben")
        _ = try ben.createItem(project: "wetterstation", title: "Vorhaben von Ben")
        let r = SharedBacklog.adopt(plan: try plan(ben), pool: ben, date: day)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertTrue(r.renumbered.contains { $0.from == "F-1" && $0.to == "F-2" }, "\(r.renumbered)")
        XCTAssertEqual(again(ben).loadFeatures(project: "wetterstation").first { $0.id == mine.id }?.tag, "F-2")
    }

    func testRenumberingFeaturesKeepsTheServersNumbers() {
        let created = Date(timeIntervalSince1970: 1_797_000_000)
        let server = [Feature(id: "s1", number: 1, project: "p", title: "s1"), Feature(id: "s2", number: 2, project: "p", title: "s2")]
        let mine = [Feature(id: "b", number: 2, project: "p", title: "b", created: created.addingTimeInterval(1)),
                    Feature(id: "a", number: 2, project: "p", title: "a", created: created),
                    Feature(id: "c", number: 3, project: "p", title: "c", created: created)]
        let (out, changes) = SharedBacklog.renumberFeatures(localNew: mine, server: server, date: created)
        XCTAssertEqual(out.map(\.tag), ["F-5", "F-4", "F-3"])
        XCTAssertEqual(changes.map { "\($0.from)→\($0.to)" }, ["F-2→F-4", "F-2→F-5"])
    }

    func testThreePeopleCreatingTheSameNumber() throws {
        let server = try makeServer()
        let anna = try person("anna-mac", server: server, creates: true)
        let ben = try person("ben-mac", server: server)
        let cleo = try person("cleo-mac", server: server)
        let a = try anna.pool.createItem(project: "wetterstation", title: "A")
        let b = try ben.pool.createItem(project: "wetterstation", title: "B", isBug: true)
        let c = try cleo.pool.createItem(project: "wetterstation", title: "C")
        XCTAssertEqual([a.tag, b.tag, c.tag], ["V-1", "B-1", "V-1"])
        XCTAssertTrue(sync(anna).ok)
        let rb = sync(ben)
        XCTAssertEqual(rb.renumbered.map { "\($0.from)→\($0.to)" }, ["B-1→B-2"], "V and B count together")
        let rc = sync(cleo)
        XCTAssertEqual(rc.renumbered.map { "\($0.from)→\($0.to)" }, ["V-1→V-3"])
        XCTAssertTrue(sync(anna).ok)
        XCTAssertTrue(sync(ben).ok)
        for p in [anna, ben, cleo] {
            XCTAssertEqual(p.pool.loadItems(project: "wetterstation").map(\.tag).sorted(), ["B-2", "V-1", "V-3"], p.name)
        }
    }

    func testDuplicatesInASharedBacklogAreNotRenumberedLikeInThePool() throws {
        let pool = try sharedPool()
        let tasks = copyDir.appendingPathComponent("tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        let older = item(3, id: "aaa", created: 1), younger = item(3, id: "bbb", created: 2)
        for it in [older, younger] {
            try TaskPool.encoder.encode(it).write(to: tasks.appendingPathComponent("\(it.id).json"))
        }
        XCTAssertTrue(try pool.renumberDuplicates(project: "wetterstation").isEmpty)
        let made = try pool.createItem(project: "wetterstation", title: "neu")
        XCTAssertEqual(made.number, 4)
        XCTAssertEqual(pool.loadItems(project: "wetterstation").filter { $0.number == 3 }.count, 2,
                       "on the server both keep their number")
        // a private project still heals them
        let privateTasks = poolDir.appendingPathComponent("projects/privat/tasks")
        try FileManager.default.createDirectory(at: privateTasks, withIntermediateDirectories: true)
        for it in [older, younger] {
            var own = it
            own.project = "privat"
            try TaskPool.encoder.encode(own).write(to: privateTasks.appendingPathComponent("\(own.id).json"))
        }
        XCTAssertEqual(try pool.renumberDuplicates(project: "privat").map(\.to), ["V-4"])
    }

    // MARK: - who wrote it (RF-21)

    func testPrivateItemsStayWithoutAuthorAndCreator() throws {
        let pool = TaskPool(poolPath: try sharedPool().rootURL.path, machineName: "buero-mac", stateDir: state,
                            authorLookup: { _, _, _, _ in "Anna" })
        let own = try pool.createItem(project: "privat", title: "Eigenes")
        _ = try pool.update(id: own.id, project: "privat") { $0.notes.append(ItemNote(machine: "buero-mac", text: "Notiz")) }
        let raw = try String(contentsOf: poolDir.appendingPathComponent("projects/privat/tasks/\(own.id).json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("author"), raw)
        XCTAssertFalse(raw.contains("createdBy"), raw)
        XCTAssertEqual(try TaskPool.encoder.encode(pool.loadItem(id: own.id, project: "privat")!),
                       try Data(contentsOf: poolDir.appendingPathComponent("projects/privat/tasks/\(own.id).json")),
                       "byte for byte what the encoder writes without the new fields")
    }

    func testWritingIntoASharedBacklogNamesThePerson() throws {
        _ = try sharedPool()
        let asked = Counter()
        let expectedCopy = copyDir.path
        let pool = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state,
                            authorLookup: { project, entry, copy, machine in
                                asked.add()
                                XCTAssertEqual(project, "wetterstation")
                                XCTAssertEqual(entry?.name, "wetterstation")
                                XCTAssertEqual(copy.path, expectedCopy)
                                XCTAssertEqual(machine, "buero-mac")
                                return "Anna"
                            })
        let made = try pool.createItem(project: "wetterstation", title: "Regenmesser")
        XCTAssertEqual(pool.loadItem(id: made.id, project: "wetterstation")?.createdBy, "Anna")
        _ = try pool.update(id: made.id, project: "wetterstation") {
            $0.notes.append(ItemNote(machine: "buero-mac", text: "von hier"))
            $0.notes.append(ItemNote(machine: "ben-mac", text: "von anderswo"))
            $0.notes.append(ItemNote(machine: "", text: "automatisch"))
        }
        _ = try pool.update(id: made.id, project: "wetterstation") { $0.notes.append(ItemNote(machine: "buero-mac", text: "zweite")) }
        let notes = try XCTUnwrap(pool.loadItem(id: made.id, project: "wetterstation")).notes
        XCTAssertEqual(notes.map { $0.author ?? "-" }, ["Anna", "-", "-", "Anna"])
        XCTAssertEqual(notes.map(\.byline), ["Anna (buero-mac)", "ben-mac", "", "Anna (buero-mac)"])
        XCTAssertEqual(asked.value, 1, "asked once per project and instance")
        let raw = try String(contentsOf: copyDir.appendingPathComponent("tasks/\(made.id).json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("@"), "no e-mail in the file")

        // a note already in the file isn't stamped later by someone else
        let other = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state,
                             authorLookup: { _, _, _, _ in "Ben" })
        _ = try other.update(id: made.id, project: "wetterstation") { $0.title = "Regenmesser (beheizt)" }
        XCTAssertEqual(try XCTUnwrap(other.loadItem(id: made.id, project: "wetterstation")).notes.compactMap(\.author),
                       ["Anna", "Anna"])
        XCTAssertEqual(other.loadItem(id: made.id, project: "wetterstation")?.createdBy, "Anna")

        // without a lookup: the machine's name
        let plain = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        XCTAssertEqual(try plain.createItem(project: "wetterstation", title: "ohne git").createdBy, "buero-mac")
        // moving an item in names the person too
        let idea = try plain.createItem(project: nil, title: "Idee")
        XCTAssertNil(idea.createdBy)
        XCTAssertEqual(try pool.moveItem(id: idea.id, from: nil, to: "wetterstation")?.createdBy, "Anna")
        XCTAssertEqual(pool.loadItem(id: idea.id, project: "wetterstation")?.createdBy, "Anna")
    }

    func testMergingKeepsAuthorsAndRenumberingWritesNone() {
        var a = WorkItem(number: 1, title: "x", updated: Date(timeIntervalSince1970: 10), createdBy: "Anna")
        a.notes = [ItemNote(id: "n1", date: Date(timeIntervalSince1970: 1), machine: "anna-mac", text: "eins", author: "Anna")]
        var b = WorkItem(id: a.id, number: 1, title: "x", updated: Date(timeIntervalSince1970: 20))
        b.notes = [ItemNote(id: "n2", date: Date(timeIntervalSince1970: 2), machine: "ben-mac", text: "zwei", author: "Ben")]
        let merged = TaskPool.mergeAll([a, b])
        XCTAssertEqual(merged.notes.map { $0.author ?? "-" }, ["Anna", "Ben"])
        XCTAssertEqual(merged.createdBy, "Anna", "taken from the other copy when the newer has none")
        let renumbered = SharedBacklog.renumber(localNew: [a], server: [WorkItem(number: 1, title: "y")], machine: "anna-mac")
        XCTAssertNil(renumbered.items[0].notes.last?.author)
    }

    func testByline() {
        XCTAssertEqual(ItemNote(machine: "buero-mac", text: "", author: "Anna").byline, "Anna (buero-mac)")
        XCTAssertEqual(ItemNote(machine: "buero-mac", text: "").byline, "buero-mac")
        XCTAssertEqual(ItemNote(machine: "buero-mac", text: "", author: "buero-mac").byline, "buero-mac")
        XCTAssertEqual(ItemNote(machine: "buero-mac", text: "", author: " ").byline, "buero-mac")
        XCTAssertEqual(ItemNote(machine: "", text: "", author: "Anna").byline, "Anna")
        XCTAssertEqual(ItemNote(machine: "", text: "").byline, "")
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10, minute: 2))!
        XCTAssertEqual(ItemNote(date: day, machine: "buero-mac", text: "Regen", author: "Anna").historyLine,
                       "16.12. 10:02 · Anna (buero-mac): Regen")
        XCTAssertEqual(ItemNote(date: day, machine: "", text: "Regen").historyLine, "16.12. 10:02: Regen")
    }

    func testTheAuthorComesFromGitInTheProjectFolderThenTheCopyThenTheMachine() throws {
        let folder = try makeProjectFolder("projekt", user: "Anna", remote: remote)
        let copy = tmp.appendingPathComponent("kopie")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try git(["init", "--quiet"], in: copy)
        try git(["config", "user.name", "Ben"], in: copy)
        XCTAssertEqual(SharedBacklog.authorName(projectFolder: folder, backlogCopy: copy, machine: "buero-mac"), "Anna")
        // no name of its own in the project folder: git's global one applies there
        try git(["config", "--unset", "user.name"], in: folder)
        XCTAssertEqual(SharedBacklog.authorName(projectFolder: folder, backlogCopy: copy, machine: "buero-mac"), "Test")
        // without a global name: the copy's, then the machine's
        let empty = tmp.appendingPathComponent("leere-gitconfig")
        try "".write(to: empty, atomically: true, encoding: .utf8)
        env.set("GIT_CONFIG_GLOBAL", empty.path)
        XCTAssertEqual(SharedBacklog.authorName(projectFolder: folder, backlogCopy: copy, machine: "buero-mac"), "Ben")
        XCTAssertEqual(SharedBacklog.authorName(projectFolder: tmp.appendingPathComponent("fehlt"), backlogCopy: nil,
                                                machine: "buero-mac"), "buero-mac")
        let entry = ProjectEntry(name: "projekt")
        XCTAssertEqual(SharedBacklog.authorLookup(projectsDir: tmp.path)("projekt", entry, copy, "buero-mac"), "Ben")
        try git(["config", "user.name", "Anna"], in: folder)
        XCTAssertEqual(SharedBacklog.authorLookup(projectsDir: tmp.path)("projekt", entry, copy, "buero-mac"), "Anna")
    }

    // MARK: - switching: pool ⇄ repository (RF-22)

    /// A private pool of `name` with `wetterstation` (address `server`), its own state folder.
    private func privatePool(_ name: String, server: URL) throws -> TaskPool {
        let poolURL = tmp.appendingPathComponent("pool-\(name)")
        try FileManager.default.createDirectory(at: poolURL, withIntermediateDirectories: true)
        let pool = TaskPool(poolPath: poolURL.path, machineName: name, stateDir: tmp.appendingPathComponent("state-\(name)"))
        try pool.saveProjects([ProjectEntry(name: "wetterstation", remote: server.path), ProjectEntry(name: "privat")])
        return pool
    }

    /// A fresh instance of the same pool (the setting is read once per instance).
    private func again(_ pool: TaskPool) -> TaskPool {
        TaskPool(poolPath: pool.rootURL.path, machineName: pool.machineName, stateDir: pool.stateDir)
    }

    /// Every file below `dir` with its content.
    private func snapshot(_ dir: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for file in files(below: dir) { out[file] = try Data(contentsOf: dir.appendingPathComponent(file)) }
        return out
    }

    /// Takes folders into `tmp/Papierkorb` instead of the real trash.
    private var fakeTrash: SharedBacklog.Trasher {
        let bin = tmp.appendingPathComponent("Papierkorb")
        return { url in
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let target = bin.appendingPathComponent("\(url.lastPathComponent)-\(UUID().uuidString.prefix(4))")
            do {
                try FileManager.default.moveItem(at: url, to: target)
                return .trashed(target.path)
            } catch {
                return .left(error.localizedDescription)
            }
        }
    }

    private let day = Date(timeIntervalSince1970: 1_797_415_200)  // 16.12.2026, midday everywhere

    /// Three items (one a bug, one with an attachment and a key this version doesn't know) and a feature in the pool.
    @discardableResult
    private func fill(_ pool: TaskPool) throws -> [WorkItem] {
        let a = try pool.createItem(project: "wetterstation", title: "Regenmesser")
        let b = try pool.createItem(project: "wetterstation", title: "Luftdruck null", isBug: true)
        let c = try pool.createItem(project: "wetterstation", title: "Frostwarnung")
        _ = try pool.saveAttachment(data: Data("skizze".utf8), filename: "skizze.png", to: a)
        _ = try pool.createFeature(project: "wetterstation", title: "Messwerte")
        let file = pool.rootURL.appendingPathComponent("projects/wetterstation/tasks/\(c.id).json")
        var raw = try json(file)
        raw["zukunft"] = "bleibt"
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: file)
        return [a, b, c]
    }

    private func plan(_ pool: TaskPool, file: StaticString = #filePath, line: UInt = #line) throws -> AdoptPlan {
        switch SharedBacklog.adoptPlan(project: "wetterstation", pool: pool) {
        case .success(let plan): return plan
        case .failure(let failure):
            XCTFail(failure.result.message, file: file, line: line)
            throw failure
        }
    }

    func testAdoptingWithoutABranchMovesEverythingAndKeepsTheNumbers() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        let p = try plan(pool)
        XCTAssertEqual([p.items, p.features, p.attachments], [3, 1, 1])
        XCTAssertFalse(p.branchExists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.copy.path), "planning without a branch fetches nothing")

        let r = SharedBacklog.adopt(plan: p, pool: pool, date: day)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.message, "wetterstation: Backlog liegt jetzt im Projekt-Repo (3 Vorhaben übertragen).")
        let now = again(pool)
        XCTAssertEqual(try now.backlogSetting(of: "wetterstation"), BacklogSetting(isShared: true))
        let items = now.loadItems(project: "wetterstation")
        XCTAssertEqual(items.map(\.tag).sorted(), before.map(\.tag).sorted(), "numbers stay")
        XCTAssertEqual(Set(items.map(\.id)), Set(before.map(\.id)))
        XCTAssertEqual(now.loadFeatures(project: "wetterstation").map(\.title), ["Messwerte"])
        let withPicture = try XCTUnwrap(items.first { $0.id == before[0].id })
        XCTAssertEqual(try now.readAttachment(filename: "skizze.png", of: withPicture), Data("skizze".utf8))
        let onServer = try filesOnServer(server)
        for item in before { XCTAssertTrue(onServer.contains("tasks/\(item.id).json")) }
        XCTAssertTrue(onServer.contains("attachments/\(before[0].id)/skizze.png"))
        XCTAssertEqual(onServer.filter { $0.hasPrefix("features/") }.count, 1)
        XCTAssertEqual(try git(["show", "\(BacklogSetting.defaultBranch):tasks/\(before[2].id).json"], in: server)
            .contains("\"zukunft\""), true, "keys this version doesn't know move along")
        // the pool files lie in the backup folder, which is never read
        let backup = try XCTUnwrap(r.backupFolder)
        XCTAssertEqual(backup.lastPathComponent, TaskPool.privateBackupName(date: day))
        XCTAssertEqual(backup.lastPathComponent, "privat-2026-12-16")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.appendingPathComponent("tasks/\(before[0].id).json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pool.rootURL.appendingPathComponent("projects/wetterstation/tasks").path))
        XCTAssertEqual(SharedBacklog.strayPrivateItems(project: "wetterstation", pool: now), 0)
        XCTAssertEqual(SharedBacklog.pendingCount(in: p.copy), 0)
    }

    // MARK: - attachments in a shared backlog (RF-28)

    func testTheSizeOfATooLargeAttachmentIsRoundedUp() {
        XCTAssertEqual(SharedBacklog.maxAttachmentBytes, 2_097_152)
        XCTAssertEqual(SharedBacklog.sizeText(2_097_153), "2,1 MB", "never „2,0 MB“ for a file above the limit")
        XCTAssertEqual(SharedBacklog.sizeText(3 * 1_048_576), "3,0 MB")
        XCTAssertEqual(SharedBacklog.sizeText(3 * 1_048_576 + 1), "3,1 MB")
        XCTAssertEqual(SharedBacklog.sizeText(12_582_912), "12,0 MB")
        XCTAssertEqual(SharedBacklog.attachmentTooLargeMessage(bytes: 2_097_153),
                       "Der Anhang ist zu groß für das gemeinsame Backlog (2,1 MB, höchstens 2 MB) – bitte verkleinern oder im Projekt ablegen.")
    }

    func testASharedBacklogTakesAttachmentsUpToExactlyTwoMegabytes() throws {
        let pool = try sharedPool()
        let item = try pool.createItem(project: "wetterstation", title: "Windfahne")
        let limit = SharedBacklog.maxAttachmentBytes
        let saved = try pool.saveAttachment(data: Data(repeating: 0x41, count: limit), filename: "genau.bin", to: item)
        XCTAssertEqual(saved.attachments, ["genau.bin"])
        XCTAssertEqual(try Data(contentsOf: copyDir.appendingPathComponent("attachments/\(item.id)/genau.bin")).count, limit)

        XCTAssertThrowsError(try pool.saveAttachment(data: Data(repeating: 0x41, count: limit + 1), filename: "zu-gross.bin", to: saved)) { error in
            guard case TaskPool.PoolError.attachmentTooLarge(let name, let bytes)? = error as? TaskPool.PoolError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(name, "zu-gross.bin")
            XCTAssertEqual(bytes, limit + 1)
            XCTAssertEqual(error.localizedDescription,
                           "Der Anhang ist zu groß für das gemeinsame Backlog (2,1 MB, höchstens 2 MB) – bitte verkleinern oder im Projekt ablegen.")
            XCTAssertEqual((error as? TaskPool.PoolError)?.appMessage, error.localizedDescription, "no command in it: the same for the app")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyDir.appendingPathComponent("attachments/\(item.id)/zu-gross.bin").path))
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.attachments, ["genau.bin"], "the item is unchanged")

        // a private project knows no such limit
        let own = try pool.createItem(project: "privat", title: "Großes Bild")
        XCTAssertEqual(try pool.saveAttachment(data: Data(repeating: 0x41, count: 3 * limit), filename: "gross.bin", to: own).attachments, ["gross.bin"])
        // … and the inbox neither
        let idea = try pool.createItem(project: nil, title: "Einfall")
        XCTAssertEqual(try pool.saveAttachment(data: Data(repeating: 0x41, count: limit + 1), filename: "gross.bin", to: idea).attachments, ["gross.bin"])
    }

    func testMovingAnItemWithATooLargeAttachmentIntoASharedBacklogMovesNothing() throws {
        let pool = try sharedPool()
        let item = try pool.createItem(project: "privat", title: "Großes Bild")
        _ = try pool.saveAttachment(data: Data(repeating: 0x41, count: SharedBacklog.maxAttachmentBytes + 1), filename: "gross.bin", to: item)
        XCTAssertThrowsError(try pool.moveItem(id: item.id, from: "privat", to: "wetterstation")) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("Der Anhang ist zu groß für das gemeinsame Backlog (2,1 MB"), "\(error)")
        }
        XCTAssertEqual(pool.loadItems(project: "privat").map(\.id), [item.id], "still where it was")
        XCTAssertTrue(pool.loadItems(project: "wetterstation").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyDir.appendingPathComponent("attachments/\(item.id)").path))
    }

    func testMovingABacklogIntoTheRepositoryLeavesTooLargeAttachmentsInTheBackupWithANote() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        _ = try pool.saveAttachment(data: Data(repeating: 0x41, count: SharedBacklog.maxAttachmentBytes + 1), filename: "video.mov", to: before[1])
        let tagged = try XCTUnwrap(pool.loadItem(id: before[1].id, project: "wetterstation"))
        let p = try plan(pool)
        XCTAssertEqual(p.attachments, 1, "only what fits is counted")
        XCTAssertEqual(p.tooLarge, ["video.mov (\(tagged.tag))"])
        let notice = SharedBacklog.adoptNotice(plan: p)
        XCTAssertEqual(notice.count, 6)
        XCTAssertEqual(notice[1], "1 Anhang ist zu groß für das gemeinsame Backlog (höchstens 2 MB) und bleibt im Pool: video.mov (\(tagged.tag)).")

        let r = SharedBacklog.adopt(plan: p, pool: pool, date: day)
        XCTAssertTrue(r.ok, r.message)
        let onServer = try filesOnServer(server)
        XCTAssertTrue(onServer.contains("attachments/\(before[0].id)/skizze.png"))
        XCTAssertFalse(onServer.contains { $0.hasSuffix("video.mov") }, "git forgets nothing: it never gets there")
        let moved = try XCTUnwrap(again(pool).loadItem(id: before[1].id, project: "wetterstation"))
        XCTAssertFalse(moved.attachments.contains("video.mov"))
        XCTAssertEqual(moved.notes.last?.text,
                       "Der Anhang „video.mov“ (2,1 MB) ist zu groß für das gemeinsame Backlog (höchstens 2 MB) – er blieb beim Umstellen im Pool unter projects/wetterstation/privat-2026-12-16/attachments.")
        XCTAssertNil(moved.notes.last?.author, "a note of Relaybox, not of a person")
        XCTAssertEqual(moved.tag, tagged.tag, "the number stays")
        let backup = try XCTUnwrap(r.backupFolder)
        XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent("attachments/\(before[1].id)/video.mov")).count,
                       SharedBacklog.maxAttachmentBytes + 1, "nothing is lost")
        // the item with the unknown key keeps it
        XCTAssertTrue(try git(["show", "\(BacklogSetting.defaultBranch):tasks/\(before[2].id).json"], in: server).contains("\"zukunft\""))
    }

    func testAPortableNameForAnOldAttachment() {
        XCTAssertEqual(SharedBacklog.portableAttachmentName("Frage?.png", taken: []), "Frage_.png")
        XCTAssertEqual(SharedBacklog.portableAttachmentName("a:b<c>|d*\"e.png", taken: []), "a_b_c__d__e.png")
        XCTAssertEqual(SharedBacklog.portableAttachmentName("NUL.png", taken: []), "_NUL.png")
        XCTAssertEqual(SharedBacklog.portableAttachmentName("notiz. ", taken: []), "notiz")
        XCTAssertEqual(SharedBacklog.portableAttachmentName("...", taken: []), "Anhang")
        // a name the item has already (in any case) gets a number
        XCTAssertEqual(SharedBacklog.portableAttachmentName("Frage?.png", taken: ["frage_.png"]), "Frage_-2.png")
        XCTAssertEqual(SharedBacklog.portableAttachmentName("Frage?.png", taken: ["frage_.png", "frage_-2.png"]), "Frage_-3.png")
        XCTAssertEqual(SharedBacklog.renamedAttachmentNote(from: "Frage?.png", to: "Frage_.png"),
                       "Der Anhang „Frage?.png“ heißt im gemeinsamen Backlog „Frage_.png“ – den alten Namen kann Windows nicht anlegen.")
    }

    #if !os(Windows)
    /// An attachment from before names were checked (`Frage?.png` – Windows can't create it) doesn't stop the move: it
    /// is taken over under a name every system can create, and its item says so.
    func testMovingABacklogIntoTheRepositoryRenamesOldAttachmentsWindowsCantCreate() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        let id = before[1].id
        _ = try pool.saveAttachment(data: Data("schon da".utf8), filename: "Frage_.png", to: before[1])
        let folder = pool.rootURL.appendingPathComponent("projects/wetterstation/attachments/\(id)")
        try Data("frage".utf8).write(to: folder.appendingPathComponent("Frage?.png"))
        try Data("nul".utf8).write(to: folder.appendingPathComponent("NUL.png"))
        let file = pool.rootURL.appendingPathComponent("projects/wetterstation/tasks/\(id).json")
        var raw = try json(file)
        raw["attachments"] = ["Frage?.png", "Frage_.png", "NUL.png"]
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: file)

        let r = SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day)
        XCTAssertTrue(r.ok, r.message)
        let onServer = try filesOnServer(server)
        XCTAssertTrue(onServer.contains("attachments/\(id)/Frage_-2.png"), "\(onServer)")
        XCTAssertTrue(onServer.contains("attachments/\(id)/Frage_.png"))
        XCTAssertTrue(onServer.contains("attachments/\(id)/_NUL.png"))
        XCTAssertFalse(onServer.contains { $0.hasSuffix("Frage?.png") || $0.hasSuffix("/NUL.png") })
        XCTAssertEqual(try git(["show", "\(BacklogSetting.defaultBranch):attachments/\(id)/Frage_-2.png"], in: server), "frage")
        let moved = try XCTUnwrap(again(pool).loadItem(id: id, project: "wetterstation"))
        XCTAssertEqual(moved.attachments, ["Frage_-2.png", "Frage_.png", "_NUL.png"])
        XCTAssertEqual(moved.notes.suffix(2).map(\.text), [
            "Der Anhang „Frage?.png“ heißt im gemeinsamen Backlog „Frage_-2.png“ – den alten Namen kann Windows nicht anlegen.",
            "Der Anhang „NUL.png“ heißt im gemeinsamen Backlog „_NUL.png“ – den alten Namen kann Windows nicht anlegen.",
        ])
        // the pool's files keep their names in the backup folder
        let backup = try XCTUnwrap(r.backupFolder)
        XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent("attachments/\(id)/Frage?.png")), Data("frage".utf8))
    }
    #endif

    func testAnUploadTheServerRefusesChangesNothing() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        try fill(pool)
        let hook = server.appendingPathComponent("hooks/pre-receive")
        try "#!/bin/sh\necho 'nicht erlaubt' >&2\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try makeExecutable(hook)
        let poolBefore = try snapshot(pool.rootURL)
        let p = try plan(pool)
        let r = SharedBacklog.adopt(plan: p, pool: pool, date: day)
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.issue, .rejected, r.message)
        XCTAssertEqual(try snapshot(pool.rootURL), poolBefore, "the pool stays byte for byte")
        XCTAssertEqual(try again(pool).backlogSetting(of: "wetterstation"), .private)
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.copy.path), "no half copy left")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(copy: p.copy).path))
    }

    func testThereAndBackAgain() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        let shared = again(pool)
        _ = try shared.update(id: before[1].id, project: "wetterstation") { $0.stage = .build }
        XCTAssertTrue(SharedBacklog.sync(project: "wetterstation", in: SharedBacklog.copyDir(project: "wetterstation",
                                                                                              stateDir: shared.stateDir),
                                         pool: shared).ok)

        let r = SharedBacklog.leave(project: "wetterstation", pool: again(pool), trash: fakeTrash)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.message, "wetterstation: Backlog wieder privat im Pool (3 Vorhaben kopiert).")
        let back = again(pool)
        XCTAssertEqual(try back.backlogSetting(of: "wetterstation"), .private)
        let items = back.loadItems(project: "wetterstation")
        XCTAssertEqual(items.map(\.tag).sorted(), before.map(\.tag).sorted())
        XCTAssertEqual(items.first { $0.id == before[1].id }?.stage, .build, "the latest state comes back")
        XCTAssertEqual(back.loadFeatures(project: "wetterstation").count, 1)
        let withPicture = try XCTUnwrap(items.first { $0.id == before[0].id })
        XCTAssertEqual(try back.readAttachment(filename: "skizze.png", of: withPicture), Data("skizze".utf8))
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: back.stateDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the copy went to the trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(copy: copy).path))
        XCTAssertEqual(files(below: tmp.appendingPathComponent("Papierkorb")).filter { $0.hasSuffix(".json") && $0.contains("/tasks/") }.count, 3)
        XCTAssertTrue(try filesOnServer(server).contains("tasks/\(before[0].id).json"), "the shared backlog stays for the others")
    }

    func testAWindowStillTakingTheBacklogForSharedNeverMakesTheCopyAgain() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        try fill(pool)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        let open = again(pool)
        XCTAssertTrue(open.place("wetterstation").isShared, "read once: shared, the copy is there")
        XCTAssertTrue(SharedBacklog.leave(project: "wetterstation", pool: again(pool), trash: fakeTrash).ok)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: pool.stateDir)
        XCTAssertThrowsError(try open.createItem(project: "wetterstation", title: "zu spät")) { error in
            guard case TaskPool.PoolError.sharedBacklogMissing("wetterstation")? = error as? TaskPool.PoolError else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the copy isn't made again")
        // the next try reads anew and writes into the pool
        XCTAssertNoThrow(try open.createItem(project: "wetterstation", title: "jetzt privat"))
        XCTAssertTrue(again(pool).loadItems(project: "wetterstation").contains { $0.title == "jetzt privat" })
    }

    func testLeavingIsRefusedWhileChangesWait() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        _ = try again(pool).update(id: before[0].id, project: "wetterstation") { $0.title = "noch nicht übertragen" }
        let r = SharedBacklog.leave(project: "wetterstation", pool: again(pool), trash: fakeTrash)
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.message, "Erst übertragen: 1 Änderung wartet noch (rb sync wetterstation).")
        XCTAssertEqual(r.appMessage, "Erst übertragen: 1 Änderung wartet noch. Hol einmal den Stand.")
        XCTAssertEqual(r.pending, 1)
        XCTAssertEqual(try again(pool).backlogSetting(of: "wetterstation"), BacklogSetting(isShared: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pool.rootURL.appendingPathComponent("projects/wetterstation/tasks").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Papierkorb").path))
    }

    func testRestoreUploadsTheCopyAsTheBranchAgain() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        try git(["update-ref", "-d", "refs/heads/\(BacklogSetting.defaultBranch)"], in: server)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: pool.stateDir)
        XCTAssertEqual(SharedBacklog.sync(project: "wetterstation", in: copy, pool: again(pool)).issue, .branchGone)
        let r = SharedBacklog.restore(project: "wetterstation", pool: again(pool))
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.message, "wetterstation: gemeinsames Backlog wiederhergestellt (3 Vorhaben).")
        for item in before { XCTAssertTrue(try filesOnServer(server).contains("tasks/\(item.id).json")) }
        XCTAssertTrue(SharedBacklog.sync(project: "wetterstation", in: copy, pool: again(pool)).ok)
        try assertNoMergeCommits(server)
    }

    func testReconnectFetchesTheRightBacklogOnlyWhenNothingWaitsInTheForeignCopy() throws {
        let server = try makeServer()
        let other = try makeServer("anderes.git")
        let pool = try privatePool("anna-mac", server: server)
        try fill(pool)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        // the other repository has a backlog of its own
        let elsewhere = tmp.appendingPathComponent("anderswo")
        let theirs = WorkItem(number: 1, project: "wetterstation", title: "aus dem anderen Repo")
        XCTAssertTrue(SharedBacklog.create(remote: other.path, into: elsewhere, items: [theirs], features: [], attachments: [],
                                           project: "wetterstation").ok)
        // the project now points at the other repository: the copy here is foreign
        try pool.saveProjects([ProjectEntry(name: "wetterstation", remote: other.path)])
        XCTAssertTrue(again(pool).scanItems(project: "wetterstation").notConnected)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: pool.stateDir)
        let stray = copy.appendingPathComponent("tasks/wartet.json")
        try TaskPool.encoder.encode(WorkItem(id: "wartet", number: 9, project: "wetterstation", title: "wartet")).write(to: stray)

        let refused = SharedBacklog.reconnect(project: "wetterstation", pool: again(pool), trash: fakeTrash)
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(refused.message, "In der Backlog-Kopie warten noch 1 Änderung für ein anderes Repo "
                       + "(\(SharedBacklog.normalizedRemote(server.path))) – erst dort übertragen.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path), "nothing taken away")

        try FileManager.default.removeItem(at: stray)
        let r = SharedBacklog.reconnect(project: "wetterstation", pool: again(pool), trash: fakeTrash)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(again(pool).loadItems(project: "wetterstation").map(\.title), ["aus dem anderen Repo"])
        XCTAssertEqual(try String(contentsOf: SharedBacklog.originFile(copy: copy), encoding: .utf8),
                       SharedBacklog.normalizedRemote(other.path) + "\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Papierkorb").path), "the old copy is in the trash")
    }

    // Windows: symbolische Links brauchen dort Sonderrechte – ausgenommen.
    #if !os(Windows)
    func testTheCopyBelongsWhenTheProjectFolderNamesTheRepositoryInAnotherForm() throws {
        let server = try makeServer()
        // the pool names the repository by another path than the project folder's `origin` (an alias, a moved repo)
        let alias = tmp.appendingPathComponent("alias.git")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: server)
        let pool = try privatePool("anna-mac", server: alias)
        try fill(pool)
        let folder = try makeProjectFolder("wetterstation-anna", user: "Anna", remote: server.path)
        XCTAssertNotEqual(SharedBacklog.normalizedRemote(alias.path), SharedBacklog.normalizedRemote(server.path))
        let plan: AdoptPlan
        switch SharedBacklog.adoptPlan(project: "wetterstation", pool: pool, projectFolder: folder) {
        case .success(let found): plan = found
        case .failure(let failure): return XCTFail(failure.result.message)
        }
        XCTAssertEqual(plan.remote, server.path, "cloned from the folder's address")
        XCTAssertTrue(SharedBacklog.adopt(plan: plan, pool: pool, projectFolder: folder, date: day).ok)
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: pool.stateDir)
        XCTAssertEqual(try String(contentsOf: SharedBacklog.originFile(copy: copy), encoding: .utf8),
                       SharedBacklog.normalizedRemote(alias.path) + "\n", "the note names what the pool compares with")
        let now = again(pool)
        XCTAssertFalse(now.scanItems(project: "wetterstation").notConnected)
        XCTAssertNoThrow(try now.createItem(project: "wetterstation", title: "Neu"))
        XCTAssertTrue(SharedBacklog.sync(project: "wetterstation", in: copy, pool: now, projectFolder: folder).ok)

        // a copy noted by an older version with the folder's form: „neu verbinden“ only writes the note anew and
        // keeps what waits in it
        try (SharedBacklog.normalizedRemote(server.path) + "\n").write(to: SharedBacklog.originFile(copy: copy),
                                                                        atomically: true, encoding: .utf8)
        XCTAssertTrue(again(pool).scanItems(project: "wetterstation").notConnected)
        let stray = copy.appendingPathComponent("tasks/wartet.json")
        try TaskPool.encoder.encode(WorkItem(id: "wartet", number: 9, project: "wetterstation", title: "wartet")).write(to: stray)
        let r = SharedBacklog.reconnect(project: "wetterstation", pool: again(pool), projectFolder: folder, trash: fakeTrash)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.message, "wetterstation: Backlog-Kopie gehört zum Repo des Projekts – wieder verbunden.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path), "what waits stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Papierkorb").path))
        XCTAssertFalse(again(pool).scanItems(project: "wetterstation").notConnected)
    }
    #endif

    func testABranchThereWithOwnItemsAddsThemWithNewNumbersOrKeepsThemAside() throws {
        let server = try makeServer()
        let anna = try privatePool("anna-mac", server: server)
        _ = try anna.createItem(project: "wetterstation", title: "von Anna 1")
        _ = try anna.createItem(project: "wetterstation", title: "von Anna 2")
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(anna), pool: anna, date: day).ok)

        // Ben lays his two items next to them: their numbers were taken
        let ben = try privatePool("ben-mac", server: server)
        let b1 = try ben.createItem(project: "wetterstation", title: "von Ben 1")
        _ = try ben.createItem(project: "wetterstation", title: "von Ben 2")
        let p = try plan(ben)
        XCTAssertTrue(p.branchExists)
        XCTAssertTrue(p.madeCopy)
        XCTAssertEqual([p.items, p.serverItems], [2, 2])
        XCTAssertTrue(p.hasOwnItems)
        let r = SharedBacklog.adopt(plan: p, pool: ben, date: day)
        XCTAssertTrue(r.ok, r.message)
        XCTAssertEqual(r.message, "wetterstation: gemeinsames Backlog verbunden – 2 Vorhaben dazugelegt.")
        // both were made in the same second: which comes first is decided by the id (`renumber`)
        XCTAssertEqual(r.renumbered.map(\.from).sorted(), ["V-1", "V-2"])
        XCTAssertEqual(r.renumbered.map(\.to).sorted(), ["V-3", "V-4"])
        let benNow = again(ben)
        XCTAssertEqual(benNow.loadItems(project: "wetterstation").map(\.tag).sorted(), ["V-1", "V-2", "V-3", "V-4"])
        let renamed = try XCTUnwrap(benNow.loadItem(id: b1.id, project: "wetterstation"))
        XCTAssertEqual(renamed.notes.last?.text, "Nummer V-1 war im gemeinsamen Backlog schon vergeben – jetzt \(renamed.tag)")
        XCTAssertEqual(try filesOnServer(server).filter { $0.hasPrefix("tasks/") }.count, 4)
        XCTAssertNotNil(r.backupFolder, "his pool files lie aside")

        // Cleo keeps hers aside
        let cleo = try privatePool("cleo-mac", server: server)
        _ = try cleo.createItem(project: "wetterstation", title: "von Cleo")
        let kept = SharedBacklog.adopt(plan: try plan(cleo), pool: cleo, addOwn: false, date: day)
        XCTAssertTrue(kept.ok, kept.message)
        XCTAssertEqual(kept.message, "wetterstation: gemeinsames Backlog verbunden (4 Vorhaben).")
        XCTAssertEqual(kept.backupFolder?.lastPathComponent, "privat-2026-12-16")
        XCTAssertEqual(again(cleo).loadItems(project: "wetterstation").count, 4)
        XCTAssertEqual(try filesOnServer(server).filter { $0.hasPrefix("tasks/") }.count, 4, "nothing of Cleo's was uploaded")

        // Dora has nothing of her own; Eve says no to the question
        let dora = try privatePool("dora-mac", server: server)
        let joined = SharedBacklog.adopt(plan: try plan(dora), pool: dora, date: day)
        XCTAssertTrue(joined.ok, joined.message)
        XCTAssertNil(joined.backupFolder)
        XCTAssertEqual(again(dora).loadItems(project: "wetterstation").count, 4)
        let eve = try privatePool("eve-mac", server: server)
        let asked = try plan(eve)
        SharedBacklog.discard(asked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: asked.copy.path))
        XCTAssertEqual(try again(eve).backlogSetting(of: "wetterstation"), .private)
        try assertNoMergeCommits(server)
    }

    func testPlanningSaysWhatKeepsItFromSwitching() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        try pool.saveProjects([ProjectEntry(name: "wetterstation"), ProjectEntry(name: "fern", remote: tmp.appendingPathComponent("fehlt.git").path)])
        guard case .failure(let noAddress) = SharedBacklog.adoptPlan(project: "wetterstation", pool: pool) else { return XCTFail() }
        XCTAssertTrue(noAddress.result.message.contains("hat keine Adresse eines Git-Servers"), noAddress.result.message)
        guard case .failure(let offline) = SharedBacklog.adoptPlan(project: "fern", pool: pool) else { return XCTFail() }
        XCTAssertEqual(offline.result.issue, .offline, offline.result.message)
        try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "fern")
        guard case .failure(let already) = SharedBacklog.adoptPlan(project: "fern", pool: again(pool)) else { return XCTFail() }
        XCTAssertEqual(already.result.message, "„fern“ führt sein Backlog schon gemeinsam im Projekt-Repo.")
        XCTAssertEqual(SharedBacklog.leave(project: "wetterstation", pool: pool, trash: fakeTrash).message,
                       "„wetterstation“ führt sein Backlog schon privat im Pool.")
    }

    func testItemsLeftInThePoolOfASharedProjectAreCounted() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        try fill(pool)
        _ = try pool.createItem(project: "privat", title: "eigenes")
        XCTAssertEqual(SharedBacklog.strayPrivateItems(project: "wetterstation", pool: pool), 0, "private: nothing stray")
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        // an older Relaybox on another machine still writes into the pool
        let tasks = pool.rootURL.appendingPathComponent("projects/wetterstation/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        let old = WorkItem(number: 4, project: "wetterstation", title: "von der alten Fassung")
        try TaskPool.encoder.encode(old).write(to: tasks.appendingPathComponent("\(old.id).json"))
        XCTAssertEqual(SharedBacklog.strayPrivateItems(project: "wetterstation", pool: again(pool)), 1)
        XCTAssertEqual(SharedBacklog.strayPrivateItems(project: "privat", pool: again(pool)), 0)
        XCTAssertFalse(again(pool).loadItems(project: "wetterstation").contains { $0.id == old.id }, "never shown as shared")
    }

    // MARK: - offered by the repository (RF-24)

    func testTheHintToUseASharedBacklogOnlyForPrivateProjectsWhoseRepositoryHasTheBranch() throws {
        let server = try makeServer()
        // Anna's project has code on the server, no shared backlog yet
        let annaFolder = try makeProjectFolder("anna-projekt", user: "Anna", remote: server.path)
        try "# Wetterstation\n".write(to: annaFolder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try git(["add", "-A"], in: annaFolder)
        try git(["commit", "--quiet", "-m", "Anfang"], in: annaFolder)
        try git(["push", "--quiet", "origin", "HEAD:refs/heads/main"], in: annaFolder)
        let benFolder = tmp.appendingPathComponent("ben-projekt")
        try git(["clone", "--quiet", server.path, benFolder.path], in: tmp)
        let ben = try privatePool("ben-mac", server: server)
        XCTAssertFalse(SharedBacklog.isOffered(inProjectFolder: benFolder))
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: ben, projectFolder: benFolder),
                     "no branch: no hint")

        // Anna moves her backlog into the repository; Ben's folder learns of the branch with the next fetch
        let anna = try privatePool("anna-mac", server: server)
        try fill(anna)
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(anna), pool: anna, date: day).ok)
        XCTAssertFalse(SharedBacklog.isOffered(inProjectFolder: benFolder), "never asks the server itself")
        try git(["fetch", "--quiet", "origin"], in: benFolder)
        XCTAssertTrue(SharedBacklog.isOffered(inProjectFolder: benFolder))
        XCTAssertFalse(SharedBacklog.isOffered(inProjectFolder: benFolder, branch: "team/backlog"))
        XCTAssertEqual(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(ben), projectFolder: benFolder),
                       "wetterstation hat ein gemeinsames Backlog im Repo. Verwenden: rb projekt backlog wetterstation gemeinsam")
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(ben), projectFolder: nil),
                     "not cloned here: nothing to look at")
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(ben),
                                                 projectFolder: tmp.appendingPathComponent("gibt-es-nicht")))

        // shared (Anna, and Ben once he uses it): no hint any more
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(anna), projectFolder: benFolder))
        try ben.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(ben), projectFolder: benFolder))

        // settings that can't be read: Relaybox doesn't know where the backlog lies and says nothing about it
        let other = try privatePool("cara-mac", server: server)
        try Data("{kaputt".utf8).write(to: other.rootURL.appendingPathComponent("organize.json"))
        XCTAssertNil(SharedBacklog.offeredNotice(project: "wetterstation", pool: again(other), projectFolder: benFolder))
    }

    func testTheSentenceToUseASharedBacklogQuotesTheProject() {
        XCTAssertEqual(SharedBacklog.offeredSentence(project: "Wetter Station"),
                       "Wetter Station hat ein gemeinsames Backlog im Repo. Verwenden: rb projekt backlog 'Wetter Station' gemeinsam")
    }

    // MARK: - words for switching and showing (RF-23a)

    private func adoptPlan(items: Int, features: Int, attachments: Int, branch: String = BacklogSetting.defaultBranch,
                           serverItems: Int = 0) -> AdoptPlan {
        AdoptPlan(project: "wetterstation", remote: "https://example.invalid/wetterstation.git", branch: branch, items: items,
                  features: features, attachments: attachments, branchExists: serverItems > 0, serverItems: serverItems,
                  serverFeatures: 0, copy: tmp, madeCopy: false)
    }

    func testTheFivePointsBeforeMovingIntoTheRepository() {
        XCTAssertEqual(SharedBacklog.adoptQuestion(project: "wetterstation"), "Backlog von „wetterstation“ ins Projekt-Repo legen?")
        XCTAssertEqual(SharedBacklog.adoptNotice(plan: adoptPlan(items: 12, features: 2, attachments: 3)), [
            "12 Vorhaben, 2 Features und 3 Anhänge ziehen um (Nummern bleiben).",
            "Sie liegen dann auf einem eigenen Zweig „relaybox/backlog“ im Repo.",
            "Alle, die das Repo lesen können, sehen das Backlog; alle, die schreiben können, ändern es.",
            "Dein Name (aus git) und der Name dieses Rechners stehen an deinen Notizen.",
            "Dein Eingang und deine KI-Rollen bleiben privat.",
        ])
        // the app: the branch only behind „Details“
        let app = SharedBacklog.adoptNotice(plan: adoptPlan(items: 12, features: 2, attachments: 3), forApp: true)
        XCTAssertEqual(app.count, 5)
        XCTAssertEqual(app[1], "Sie liegen dann im Projekt-Repo, getrennt vom Code.")
        XCTAssertFalse(app.joined().contains("relaybox/backlog"))
        XCTAssertEqual(app[3], "Dein Name (aus git) und der Name dieses Macs stehen an deinen Notizen.")
    }

    func testTheFivePointsCountInTheSingularAndLeaveOutWhatIsNotThere() {
        let one = SharedBacklog.adoptNotice(plan: adoptPlan(items: 1, features: 0, attachments: 0))
        XCTAssertEqual(one[0], "1 Vorhaben zieht um (die Nummer bleibt).")
        XCTAssertEqual(one[1], "Es liegt dann auf einem eigenen Zweig „relaybox/backlog“ im Repo.")
        XCTAssertEqual(SharedBacklog.adoptNotice(plan: adoptPlan(items: 1, features: 1, attachments: 1))[0],
                       "1 Vorhaben, 1 Feature und 1 Anhang ziehen um (die Nummer bleibt).")
        XCTAssertEqual(SharedBacklog.adoptNotice(plan: adoptPlan(items: 4, features: 0, attachments: 2))[0],
                       "4 Vorhaben und 2 Anhänge ziehen um (Nummern bleiben).")
        XCTAssertEqual(SharedBacklog.adoptNotice(plan: adoptPlan(items: 0, features: 2, attachments: 0))[0],
                       "2 Features ziehen um.")
        let empty = SharedBacklog.adoptNotice(plan: adoptPlan(items: 0, features: 0, attachments: 0, branch: "team/backlog"))
        XCTAssertEqual(empty.count, 5)
        XCTAssertEqual(empty[0], "Noch liegt nichts im Backlog – das gemeinsame Backlog beginnt leer.")
        XCTAssertEqual(empty[1], "Das Backlog liegt dann auf einem eigenen Zweig „team/backlog“ im Repo.")
    }

    func testTheSentencesOfTheAppsSheets() {
        let copy = URL(fileURLWithPath: "/tmp/kopie")
        XCTAssertEqual(SharedBacklog.adoptAppTitle(project: "wetterstation"), "Backlog von „wetterstation“ gemeinsam führen?")
        XCTAssertEqual(SharedBacklog.addOwnAppTitle(project: "wetterstation"), "„wetterstation“ hat schon ein gemeinsames Backlog")
        let four = AdoptPlan(project: "wetterstation", remote: "x", items: 4, branchExists: true, serverItems: 37, copy: copy)
        XCTAssertEqual(SharedBacklog.addOwnAppText(plan: four),
                       "Im Projekt-Repo liegen schon 37 Vorhaben. Du hast hier 4 eigene Vorhaben. Legst du sie dazu, bekommen "
                       + "sie dort neue Nummern und sind für alle im Projekt sichtbar – mit deinem Namen (aus git) und dem "
                       + "Namen dieses Macs an deinen Notizen.")
        let one = AdoptPlan(project: "wetterstation", remote: "x", items: 1, branchExists: true, serverItems: 1, copy: copy)
        XCTAssertEqual(SharedBacklog.addOwnAppText(plan: one),
                       "Im Projekt-Repo liegen schon 1 Vorhaben. Du hast hier 1 eigenes Vorhaben. Legst du es dazu, bekommt "
                       + "es dort eine neue Nummer und ist für alle im Projekt sichtbar – mit deinem Namen (aus git) und dem "
                       + "Namen dieses Macs an deinen Notizen.")
        let features = AdoptPlan(project: "wetterstation", remote: "x", features: 2, branchExists: true, serverItems: 5, copy: copy)
        XCTAssertTrue(SharedBacklog.addOwnAppText(plan: features).contains("Du hast hier 2 eigene Features. Legst du sie dazu, "
                                                                           + "sind sie für alle im Projekt sichtbar"))
        XCTAssertEqual(SharedBacklog.keptAsideAppMessage(items: 4, features: 0),
                       "Deine 4 Vorhaben bleiben im Pool liegen und erscheinen hier nicht mehr.")
        XCTAssertEqual(SharedBacklog.keptAsideAppMessage(items: 1, features: 0),
                       "Dein Vorhaben bleibt im Pool liegen und erscheint hier nicht mehr.")
        XCTAssertEqual(SharedBacklog.leaveAppTitle(project: "wetterstation"), "Backlog von „wetterstation“ wieder privat führen?")
        XCTAssertEqual(SharedBacklog.leaveAppText(items: 41),
                       "Der aktuelle Stand (41 Vorhaben) wird in deinen Pool kopiert. Das gemeinsame Backlog bleibt für die "
                       + "anderen bestehen – Änderungen von dort kommen bei dir nicht mehr an.")
        XCTAssertEqual(SharedBacklog.leaveBlockedAppText(pending: 2), "Erst übertragen: 2 Änderungen warten noch. Hol einmal den Stand.")
        XCTAssertEqual(SharedBacklog.leaveBlockedAppText(pending: 1), "Erst übertragen: 1 Änderung wartet noch. Hol einmal den Stand.")
        XCTAssertEqual(SharedBacklog.reconnectAppText(project: "wetterstation"),
                       "Die Backlog-Kopie auf diesem Mac gehört zu einem anderen Projekt gleichen Namens. Relaybox legt sie "
                       + "in den Papierkorb und holt das Backlog von „wetterstation“ neu.")
        XCTAssertEqual(SharedBacklog.waitingWords(1), "1 wartet")
        XCTAssertEqual(SharedBacklog.waitingWords(2), "2 warten")
        // the app's five points: the branch only behind „Details“, „Mac“ instead of „Rechner“
        let fresh = AdoptPlan(project: "wetterstation", remote: "x", items: 12, features: 2, attachments: 3, copy: copy)
        let points = SharedBacklog.adoptNotice(plan: fresh, forApp: true)
        XCTAssertEqual(points.count, 5)
        XCTAssertEqual(points[1], "Sie liegen dann im Projekt-Repo, getrennt vom Code.")
        XCTAssertFalse(points.joined().contains("Zweig"))
        XCTAssertFalse(points.joined().contains("relaybox/backlog"))
        for text in [SharedBacklog.addOwnAppText(plan: four), SharedBacklog.leaveAppText(items: 3),
                     SharedBacklog.reconnectAppText(project: "w"), SharedBacklog.waitingCardHelp] + points {
            XCTAssertFalse(text.contains(" rb ") || text.hasPrefix("rb "), "no commands in the app: \(text)")
            XCTAssertFalse(text.lowercased().contains("branch") || text.contains("Commit") || text.contains("Push"), text)
        }
    }

    func testTheSentencesAroundSwitching() {
        XCTAssertEqual(SharedBacklog.addOwnQuestion(plan: adoptPlan(items: 4, features: 0, attachments: 0, serverItems: 37)),
                       "wetterstation hat schon ein gemeinsames Backlog (37 Vorhaben). Deine 4 privaten Vorhaben dazulegen? "
                       + "Sie bekommen dort neue Nummern, falls ihre schon vergeben sind; dein Name (aus git) und der Name "
                       + "dieses Rechners stehen dann an deinen Notizen.")
        XCTAssertEqual(SharedBacklog.addOwnQuestion(plan: adoptPlan(items: 1, features: 0, attachments: 0, serverItems: 2)),
                       "wetterstation hat schon ein gemeinsames Backlog (2 Vorhaben). Dein privates Vorhaben dazulegen? "
                       + "Es bekommt dort eine neue Nummer, falls seine schon vergeben ist; dein Name (aus git) und der Name "
                       + "dieses Rechners stehen dann an deinen Notizen.")
        XCTAssertEqual(SharedBacklog.addOwnQuestion(plan: adoptPlan(items: 0, features: 1, attachments: 0, serverItems: 2)),
                       "wetterstation hat schon ein gemeinsames Backlog (2 Vorhaben). Dein privates Feature dazulegen? "
                       + "Dein Name (aus git) und der Name dieses Rechners stehen dann an deinen Notizen.")
        XCTAssertEqual(SharedBacklog.keptAsideMessage(items: 4, features: 0, folder: "projects/wetterstation/privat-2026-12-16"),
                       "Deine 4 Vorhaben bleiben im Pool unter projects/wetterstation/privat-2026-12-16 liegen.")
        XCTAssertEqual(SharedBacklog.keptAsideMessage(items: 1, features: 0, folder: "x"), "Dein Vorhaben bleibt im Pool unter x liegen.")
        XCTAssertEqual(SharedBacklog.keptAsideMessage(items: 1, features: 2, folder: "x"),
                       "Dein Vorhaben und 2 Features bleiben im Pool unter x liegen.")
        XCTAssertEqual(SharedBacklog.colleaguesHint(project: "wetterstation"),
                       "Kolleginnen und Kollegen: rb projekt backlog wetterstation gemeinsam")
        XCTAssertEqual(SharedBacklog.colleaguesHint(project: "Wetter Station", branch: "team/backlog"),
                       "Kolleginnen und Kollegen: rb projekt backlog 'Wetter Station' gemeinsam --zweig team/backlog")
        XCTAssertEqual(SharedBacklog.leaveQuestion(project: "wetterstation", items: 41),
                       "Backlog von „wetterstation“ wieder privat führen? Der aktuelle Stand (41 Vorhaben) wird in deinen "
                       + "Pool kopiert. Das gemeinsame Backlog im Repo bleibt für die anderen bestehen – Änderungen von dort "
                       + "kommen bei dir nicht mehr an.")
        XCTAssertNil(SharedBacklog.strayNotice(project: "wetterstation", count: 0))
        XCTAssertEqual(SharedBacklog.strayNotice(project: "wetterstation", count: 3),
                       "3 Vorhaben von wetterstation liegen noch privat im Pool (von einem Rechner mit älterer Relaybox) – "
                       + "ins gemeinsame Backlog übernehmen: rb projekt backlog wetterstation gemeinsam")
        XCTAssertEqual(SharedBacklog.strayNotice(project: "wetterstation", count: 1)?.hasPrefix("1 Vorhaben von wetterstation liegt noch"), true)
    }

    func testTheStatusOfABacklogWithoutNetwork() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        XCTAssertEqual(SharedBacklog.status(project: "wetterstation", pool: pool), .private)
        XCTAssertEqual(BacklogStatus.private.placeWords, "privat im Pool")
        XCTAssertEqual(BacklogStatus.private.detailLine(), "")
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)

        var status = SharedBacklog.status(project: "wetterstation", pool: again(pool))
        XCTAssertTrue(status.isShared)
        XCTAssertNil(status.issue)
        XCTAssertEqual(status.pending, 0)
        XCTAssertNotNil(status.lastSync, "the first upload counts as carried")
        XCTAssertEqual(status.placeWords, "gemeinsam im Projekt-Repo")
        // a change not carried yet waits – also without network
        _ = try again(pool).update(id: before[0].id, project: "wetterstation") { $0.title = "geändert" }
        status = SharedBacklog.status(project: "wetterstation", pool: again(pool))
        XCTAssertEqual(status.pending, 1)
        XCTAssertEqual(status.pendingItemIDs, [before[0].id])
        let utc = TimeZone(identifier: "UTC")!
        status.lastSync = day
        XCTAssertEqual(status.detailLine(timeZone: utc), "Zweig relaybox/backlog · abgeglichen 16.12. 10:00 · 1 Änderung wartet auf Übertragung")
        status.pending = 3
        status.lastSync = nil
        XCTAssertEqual(status.detailLine(timeZone: utc), "Zweig relaybox/backlog · noch nie abgeglichen · 3 Änderungen warten auf Übertragung")
        status.pending = 0
        XCTAssertEqual(status.detailLine(timeZone: utc), "Zweig relaybox/backlog · noch nie abgeglichen")

        // the copy gone: not connected, said with the table's sentence
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: pool.stateDir)
        try FileManager.default.moveItem(at: copy, to: tmp.appendingPathComponent("weg"))
        let missing = SharedBacklog.status(project: "wetterstation", pool: again(pool))
        XCTAssertEqual(missing.issue, .notConnected)
        XCTAssertEqual(SharedBacklog.issueMessage(missing, project: "wetterstation"),
                       "Das gemeinsame Backlog von „wetterstation“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ (rb sync wetterstation).")
        // a copy of another repository
        try FileManager.default.moveItem(at: tmp.appendingPathComponent("weg"), to: copy)
        try "example.invalid/anderes\n".write(to: SharedBacklog.originFile(copy: copy), atomically: true, encoding: .utf8)
        let foreign = SharedBacklog.status(project: "wetterstation", pool: again(pool))
        XCTAssertEqual(foreign.issue, .foreignCopy)
        XCTAssertEqual(foreign.foreignAddress, "example.invalid/anderes")
        XCTAssertNil(SharedBacklog.issueMessage(.private, project: "wetterstation"))
    }

    func testTheSentencesAroundProposals() {
        XCTAssertEqual(SharedBacklog.proposalsQuestion(count: 3), "3 vorgeschlagene Ideen ins gemeinsame Backlog übertragen?")
        XCTAssertEqual(SharedBacklog.proposalsQuestion(count: 1), "1 vorgeschlagene Idee ins gemeinsame Backlog übertragen?")
        XCTAssertEqual(SharedBacklog.proposalsKeptMessage(count: 3),
                       "Die 3 Ideen liegen in deinem Eingang (rb ideen --alle) – von dort lassen sie sich später zuordnen "
                       + "(rb zuordnen <V-Nr> <Projekt>).")
        XCTAssertTrue(SharedBacklog.proposalsKeptMessage(count: 1).hasPrefix("Die Idee liegt in deinem Eingang"))
    }

    func testBringingUpToDateFetchesAMissingCopyAndCarriesAnExistingOne() throws {
        let server = try makeServer()
        let anna = try privatePool("anna-mac", server: server)
        try fill(anna)
        XCTAssertNil(SharedBacklog.bringUpToDate(project: "wetterstation", pool: anna), "private: nothing to do")
        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(anna), pool: anna, date: day).ok)
        // a second machine of the same pool: the setting says shared, the copy isn't there yet
        let second = TaskPool(poolPath: anna.rootURL.path, machineName: "laptop", stateDir: tmp.appendingPathComponent("state-laptop"))
        XCTAssertEqual(SharedBacklog.status(project: "wetterstation", pool: second).issue, .notConnected)
        let fetched = try XCTUnwrap(SharedBacklog.bringUpToDate(project: "wetterstation", pool: second))
        XCTAssertTrue(fetched.ok, fetched.message)
        XCTAssertEqual(again(second).loadItems(project: "wetterstation").count, 3)
        // there now: carried
        _ = try again(second).createItem(project: "wetterstation", title: "vom Laptop")
        let carried = try XCTUnwrap(SharedBacklog.bringUpToDate(project: "wetterstation", pool: again(second)))
        XCTAssertTrue(carried.ok, carried.message)
        XCTAssertEqual(carried.sent, 1)
        XCTAssertEqual(SharedBacklog.status(project: "wetterstation", pool: again(second)).pending, 0)
        let fromAnna = try XCTUnwrap(SharedBacklog.bringUpToDate(project: "wetterstation", pool: again(anna)))
        XCTAssertEqual(fromAnna.received, 1, fromAnna.message)
        // the server just didn't answer for the code: „not reachable“ with what waits, without asking again
        XCTAssertNil(SharedBacklog.unreachableResult(project: "privat", pool: again(anna)))
        _ = try again(anna).createItem(project: "wetterstation", title: "wartet")
        let offline = try XCTUnwrap(SharedBacklog.unreachableResult(project: "wetterstation", pool: again(anna)))
        XCTAssertEqual(offline.issue, .offline)
        XCTAssertEqual(offline.pending, 1)
        XCTAssertEqual(offline.message, "wetterstation: Der Git-Server ist nicht erreichbar (VPN an?). 1 Änderung am gemeinsamen "
                       + "Backlog ist hier gespeichert und wird beim nächsten „Stand holen“ übertragen.")
        // an unreadable setting touches nothing
        try "{ kaputt".write(to: anna.rootURL.appendingPathComponent("organize.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SharedBacklog.bringUpToDate(project: "wetterstation", pool: again(anna))?.issue, .settingUnreadable)
    }

    // MARK: - showing a shared backlog (RF-23c)

    func testTheLinesForAnOldStateAndTheMirror() {
        let utc = TimeZone(identifier: "UTC")!
        var status = BacklogStatus(isShared: true, lastSync: day, pending: 2)
        // reading commands never go on the network: an hour later a line says how old the state is
        XCTAssertNil(status.staleLine(project: "wetterstation", now: day.addingTimeInterval(3599), timeZone: utc))
        XCTAssertEqual(status.staleLine(project: "wetterstation", now: day.addingTimeInterval(3601), timeZone: utc),
                       "Gemeinsames Backlog: Stand von 16.12. 10:00 – Neuestes holen: rb sync wetterstation")
        XCTAssertEqual(status.mirrorLine(timeZone: utc),
                       "Gemeinsames Backlog (Zweig relaybox/backlog) · abgeglichen 16.12. 10:00 · 2 Änderungen warten auf Übertragung")
        XCTAssertEqual(status.mirrorLine(known: false, timeZone: utc), "Gemeinsames Backlog (Zweig relaybox/backlog)")
        status.pending = 0
        XCTAssertEqual(status.mirrorLine(timeZone: utc), "Gemeinsames Backlog (Zweig relaybox/backlog) · abgeglichen 16.12. 10:00")
        status.lastSync = nil
        XCTAssertEqual(status.staleLine(project: "Wetter Station", now: day, timeZone: utc),
                       "Gemeinsames Backlog: noch nie abgeglichen – Neuestes holen: rb sync 'Wetter Station'")
        XCTAssertNil(BacklogStatus.private.staleLine(project: "x"))
        XCTAssertNil(BacklogStatus(isShared: true, issue: .notConnected).staleLine(project: "x"), "the problem is said instead")
        XCTAssertEqual(SharedBacklog.assignedSharedWords, "gemeinsames Backlog – für alle im Projekt sichtbar")
    }

    func testTheMirrorOfASharedProjectHasASecondHeadLine() throws {
        let server = try makeServer()
        let pool = try privatePool("anna-mac", server: server)
        let before = try fill(pool)
        let folder = try makeProjectFolder("wetterstation", user: "Anna", remote: server.path)
        let entry = ProjectEntry(name: "wetterstation", remote: server.path)
        let mirror = folder.appendingPathComponent(".relaybox/backlog.md")
        pool.syncBacklogFile(project: entry, projectsDir: tmp.path)
        let privateText = try String(contentsOf: mirror, encoding: .utf8)
        XCTAssertFalse(privateText.contains("Gemeinsames Backlog"), "private: as before")
        XCTAssertTrue(privateText.contains(" Ideen)\n*Hinweis für KI-Sitzungen"), "private: the head stays byte for byte")

        XCTAssertTrue(SharedBacklog.adopt(plan: try plan(pool), pool: pool, date: day).ok)
        let copyLookup: TaskPool.CopyLookup = { copy in (SharedBacklog.lastSync(in: copy), SharedBacklog.pendingCount(in: copy)) }
        let shared = TaskPool(poolPath: pool.rootURL.path, machineName: pool.machineName, stateDir: pool.stateDir, copyLookup: copyLookup)
        _ = try shared.update(id: before[0].id, project: "wetterstation") { $0.title = "geändert" }
        shared.syncBacklogFile(project: entry, projectsDir: tmp.path)
        let lines = try String(contentsOf: mirror, encoding: .utf8).components(separatedBy: "\n")
        let head = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("Stand: ") })
        XCTAssertTrue(lines[head + 1].hasPrefix("Gemeinsames Backlog (Zweig relaybox/backlog) · abgeglichen "), lines[head + 1])
        XCTAssertTrue(lines[head + 1].hasSuffix(" · 1 Änderung wartet auf Übertragung"), lines[head + 1])
        // without a lookup (nobody asks git): only where it lies
        again(pool).syncBacklogFile(project: entry, projectsDir: tmp.path)
        XCTAssertTrue(try String(contentsOf: mirror, encoding: .utf8).contains("\nGemeinsames Backlog (Zweig relaybox/backlog)\n"))
    }

    func testTheStatusWhenTheSettingCantBeRead() throws {
        let pool = try sharedPool()
        try "{ kaputt".write(to: poolDir.appendingPathComponent("organize.json"), atomically: true, encoding: .utf8)
        let status = SharedBacklog.status(project: "wetterstation", pool: again(pool))
        XCTAssertEqual(status.issue, .settingUnreadable)
        XCTAssertEqual(status.placeWords, "unbekannt (Pool-Einstellungen nicht lesbar)")
    }

}

/// A counter several threads may add to.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

/// A result one thread hands to another.
private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: BacklogSyncResult?
    var value: BacklogSyncResult? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Holds the lock file of a shared backlog like another process: another open file (POSIX `flock`, Windows
/// `LockFileEx` on its own handle – Windows locks belong to the handle).
private final class ForeignLock {
    #if os(Windows)
    private var handle: HANDLE?
    #else
    private var fd: Int32 = -1
    #endif

    init?(_ path: String) {
        #if os(Windows)
        let native = PathRules.windowsNativePath(path)
        let access = DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE)
        let share = DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let opened = native.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, access, share, nil, DWORD(truncatingIfNeeded: OPEN_ALWAYS), DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let opened, opened != INVALID_HANDLE_VALUE else { return nil }
        var overlapped = OVERLAPPED()
        guard LockFileEx(opened, DWORD(SharedBacklog.windowsLockFlags), 0, 1, 0, &overlapped) else {
            CloseHandle(opened)
            return nil
        }
        handle = opened
        #else
        fd = open(path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        #endif
    }

    func release() {
        #if os(Windows)
        guard let held = handle else { return }
        var overlapped = OVERLAPPED()
        _ = UnlockFileEx(held, 0, 1, 0, &overlapped)
        CloseHandle(held)
        handle = nil
        #else
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
        #endif
    }
}
