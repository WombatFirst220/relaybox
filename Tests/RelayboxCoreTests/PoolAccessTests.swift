import Foundation
import XCTest
@testable import RelayboxCore

/// Knocking first and every other access to the pool with a time limit: probe, existence, folders, writing, deleting,
/// moving (`PoolFile.probe`, `exists`, `makeFolder`, `write`, `remove`, `move`).
final class PoolAccessTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-poolaccess-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetReaderForTests()
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        PoolFile.lstatOverride = nil
        PoolFile.beforeWriteHook = nil
        PoolFile.limitOverride = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ name: String, _ text: String = "x") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func seconds(_ body: () -> Void) -> TimeInterval {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    private func assertError(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line,
                             _ check: (TaskPool.PoolError) -> Bool) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard let poolError = error as? TaskPool.PoolError, check(poolError) else {
                return XCTFail("\(error)", file: file, line: line)
            }
        }
    }

    private func isTimedOut(_ error: TaskPool.PoolError) -> Bool {
        if case .timedOut = error { return true }
        return false
    }

    private func isNotLocal(_ error: TaskPool.PoolError) -> Bool {
        if case .notLocal = error { return true }
        return false
    }

    /// Answers `presence` of the entries named `names` with „only online“ (OneDrive).
    private func onlineOnly(_ names: Set<String>) {
        PoolFile.presenceOverride = { names.contains($0.lastPathComponent) ? .onlineOnly(.oneDrive) : nil }
    }

    // MARK: probe

    func testProbeOfAPoolThatDoesNotAnswerStallsTheRunAndEveryAccessGivesUpAtOnce() throws {
        let file = try write("projects.conf", "a\t-\n")
        let poolName = tmp.lastPathComponent
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == poolName { Thread.sleep(forTimeInterval: 2) }
            return nil
        }
        let took = seconds { assertError({ try PoolFile.probe(tmp, limit: 0.2) }, isTimedOut) }
        XCTAssertLessThan(took, 6)
        XCTAssertLessThan(took, 1.5)
        XCTAssertTrue(PoolFile.stalled)
        XCTAssertLessThan(seconds { assertError({ _ = try PoolFile.read(file) }, isTimedOut) }, 0.1)
        XCTAssertLessThan(seconds { assertError({ try PoolFile.write(Data("b".utf8), to: file) }, isTimedOut) }, 0.1)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "a\t-\n")
    }

    func testProbeOfALocalOrMissingPoolIsFine() throws {
        XCTAssertNoThrow(try PoolFile.probe(tmp))
        XCTAssertNoThrow(try PoolFile.probe(tmp.appendingPathComponent("gibt-es-nicht")))
        XCTAssertFalse(PoolFile.stalled)
        onlineOnly([tmp.lastPathComponent])
        assertError({ try PoolFile.probe(tmp) }, isNotLocal)
    }

    // MARK: existence

    func testExistsAnswersOnlyWhatTheFileSystemSaysClearly() throws {
        let there = try write("organize.json", "{}")
        XCTAssertTrue(try PoolFile.exists(there, root: tmp))
        XCTAssertFalse(try PoolFile.exists(tmp.appendingPathComponent("fehlt.json"), root: tmp))
        onlineOnly(["organize.json"])
        assertError({ _ = try PoolFile.exists(there, root: tmp) }, isNotLocal)
    }

    func testExistsThatRunsIntoTheLimitThrowsAndIsNeverFalse() throws {
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "fehlt.json" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        assertError({ _ = try PoolFile.exists(tmp.appendingPathComponent("fehlt.json"), limit: 0.2) }, isTimedOut)
    }

    func testMissingFileWithANextcloudPlaceholderIsNeitherThereNorMissingAndIsNeverWrittenNextToIt() throws {
        _ = try write("tasks/X.json.nextcloud", "")
        let target = tmp.appendingPathComponent("tasks/X.json")
        assertError({ _ = try PoolFile.exists(target, root: tmp) }) {
            if case .notLocal("X.json", .nextcloud) = $0 { return true }
            return false
        }
        assertError({ try PoolFile.write(Data("{}".utf8), to: target, root: tmp) }, isNotLocal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "no X.json next to X.json.nextcloud")
    }

    func testPoolFolderThatDoesNotAnswerIsNotMissing() throws {
        let config = RelayboxConfig(poolPath: tmp.path, projectsDir: tmp.path, machineName: "m")
        XCTAssertTrue(config.poolFolderExists)
        XCTAssertFalse(RelayboxConfig(poolPath: tmp.appendingPathComponent("fehlt").path, projectsDir: tmp.path,
                                      machineName: "m").poolFolderExists)
        let poolName = tmp.lastPathComponent
        PoolFile.limitOverride = 0.2
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == poolName { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        XCTAssertTrue(config.poolFolderExists, "a time limit is no „not there“")
    }

    // MARK: folders

    func testMakeFolderNeverCreatesAnythingInAFolderThatLiesOnlyOnline() throws {
        let online = tmp.appendingPathComponent("projects/demo/tasks")
        try FileManager.default.createDirectory(at: online, withIntermediateDirectories: true)
        onlineOnly(["tasks"])
        let inside = online.appendingPathComponent("neu")
        assertError({ try PoolFile.makeFolder(inside, root: tmp) }, isNotLocal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path))
        PoolFile.presenceOverride = nil
        try PoolFile.makeFolder(inside, root: tmp)
        try PoolFile.makeFolder(inside, root: tmp)  // there already: fine
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    // MARK: writing

    func testWriteOverAFileThatLiesOnlyOnlineIsRefusedAndTheFileStays() throws {
        let file = try write("projects/demo/tasks/abc.json", "alt")
        onlineOnly(["abc.json"])
        assertError({ try PoolFile.write(Data("neu".utf8), to: file, root: tmp) }) {
            if case .notLocal("abc.json", .oneDrive) = $0 { return true }
            return false
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "alt")
        // into a folder that lies only online neither
        onlineOnly(["tasks"])
        let other = file.deletingLastPathComponent().appendingPathComponent("def.json")
        assertError({ try PoolFile.write(Data("neu".utf8), to: other, root: tmp) }, isNotLocal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }

    func testWriteThatHangsIsUnclearStallsTheRunAndIsNeverTriedAgain() throws {
        let file = tmp.appendingPathComponent("organize.json")
        let writes = PathLog()
        PoolFile.beforeWriteHook = { url in
            writes.add(url.lastPathComponent)
            Thread.sleep(forTimeInterval: 1)
        }
        assertError({ try PoolFile.write(Data("{}".utf8), to: file, root: tmp, limit: 0.2) }) {
            if case .writeUnclear("organize.json") = $0 { return true }
            return false
        }
        XCTAssertTrue(PoolFile.stalled)
        XCTAssertEqual(
            TaskPool.PoolError.writeUnclear("organize.json").errorDescription,
            "„organize.json“: Der Pool hat beim Speichern 15 Sekunden lang nicht geantwortet. Ob gespeichert wurde, ist offen – "
                + "bitte nach dem nächsten „Neu einlesen“ nachsehen.")
        // the pool refuses every further write at once – there is no second try
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        assertError({ try pool.updateOrganization { $0.cli.develop = .codex } }) {
            if case .timedOut("organize.json") = $0 { return true }
            return false
        }
        assertError({ try PoolFile.write(Data("{}".utf8), to: file, root: tmp) }, isTimedOut)
        XCTAssertEqual(writes.count("organize.json"), 1)
    }

    func testWriteWaitingBehindASlowJobIsTakenOutNeverRunsAndStallsNothing() throws {
        let slow = try write("langsam.json", "l")
        let target = tmp.appendingPathComponent("neu.json")
        let looked = PathLog()
        let writes = PathLog()
        PoolFile.presenceOverride = { url in
            looked.add(url.lastPathComponent)
            if url.lastPathComponent == "langsam.json" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        PoolFile.beforeWriteHook = { writes.add($0.lastPathComponent) }
        let slowDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = try? PoolFile.read(slow, limit: 5)
            slowDone.signal()
        }
        while looked.count("langsam.json") == 0 { Thread.sleep(forTimeInterval: 0.01) }
        assertError({ try PoolFile.write(Data("n".utf8), to: target, limit: 0.2) }) {
            if case .timedOut("neu.json") = $0 { return true }  // never `writeUnclear`: it never started
            return false
        }
        XCTAssertFalse(PoolFile.stalled)
        XCTAssertEqual(slowDone.wait(timeout: .now() + 5), .success)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(writes.count("neu.json"), 0, "never written")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testUpdateOrganizationWritesNothingWhenTheLookHangs() throws {
        let file = try write("organize.json", "{\n  \"categories\" : []\n}")
        let before = try Data(contentsOf: file)
        PoolFile.limitOverride = 0.2
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "organize.json" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        assertError({ try pool.updateOrganization { $0.cli.develop = .codex } }, isTimedOut)
        XCTAssertEqual(try Data(contentsOf: file), before, "byte for byte")
    }

    func testNewItemWhileStalledIsRefusedAndTakesNoNumber() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let first = try pool.createItem(project: "demo", title: "Eins")
        XCTAssertEqual(first.number, 1)
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "haengt" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        assertError({ _ = try PoolFile.presence(of: tmp.appendingPathComponent("haengt"), limit: 0.2) }, isTimedOut)
        XCTAssertTrue(PoolFile.stalled)
        assertError({ _ = try pool.createItem(project: "demo", title: "Zwei") }, isTimedOut)
        PoolFile.presenceOverride = nil
        PoolFile.resetReaderForTests()
        XCTAssertEqual(pool.loadItems(project: "demo").map(\.title), ["Eins"])
        XCTAssertEqual(try pool.createItem(project: "demo", title: "Zwei").number, 2, "no number was used up")
    }

    // MARK: deleting and moving

    func testRemoveAndMoveNeverTouchAFileThatLiesOnlyOnline() throws {
        let file = try write("projects/demo/attachments/abc/bild.png", "png")
        let target = tmp.appendingPathComponent("projects/demo/attachments/abc/kopie.png")
        onlineOnly(["bild.png"])
        assertError({ try PoolFile.remove(file, root: tmp) }, isNotLocal)
        assertError({ try PoolFile.move(file, to: target, root: tmp) }, isNotLocal)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        // into a folder that lies only online neither
        let other = try write("projects/demo/notiz.txt", "n")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("projects/demo/ziel"), withIntermediateDirectories: true)
        onlineOnly(["ziel"])
        assertError({ try PoolFile.move(other, to: tmp.appendingPathComponent("projects/demo/ziel/notiz.txt"), root: tmp) },
                    isNotLocal)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        // local: done
        PoolFile.presenceOverride = nil
        try PoolFile.move(file, to: target, root: tmp)
        XCTAssertTrue(try PoolFile.remove(target, root: tmp))
        XCTAssertFalse(try PoolFile.remove(target, root: tmp), "nothing left to remove")
    }

    func testConflictCopyThatLiesOnlyOnlineStaysWhenTheItemIsSaved() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let item = try pool.createItem(project: "demo", title: "Eins")
        let dir = tmp.appendingPathComponent("projects/demo/tasks")
        let readable = dir.appendingPathComponent("\(item.id) 2.json")
        let placeholder = dir.appendingPathComponent("\(item.id) 3.json")
        try FileManager.default.copyItem(at: dir.appendingPathComponent("\(item.id).json"), to: readable)
        try FileManager.default.copyItem(at: dir.appendingPathComponent("\(item.id).json"), to: placeholder)
        onlineOnly([placeholder.lastPathComponent])
        XCTAssertEqual(pool.scanItems(project: "demo").notLocal, [placeholder.lastPathComponent])
        _ = try pool.update(id: item.id, project: "demo") { $0.title = "Eins!" }
        XCTAssertFalse(FileManager.default.fileExists(atPath: readable.path), "a readable copy goes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: placeholder.path), "the placeholder stays")
        XCTAssertEqual(pool.scanItems(project: "demo").notLocal, [placeholder.lastPathComponent])
    }

    func testMovingAnItemTakesItsAttachmentsAlongThroughPoolFile() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        var item = try pool.createItem(project: nil, title: "Mit Bild")
        item = try pool.saveAttachment(data: Data("png".utf8), filename: "bild.png", to: item)
        let moved = try XCTUnwrap(try pool.moveItem(id: item.id, from: nil, to: "demo"))
        XCTAssertEqual(try pool.readAttachment(filename: "bild.png", of: moved), Data("png".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("inbox/\(item.id).json").path))
    }

    // MARK: Nachprüfung Stapel A

    func testOneItemFileThatLiesOnlyOnlineMakesNoOlderPoolAndTheProjectListIsStillWritten() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.addProject(ProjectEntry(name: "demo"))
        let item = try pool.createItem(project: "demo", title: "Eins")
        _ = try pool.createItem(project: "demo", title: "Zwei")
        let file = tmp.appendingPathComponent("projects/demo/tasks/\(item.id).json").standardizedFileURL.path
        // a File Provider placeholder (iCloud Drive, OneDrive …): the file is there, its content is only online
        PoolFile.lstatOverride = { $0 == file ? .found(dataless: true, directory: false) : nil }
        XCTAssertEqual(try PoolFile.presence(of: URL(fileURLWithPath: file + "/task.md"), root: tmp), .missing,
                       "below a file there is nothing – also when the file lies only online")
        XCTAssertFalse(LegacyPoolImport.isLegacyPool(tmp.path))
        try pool.addProject(ProjectEntry(name: "zweites"))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["demo", "zweites"])
        XCTAssertEqual(pool.scanItems(project: "demo").notLocal, ["\(item.id).json"])
        // the same with the debug switch (path part of the name)
        PoolFile.lstatOverride = nil
        env.set(PoolFile.debugOnlineOnlyVariable, "\(item.id):icloud")
        XCTAssertFalse(LegacyPoolImport.isLegacyPool(tmp.path))
        XCTAssertTrue(try pool.removeProject(named: "zweites"))
    }

    func testOlderPoolWhoseTaskFolderLiesOnlyOnlineIsStillOne() throws {
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("projects/demo/tasks/20261110-dark"),
                                                withIntermediateDirectories: true)
        let folder = tmp.appendingPathComponent("projects/demo/tasks/20261110-dark").standardizedFileURL.path
        PoolFile.lstatOverride = { $0 == folder ? .found(dataless: true, directory: true) : nil }
        XCTAssertTrue(LegacyPoolImport.isLegacyPool(tmp.path))
        XCTAssertTrue(LegacyPoolImport.isNewFormatItemFile("abc.json"))
        XCTAssertTrue(LegacyPoolImport.isNewFormatItemFile("abc.json.nextcloud"))
        XCTAssertFalse(LegacyPoolImport.isNewFormatItemFile("20261110-dark"))
    }

    // Windows: symbolische Links brauchen dort Sonderrechte (Entwicklermodus) – ausgenommen.
    #if !os(Windows)
    func testPoolFolderThatIsALinkIsReadThroughTheLink() throws {
        let real = tmp.appendingPathComponent("echt")
        let pool = TaskPool(poolPath: real.path, machineName: "m")
        let item = try pool.createItem(project: "demo", title: "Eins")
        let link = tmp.appendingPathComponent("verweis")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let viaLink = TaskPool(poolPath: link.path, machineName: "m")
        XCTAssertEqual(viaLink.loadItems(project: "demo").map(\.id), [item.id])
        XCTAssertEqual(try PoolFile.presence(of: link.appendingPathComponent("projects/demo/tasks/\(item.id).json"), root: link),
                       .local)
        // a link to a file where a folder should be: nothing below it
        let file = try write("datei.txt")
        let fileLink = tmp.appendingPathComponent("dateiverweis")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: file)
        XCTAssertEqual(try PoolFile.presence(of: fileLink.appendingPathComponent("x.json"), root: tmp), .missing)
    }
    #endif

    func testRemoveOfAFolderWithSomethingOnlyOnlineInsideDeletesNothing() throws {
        let kept = try write("projects/demo/attachments/abc/notiz.txt", "n")
        let online = try write("projects/demo/attachments/abc/bild.png", "png")
        let folder = tmp.appendingPathComponent("projects/demo/attachments/abc")
        onlineOnly(["bild.png"])
        assertError({ try PoolFile.remove(folder, root: tmp) }) { error in
            guard case .notLocal(let name, .oneDrive) = error else { return false }
            return name == "abc/bild.png"
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: online.path))
        PoolFile.presenceOverride = nil
        XCTAssertTrue(try PoolFile.remove(folder, root: tmp))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testMovingAnItemThatLiesOnlyOnlineIsRefusedNotMissing() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let item = try pool.createItem(project: nil, title: "Im Eingang")
        onlineOnly(["\(item.id).json"])
        assertError({ _ = try pool.moveItem(id: item.id, from: nil, to: "demo") }, isNotLocal)
        XCTAssertNil(try pool.moveItem(id: "gibt-es-nicht", from: nil, to: "demo"), "really missing stays nil")
        let unread = pool.unreadItems(in: [nil])
        XCTAssertEqual(unread, TaskPool.UnreadItems(notLocal: 1, service: .oneDrive))
        XCTAssertEqual(PoolPresenceNotice.itemNotFound(ref: "V-3", unread: unread, system: .macOS), [
            "„V-3“ ließ sich nicht finden – 1 Vorhaben liegt nur online (OneDrive); es kann darunter sein.",
            "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.",
        ])
        XCTAssertEqual(PoolPresenceNotice.itemNotFound(ref: "V-3", unread: TaskPool.UnreadItems()), ["Vorhaben „V-3“ nicht gefunden."])
        XCTAssertEqual(PoolPresenceNotice.itemNotFound(ref: "V-3", unread: TaskPool.UnreadItems(unreadable: 2), system: .linux),
                       ["„V-3“ ließ sich nicht finden – 2 Vorhaben sind nicht lesbar; es kann darunter sein."])
        onlineOnly(["inbox"])
        XCTAssertEqual(pool.unreadItems(in: [nil]), TaskPool.UnreadItems(notLocalFolders: 1, service: .oneDrive))
    }

    func testBacklogMirrorNeverLeavesOutWhatCouldNotBeReadSilently() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let projects = tmp.appendingPathComponent("projekte")
        let dir = projects.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git/info"), withIntermediateDirectories: true)
        let entry = ProjectEntry(name: "demo")
        let one = try pool.createItem(project: "demo", title: "Eins")
        _ = try pool.createItem(project: "demo", title: "Zwei")
        let mirror = dir.appendingPathComponent(".relaybox/backlog.md")
        pool.syncBacklogFile(project: entry, projectsDir: projects.path)
        var text = try String(contentsOf: mirror, encoding: .utf8)
        XCTAssertTrue(text.contains("Eins") && text.contains("Zwei"))
        XCTAssertFalse(text.contains("Achtung"))
        onlineOnly(["\(one.id).json"])
        pool.syncBacklogFile(project: entry, projectsDir: projects.path)
        text = try String(contentsOf: mirror, encoding: .utf8)
        XCTAssertFalse(text.contains("Eins"))
        XCTAssertTrue(text.contains("*Achtung: 1 Vorhaben liegt nur online oder ist nicht lesbar und fehlt hier – das Backlog ist unvollständig.*"))
        // the whole folder: the mirror stays as it was
        onlineOnly(["tasks"])
        pool.syncBacklogFile(project: entry, projectsDir: projects.path)
        XCTAssertEqual(try String(contentsOf: mirror, encoding: .utf8), text)
        XCTAssertEqual(TaskPool.backlogGapLine(items: 2, features: 1),
                       "*Achtung: 2 Vorhaben und 1 Feature liegen nur online oder sind nicht lesbar und fehlen hier – das Backlog ist unvollständig.*\n")
        XCTAssertNil(TaskPool.backlogGapLine(items: 0, features: 0))
    }
}
