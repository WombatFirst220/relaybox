import Foundation
import XCTest
@testable import RelayboxCore

final class PoolAndSyncTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        PoolFile.lstatOverride = nil
        PoolFile.ubiquitousOverride = nil
        PoolFile.limitOverride = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: setup hints

    func testExamplePoolPathUsesTheFirstDetectedSyncFolder() throws {
        let home = tmp.appendingPathComponent("home").path
        try FileManager.default.createDirectory(atPath: home + "/Nextcloud", withIntermediateDirectories: true)
        let detected = PoolMigration.detectSyncFolders(home: home, environment: [:])
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: detected, home: home, style: .posix), "~/Nextcloud/Relaybox-Pool")
    }

    func testExamplePoolPathWithASpaceIsQuoted() throws {
        let home = tmp.appendingPathComponent("home").path
        try FileManager.default.createDirectory(atPath: home + "/Library/Mobile Documents/com~apple~CloudDocs",
                                                withIntermediateDirectories: true)
        let detected = PoolMigration.detectSyncFolders(home: home, environment: [:])
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: detected, home: home, style: .posix),
                       "\"~/Library/Mobile Documents/com~apple~CloudDocs/Relaybox-Pool\"")
        // a folder outside home keeps its full path
        let outside = PoolMigration.DetectedFolder(service: "Syncthing", path: "/mnt/sync")
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [outside], home: home, style: .posix), "/mnt/sync/Relaybox-Pool")
    }

    func testExamplePoolPathWithoutSyncFolderIsAPlaceholder() throws {
        let home = tmp.appendingPathComponent("home").path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        let detected = PoolMigration.detectSyncFolders(home: home, environment: [:])
        XCTAssertTrue(detected.isEmpty)
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: detected, home: home, style: .posix), "<dein Sync-Ordner>/Relaybox-Pool")
    }

    func testDetectSyncFoldersKeepsTwoFoldersOfOneServiceApart() throws {
        let home = tmp.appendingPathComponent("home").path
        for dir in ["kDrive", "OneDrive", "Library/CloudStorage/OneDrive-Firma"] {
            try FileManager.default.createDirectory(atPath: home + "/" + dir, withIntermediateDirectories: true)
        }
        let detected = PoolMigration.detectSyncFolders(home: home, environment: [:])
        XCTAssertEqual(detected.count, 3)
        let oneDrive = detected.filter { $0.service == "OneDrive" }
        XCTAssertEqual(oneDrive.count, 2)
        XCTAssertEqual(Set(oneDrive.map(\.path)).count, 2)
        XCTAssertEqual(detected.map { PoolMigration.displayName(of: $0, among: detected) },
                       ["OneDrive (OneDrive)", "kDrive", "OneDrive (OneDrive-Firma)"])
    }

    // Windows: symbolische Links brauchen dort Sonderrechte – ausgenommen.
    #if !os(Windows)
    func testDetectSyncFoldersListsALinkedFolderOnce() throws {
        let home = tmp.appendingPathComponent("home").path
        let target = home + "/Library/CloudStorage/OneDrive-Privat"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/OneDrive", withDestinationPath: target)
        let detected = PoolMigration.detectSyncFolders(home: home, environment: [:])
        XCTAssertEqual(detected.map(\.service), ["OneDrive"])
        XCTAssertEqual(PoolMigration.displayName(of: detected[0], among: detected), "OneDrive")
    }
    #endif

    // MARK: projects.conf

    func testProjectsConfReadsRelayboxAndOlderLayout() {
        let raw = """
        # comment
        WIMM         WIMM         git@github.com:example/wimm.git
        Fortbildo    fortbildo    https://github.com/example/fortbildo.git   local=Local.xcconfig
        Neu\thttps://github.com/example/neu.git\tSub Ordner/Neu
        Lokal\t-
        """
        let list = TaskPool.parseProjectsConf(raw)
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list[0], ProjectEntry(name: "WIMM", remote: "git@github.com:example/wimm.git", relativePath: nil))
        XCTAssertEqual(list[1], ProjectEntry(name: "Fortbildo", remote: "https://github.com/example/fortbildo.git", relativePath: "fortbildo"))
        XCTAssertEqual(list[2], ProjectEntry(name: "Neu", remote: "https://github.com/example/neu.git", relativePath: "Sub Ordner/Neu"))
        XCTAssertEqual(list[3], ProjectEntry(name: "Lokal", remote: "", relativePath: nil))
    }

    func testProjectsConfRoundTripKeepsFoldersWithSpaces() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let entries = [
            ProjectEntry(name: "A", remote: "git@github.com:x/a.git", relativePath: "Mein Ordner/A"),
            ProjectEntry(name: "B", remote: "", relativePath: nil)
        ]
        try pool.saveProjects(entries)
        XCTAssertEqual(pool.loadProjects(), entries)
    }

    // Windows: Dateirechte (posixPermissions 0) sperren dort nichts – ausgenommen.
    #if !os(Windows)
    func testUnreadableProjectsConfIsNeverOverwritten() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "A"), ProjectEntry(name: "B")])
        let conf = tmp.appendingPathComponent("projects.conf")
        let before = try Data(contentsOf: conf)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: conf.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: conf.path) }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: conf.path), "root reads files without rights")

        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "Neu"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("es wurde nichts geändert"), error.localizedDescription)
        }
        XCTAssertThrowsError(try pool.removeProject(named: "A"))
        XCTAssertNotNil(pool.projectsProblem())
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: conf.path)
        XCTAssertEqual(try Data(contentsOf: conf), before)
        XCTAssertNil(pool.projectsProblem())
    }
    #endif

    func testRemovingUnknownProjectWritesNothing() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation")])
        try pool.updateOrganization { $0.categories = [ProjectCategory(name: "K", projects: ["wetterstation"])] }
        let conf = tmp.appendingPathComponent("projects.conf")
        let org = tmp.appendingPathComponent("organize.json")
        let old = Date(timeIntervalSince1970: 1_000_000)
        for url in [conf, org] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }
        let confBytes = try Data(contentsOf: conf), orgBytes = try Data(contentsOf: org)

        XCTAssertFalse(try pool.removeProject(named: "gibtsnicht"))
        XCTAssertFalse(try pool.removeProject(named: "Wetterstation"))  // exact name only; the CLI resolves first
        for url in [conf, org] {
            let mtime = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            XCTAssertEqual(mtime, old, url.lastPathComponent)
        }
        XCTAssertEqual(try Data(contentsOf: conf), confBytes)
        XCTAssertEqual(try Data(contentsOf: org), orgBytes)
    }

    func testRemovedProjectKeepsItsBacklogForLaterReAdding() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation"), ProjectEntry(name: "andere")])
        try pool.updateOrganization { $0.categories = [ProjectCategory(name: "K", projects: ["wetterstation", "andere"])] }
        let item = try pool.createItem(project: "wetterstation", title: "Sensor tauschen")

        XCTAssertTrue(try pool.removeProject(named: "wetterstation"))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["andere"])
        XCTAssertEqual(pool.loadOrganization().categories, [ProjectCategory(name: "K", projects: ["andere"])])
        let tasks = tmp.appendingPathComponent("projects/wetterstation/tasks")
        let files = try FileManager.default.contentsOfDirectory(atPath: tasks.path).filter { $0.hasSuffix(".json") }
        XCTAssertFalse(files.isEmpty)

        try pool.addProject(ProjectEntry(name: "wetterstation"))
        XCTAssertEqual(pool.loadItems(project: "wetterstation").map(\.id), [item.id])
    }

    func testDeletedItemComesBackWithItsNotes() throws {
        // „Löschen“ in the app only sets isDiscarded; „Widerrufen“ clears it on the fresh file
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation")])
        let item = try pool.createItem(project: "wetterstation", title: "Sensor tauschen")
        try pool.update(id: item.id, project: "wetterstation") { $0.notes.append(ItemNote(machine: "m", text: "Teil bestellt")) }

        XCTAssertNotNil(try pool.update(id: item.id, project: "wetterstation") { $0.isDiscarded = true })
        XCTAssertEqual(pool.loadItems(project: "wetterstation").filter { !$0.isDiscarded }.count, 0)

        XCTAssertNotNil(try pool.update(id: item.id, project: "wetterstation") { $0.isDiscarded = false })
        let back = pool.loadItems(project: "wetterstation").filter { !$0.isDiscarded }
        XCTAssertEqual(back.map(\.id), [item.id])
        XCTAssertEqual(back.first?.notes.map(\.text), ["Teil bestellt"])
        XCTAssertEqual(back.first?.tag, item.tag)
    }

    func testProjectsConfWithInvalidTextIsNeverOverwritten() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let conf = tmp.appendingPathComponent("projects.conf")
        let bytes = Data([0x41, 0x09, 0x2D, 0x0A, 0xFF, 0xFE, 0x0A])  // "A\t-\n" + invalid UTF-8
        try bytes.write(to: conf)
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "Neu")))
        XCTAssertEqual(try Data(contentsOf: conf), bytes)
        XCTAssertEqual(pool.projectsProblem(), "Die Projektliste im Pool lässt sich gerade nicht lesen (kein lesbarer Text). Ist der Sync-Ordner fertig geladen?")
    }

    func testMissingProjectsConfIsAnEmptyList() throws {
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("neu").path, machineName: "m")
        XCTAssertEqual(try pool.readProjects(), [])
        XCTAssertNil(pool.projectsProblem())
        try pool.addProject(ProjectEntry(name: "Erstes"))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Erstes"])
    }

    func testPoolFolderExistsOnlyForAnExistingFolder() throws {
        let cfg = { RelayboxConfig(poolPath: $0, projectsDir: self.tmp.path, machineName: "m") }
        XCTAssertTrue(cfg(tmp.path).poolFolderExists)
        XCTAssertFalse(cfg(tmp.appendingPathComponent("fehlt").path).poolFolderExists)
        let file = tmp.appendingPathComponent("datei")
        try Data("x".utf8).write(to: file)
        XCTAssertFalse(cfg(file.path).poolFolderExists, "a file is no pool folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("fehlt").path), "asking creates nothing")
    }

    // MARK: Namen aus dem Pool als Pfadteile

    func testPoolPathAcceptsOnlyOnePathPart() {
        for good in ["Demo", "mein projekt", "a.b", "Spaß", "..x", "x.."] {
            XCTAssertTrue(PoolPath.isSafeComponent(good), good)
        }
        for bad in ["", ".", "..", "a/b", "../x", "a\\b", "a\u{0}b", "a\tb", "a\nb", "a\u{7F}b", "a\u{1B}b"] {
            XCTAssertFalse(PoolPath.isSafeComponent(bad), bad.debugDescription)
        }
    }

    func testProjectsConfDropsNamesThatLeaveThePool() {
        let parsed = TaskPool.parseProjectsConf("../x\t-\nok\t-\n..\t-\na\\b\t-\n")
        XCTAssertEqual(parsed.map(\.name), ["ok"])
        XCTAssertEqual(TaskPool.parseProjectsConf("../../outside/namensflucht\t-\n"), [])
    }

    func testAddingAProjectWithAnInvalidNameThrowsAndWritesNothing() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "../raus"))) { error in
            XCTAssertEqual(error.localizedDescription, "„../raus“ ist kein gültiger Name (keine Schrägstriche, kein „..“, keines der Zeichen < > : \" | ? *, kein Punkt oder Leerzeichen am Ende).")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("projects.conf").path))
    }

    func testItemWithAnIdThatLeavesThePoolIsNotLoaded() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let dir = try tasksDir("demo")
        try #"{"id":"../../raus","number":2,"title":"Flucht"}"#.write(to: dir.appendingPathComponent("a.json"), atomically: true, encoding: .utf8)
        try #"{"id":"gut","number":3,"title":"Bleibt"}"#.write(to: dir.appendingPathComponent("gut.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(pool.loadItems(project: "demo").map(\.id), ["gut"])
        XCTAssertNil(pool.findItem("V-2", in: pool.loadItems(project: "demo")))

        // writing with such an id throws, nothing lands outside
        XCTAssertThrowsError(try pool.saveItem(WorkItem(id: "../../raus", project: "demo", title: "x")))
        XCTAssertThrowsError(try pool.saveItem(WorkItem(id: "ok", project: "../draussen", title: "x")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("raus.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("draussen").path))
        // and a project name that leaves the pool is never read from
        XCTAssertEqual(pool.loadItems(project: "../demo/tasks/..").count, 0)
    }

    func testItemIsAlwaysKeptUnderTheProjectOfItsFolder() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let dir = try tasksDir("demo")
        let file = dir.appendingPathComponent("v7.json")
        try #"{"id":"v7","number":7,"project":"../../outside/pf","title":"Fremd","attachments":["ok.png","../../x.png"]}"#
            .write(to: file, atomically: true, encoding: .utf8)
        let item = try XCTUnwrap(pool.loadItems(project: "demo").first)
        XCTAssertEqual(item.project, "demo")
        XCTAssertEqual(item.attachments, ["ok.png"])

        try XCTUnwrap(try pool.update(id: item.id, project: "demo") { $0.stage = .done })
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(json["project"] as? String, "demo")
        XCTAssertEqual(json["stage"] as? String, "done")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.deletingLastPathComponent().appendingPathComponent("outside").path))

        // an inbox item never carries a project
        let inbox = tmp.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try #"{"id":"i1","number":1,"project":"demo","title":"Eingang"}"#.write(to: inbox.appendingPathComponent("i1.json"), atomically: true, encoding: .utf8)
        XCTAssertNil(try XCTUnwrap(pool.loadItems(project: nil).first).project)
    }

    func testFeaturesWithInvalidIdsAreSkippedAndKeepTheirFolderProject() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let dir = tmp.appendingPathComponent("projects/demo/features")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"id":"../f","number":1,"project":"demo","title":"Flucht","created":"2026-12-01T00:00:00Z","details":"","isDiscarded":false}"#
            .write(to: dir.appendingPathComponent("a.json"), atomically: true, encoding: .utf8)
        try #"{"id":"f2","number":2,"project":"../x","title":"Gut","created":"2026-12-01T00:00:00Z","details":"","isDiscarded":false}"#
            .write(to: dir.appendingPathComponent("f2.json"), atomically: true, encoding: .utf8)
        let features = pool.loadFeatures(project: "demo")
        XCTAssertEqual(features.map(\.id), ["f2"])
        XCTAssertEqual(features.first?.project, "demo")
        XCTAssertThrowsError(try pool.saveFeature(Feature(id: "../f", project: "demo", title: "x")))
        XCTAssertThrowsError(try pool.saveFeature(Feature(id: "f", project: "../demo", title: "x")))
    }

    func testAttachmentNamesThatLeaveTheFolderAreRefused() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let item = try pool.createItem(project: "demo", title: "Bild")
        XCTAssertThrowsError(try pool.saveAttachment(data: Data([1]), filename: "../a.png", to: item)) { error in
            XCTAssertEqual(error.localizedDescription, "„../a.png“ ist kein gültiger Name (keine Schrägstriche, kein „..“, keines der Zeichen < > : \" | ? *, kein Punkt oder Leerzeichen am Ende).")
        }
        XCTAssertNil(pool.attachmentURL(filename: "../a.png", of: item))
        XCTAssertNil(pool.attachmentURL(filename: "..", of: item))
        XCTAssertNotNil(pool.attachmentURL(filename: "a.png", of: item))
        XCTAssertEqual(pool.loadItems(project: "demo").first?.attachments, [])
        XCTAssertThrowsError(try pool.moveItem(id: item.id, from: "demo", to: "../raus"))
        XCTAssertEqual(pool.loadItems(project: "demo").count, 1)
    }

    func testOnlyImagesAndPDFsCountAsViewableAttachments() {
        for name in ["a.png", "X.PNG", "doc.pdf", "f.JPeG", "g.gif", "h.heic", "i.tiff", "j.webp", "screenshot-20261216-091500.png"] {
            XCTAssertTrue(TaskPool.isViewableAttachment(filename: name), name)
        }
        for name in ["x.command", "x.app", "x.terminal", "x.workflow", "x.sh", "png", "x.png.command", "x", ".png", ""] {
            XCTAssertFalse(TaskPool.isViewableAttachment(filename: name), name)
        }
    }

    func testArchiveRecordsWithInvalidNamesAreSkipped() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveArchiveRecord(ArchiveRecord(name: "Gut", remote: "-", slug: "o/gut", previousVisibility: "PRIVATE", machine: "m"))
        try pool.saveArchiveRecord(ArchiveRecord(name: "../raus", remote: "-", slug: "o/raus", previousVisibility: "PRIVATE", machine: "m"))
        XCTAssertEqual(pool.loadArchiveRecords().map(\.name), ["Gut"])
    }

    func testLegacyImportSkipsNamesThatLeaveThePool() throws {
        let old = tmp.appendingPathComponent("old")
        // names with `\` come from a POSIX pool; under Windows `\` separates folders, so no such name can exist there
        #if os(Windows)
        let backslashNames: [String] = []
        #else
        let backslashNames = ["projects/a\\b/tasks/t2", "projects/Demo/tasks/t\\3"]
        #endif
        for path in ["projects/Demo/tasks/t1"] + backslashNames {
            let dir = old.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "---\ntitle: T\n---\n".write(to: dir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        }
        try "Demo\t-\n../raus\t-\n".write(to: old.appendingPathComponent("projects.conf"), atomically: true, encoding: .utf8)
        let newPool = TaskPool(poolPath: tmp.appendingPathComponent("new").path, machineName: "m")
        let rep = try LegacyPoolImport.run(from: old.path, into: newPool)
        XCTAssertEqual(rep.projects, 1)
        XCTAssertEqual(rep.items, 1)
        XCTAssertEqual(Set(rep.skipped), Set(["../raus"] + (backslashNames.isEmpty ? [] : ["a\\b", "Demo/t\\3"])))
        XCTAssertEqual(newPool.loadProjects().map(\.name), ["Demo"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("raus").path))
    }

    // MARK: Vorhaben, die sich nicht (ganz) lesen lassen

    private func tasksDir(_ project: String) throws -> URL {
        let dir = tmp.appendingPathComponent("projects/\(project)/tasks")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testItemWithUnknownStageAndMissingFieldsIsStillRead() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let dir = try tasksDir("demo")
        let file = dir.appendingPathComponent("abc.json")
        try #"{"id":"abc","number":2,"project":"demo","title":"Aus neuerer Fassung","stage":"review","zukunft":1,"criteria":[{"text":"gut","checked":true},{"kaputt":1},{"text":"auch gut"}],"notes":[{"text":"Notiz"}]}"#
            .write(to: file, atomically: true, encoding: .utf8)
        let fileDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: fileDate], ofItemAtPath: file.path)

        let scan = pool.scanItems(project: "demo")
        XCTAssertEqual(scan.unreadable, [])
        let item = try XCTUnwrap(scan.items.first)
        XCTAssertEqual(item.tag, "V-2")
        XCTAssertEqual(item.stage, .build, "an unknown stage becomes Bauen")
        XCTAssertEqual(item.details, "")
        XCTAssertFalse(item.isDiscarded)
        XCTAssertEqual(item.criteria.map(\.text), ["gut", "auch gut"], "one broken criterion doesn't take the others along")
        XCTAssertEqual(item.criteria.first?.checked, true)
        XCTAssertEqual(item.notes.map(\.text), ["Notiz"])
        XCTAssertEqual(item.notes.first?.machine, "")
        XCTAssertEqual(item.created.timeIntervalSince1970, fileDate.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(pool.nextNumber(in: "demo"), 3)

        // saving writes every field
        try pool.saveItem(item)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        for key in ["id", "number", "project", "title", "details", "stage", "isBug", "criteria", "notes", "attachments", "created", "updated", "isDiscarded"] {
            XCTAssertNotNil(json[key], key)
        }
        XCTAssertEqual(json["stage"] as? String, "build")
    }

    func testUnreadableItemFilesAreCountedAndTheirNumbersKept() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let dir = try tasksDir("demo")
        try pool.createItem(project: "demo", title: "Eins")
        try Data(#"{"id":"kaputt","number": 7,"title":"halb"#.utf8).write(to: dir.appendingPathComponent("kaputt.json"))
        try Data().write(to: dir.appendingPathComponent("leer.json"))

        let scan = pool.scanItems(project: "demo")
        XCTAssertEqual(scan.items.map(\.title), ["Eins"])
        XCTAssertEqual(scan.unreadable.sorted(), ["kaputt.json", "leer.json"])
        XCTAssertEqual(scan.looseNumbers, [7])

        // an unreadable file without a number that can be made out (here: empty, as a placeholder read past its sync
        // service looks) blocks new numbers until it is readable or gone – its number is unknown
        XCTAssertThrowsError(try pool.createItem(project: "demo", title: "Neu")) { error in
            guard case TaskPool.PoolError.unreadable("leer.json", _) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(pool.loadItems(project: "demo").count, 1)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("leer.json"))

        let next = try pool.createItem(project: "demo", title: "Neu")
        XCTAssertEqual(next.tag, "V-8", "the number of an unreadable item isn't given away again")
        XCTAssertEqual(pool.loadItems(project: "demo").count, 2)
    }

    func testEscapedNumberInTextIsNotTakenForTheItemNumber() {
        let data = Data(#"{"title":"Text mit \"number\": 99","number":4"#.utf8)
        XCTAssertEqual(TaskPool.looseNumber(in: data), 4)
        XCTAssertNil(TaskPool.looseNumber(in: Data("kein json".utf8)))
    }

    // Windows: POSIX-Pfade im Stil des eigenen Systems – ausgenommen; den Windows-Stil prüfen PathRulesTests.
    #if !os(Windows)
    func testPortablePathIsRelativeToProjectsFolderOrHome() {
        let home = RelayboxPaths.home
        let dev = home + "/Developer"
        XCTAssertNil(ProjectEntry.portablePath(for: dev + "/App", name: "App", projectsDir: dev))
        XCTAssertEqual(ProjectEntry.portablePath(for: dev + "/Kunde/App", name: "App", projectsDir: dev), "Kunde/App")
        XCTAssertEqual(ProjectEntry.portablePath(for: home + "/Code/App", name: "App", projectsDir: dev), "~/Code/App")
        XCTAssertEqual(ProjectEntry.portablePath(for: "/opt/src/App", name: "App", projectsDir: dev), "/opt/src/App")
        XCTAssertEqual(ProjectEntry(name: "App", relativePath: "Kunde/App").localPath(projectsDir: dev), dev + "/Kunde/App")
    }

    /// An existing projects or home folder and a project folder that doesn't exist yet match also when one is written
    /// through a link: Foundation's `standardizedFileURL` dropped `/private` (macOS) only for the existing one.
    func testPortablePathMatchesThroughLinksAndPrivate() throws {
        let real = tmp.appendingPathComponent("echt")
        let link = tmp.appendingPathComponent("verweis")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Developer"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let dev = real.path + "/Developer"
        // the project folder written through the link, the projects folder as it really is – and the other way round
        XCTAssertNil(ProjectEntry.portablePath(for: link.path + "/Developer/App", name: "App", projectsDir: dev))
        XCTAssertEqual(ProjectEntry.portablePath(for: dev + "/Kunde/App", name: "App", projectsDir: link.path + "/Developer"),
                       "Kunde/App")
        XCTAssertEqual(ProjectEntry.portablePath(for: link.path + "/Code/App", name: "App", projectsDir: "/nirgends",
                                                 home: real.path), "~/Code/App")
        // as written: `.`, `..` and double separators go, a path outside stays absolute
        XCTAssertEqual(ProjectEntry.portablePath(for: dev + "/./x/../Kunde//App/", name: "App", projectsDir: dev), "Kunde/App")
        XCTAssertEqual(ProjectEntry.portablePath(for: "/opt//src/./App/", name: "App", projectsDir: dev), "/opt/src/App")
        #if os(macOS)
        // `/tmp` and `/var` are links into `/private`: the existing folder with, the new one without – and the other way
        let base = real.resolvingSymlinksInPath().path
        guard base.hasPrefix("/private/") else { return }
        let short = String(base.dropFirst("/private".count))
        XCTAssertNil(ProjectEntry.portablePath(for: short + "/Developer/App", name: "App", projectsDir: base + "/Developer"))
        XCTAssertNil(ProjectEntry.portablePath(for: base + "/Developer/App", name: "App", projectsDir: short + "/Developer"))
        XCTAssertEqual(ProjectEntry.portablePath(for: base + "/Code/App", name: "App", projectsDir: "/nirgends", home: short),
                       "~/Code/App")
        #endif
    }
    #endif

    // MARK: organize.json

    func testOrganizationToleratesForeignKeysAndKeepsThem() throws {
        let url = tmp.appendingPathComponent("organize.json")
        try #"{"categories":[{"name":"HomeLab","projects":["A"]}],"pipelines":{"A":{"x":1}},"defaultDrive":"claude"}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        var org = pool.loadOrganization()
        XCTAssertEqual(org.categories.map(\.name), ["HomeLab"])
        XCTAssertEqual(org.cli, CLIDriveConfig())

        org.cli.design = .agy
        try pool.saveOrganization(org)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertNotNil(json?["pipelines"], "unknown keys must survive a save")
        XCTAssertEqual(json?["defaultDrive"] as? String, "claude")
        XCTAssertEqual(pool.loadOrganization().cli.design, .agy)
    }

    private func organizeJSON() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: tmp.appendingPathComponent("organize.json"))) as? [String: Any] ?? [:]
    }

    func testUnknownDriveValueOnlyResetsItsOwnFieldAndSurvivesSaving() throws {
        let url = tmp.appendingPathComponent("organize.json")
        try #"{"categories":[{"name":"K","projects":["A"]}],"cli":{"develop":"claude","plan":"claude","review":"gemini3","design":"agy","autoMergeAfterGreenReview":true}}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let cli = pool.loadOrganization().cli
        XCTAssertTrue(cli.autoMergeAfterGreenReview)
        XCTAssertEqual(cli.design, .agy)
        XCTAssertEqual(cli.review, .codex, "unknown reviewer: that one field falls back to the default")

        try pool.updateOrganization { $0.cli.plan = .codex }
        let raw = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(raw["review"] as? String, "gemini3", "a value this version doesn't know stays in the file")
        XCTAssertEqual(raw["autoMergeAfterGreenReview"] as? Bool, true)
        XCTAssertEqual(raw["plan"] as? String, "codex")
        XCTAssertEqual(raw["design"] as? String, "agy")
        XCTAssertNotNil(try organizeJSON()["categories"] as? [[String: Any]])
        XCTAssertEqual(pool.loadOrganization().categories, [ProjectCategory(name: "K", projects: ["A"])])

        // setting exactly that role replaces the unknown value
        try pool.updateOrganization { $0.cli.review = .agy }
        XCTAssertEqual((try organizeJSON()["cli"] as? [String: Any])?["review"] as? String, "agy")
    }

    /// `"design": "claude-design"` is read; plain „claude“ is no design AI and reads as Codex – and stays in the file
    /// until the design role itself is set anew.
    func testDesignDriveInOrganizeJSON() throws {
        let url = tmp.appendingPathComponent("organize.json")
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try #"{"cli":{"develop":"claude","review":"codex","design":"claude-design"}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(pool.loadOrganization().cli.design, .claudeDesign)

        try #"{"cli":{"develop":"claude","review":"codex","design":"claude"}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(pool.loadOrganization().cli.design, .codex)
        try pool.updateOrganization { $0.cli.plan = .agy }
        var raw = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(raw["design"] as? String, "claude", "a value of another role stays as it was")
        XCTAssertEqual(raw["plan"] as? String, "agy")

        try #"{"cli":{"develop":"claude","review":"codex","design":"figma-ki"}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(pool.loadOrganization().cli.design, .codex)
        try pool.updateOrganization { $0.cli.review = .agy }
        raw = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(raw["design"] as? String, "figma-ki", "an unknown design AI stays while another role is written")

        try pool.updateOrganization { $0.cli.design = .claudeDesign }
        raw = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(raw["design"] as? String, "claude-design")
        XCTAssertEqual(pool.loadOrganization().cli.design, .claudeDesign)
    }

    /// An organize.json from before the setting existed: the reviewer may run commands, the other values stay; the
    /// switch is written as its own key only when it changes.
    func testReviewMayRunCommandsDefaultsToOnAndKeepsTheRest() throws {
        let url = tmp.appendingPathComponent("organize.json")
        try #"{"cli":{"develop":"codex","plan":"agy","review":"claude","design":"agy","autoMergeAfterGreenReview":true}}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let cli = pool.loadOrganization().cli
        XCTAssertTrue(cli.reviewMayRunCommands)
        XCTAssertEqual(cli.develop, .codex)
        XCTAssertEqual(cli.plan, .agy)
        XCTAssertEqual(cli.review, .claude)
        XCTAssertEqual(cli.design, .agy)
        XCTAssertTrue(cli.autoMergeAfterGreenReview)

        try pool.updateOrganization { $0.cli.plan = .claude }
        XCTAssertNil((try organizeJSON()["cli"] as? [String: Any])?["reviewMayRunCommands"])

        try pool.updateOrganization { $0.cli.reviewMayRunCommands = false }
        let raw = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(raw["reviewMayRunCommands"] as? Bool, false)
        XCTAssertEqual(raw["review"] as? String, "claude")
        XCTAssertFalse(pool.loadOrganization().cli.reviewMayRunCommands)
        XCTAssertEqual(pool.loadOrganization().cli.develop, .codex)

        // a value of the wrong type only resets this one field
        try #"{"cli":{"develop":"codex","reviewMayRunCommands":"vielleicht"}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(pool.loadOrganization().cli.reviewMayRunCommands)
        XCTAssertEqual(pool.loadOrganization().cli.develop, .codex)
    }

    func testChangingTheBuilderKeepsTheCrossReviewRule() throws {
        let url = tmp.appendingPathComponent("organize.json")
        try #"{"cli":{"develop":"claude","review":"gemini3"}}"#.write(to: url, atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.updateOrganization { $0.cli.develop = .codex }
        let cli = pool.loadOrganization().cli
        XCTAssertEqual(cli.develop, .codex)
        XCTAssertTrue(DriveRules.canReview(reviewer: cli.review, developedWith: cli.develop), "reviewer \(cli.review) for codex")
        XCTAssertEqual((try organizeJSON()["cli"] as? [String: Any])?["develop"] as? String, "codex")
    }

    func testUnreadableOrganizeJSONIsNeverOverwritten() throws {
        let url = tmp.appendingPathComponent("organize.json")
        let cut = Data(#"{"categories":[{"name":"K","projects":["A","#.utf8)
        try cut.write(to: url)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        XCTAssertThrowsError(try pool.updateOrganization { $0.cli.plan = .codex }) { error in
            XCTAssertTrue(error.localizedDescription.contains("organize.json"), error.localizedDescription)
        }
        XCTAssertThrowsError(try pool.saveOrganization(Organization()))
        try pool.saveProjects([ProjectEntry(name: "A")])
        XCTAssertThrowsError(try pool.removeProject(named: "A"))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["A"], "nothing changes when one of the two files can't be read")
        XCTAssertEqual(try Data(contentsOf: url), cut)
    }

    func testChangeOnStaleStateKeepsWhatAnotherMachineStored() throws {
        let a = TaskPool(poolPath: tmp.path, machineName: "a")
        let b = TaskPool(poolPath: tmp.path, machineName: "b")
        try a.updateOrganization { $0.categories = [ProjectCategory(name: "A-Kat")] }
        let loadedByA = a.loadOrganization()
        try b.updateOrganization { $0.categories.append(ProjectCategory(name: "B-Kat", projects: ["P"])) }
        try a.updateOrganization { $0.cli.plan = .codex }
        let org = a.loadOrganization()
        XCTAssertEqual(org.categories.map(\.name), ["A-Kat", "B-Kat"], "the category B added after A loaded is still there")
        XCTAssertEqual(org.cli.plan, .codex)
        XCTAssertEqual(loadedByA.categories.map(\.name), ["A-Kat"])
    }

    // MARK: models and AIs per role and project (organize.json › modelle, modelleJeProjekt, kiJeProjekt)

    private func organizeBytes() throws -> Data { try Data(contentsOf: tmp.appendingPathComponent("organize.json")) }

    /// One key of organize.json as canonical bytes (sorted keys), to compare it before and after a change.
    private func canonical(_ value: Any?) throws -> Data {
        guard let value else { return Data("null".utf8) }
        return try JSONSerialization.data(withJSONObject: ["v": value], options: [.sortedKeys])
    }

    private func writeOrganize(_ json: String) throws -> TaskPool {
        try json.write(to: tmp.appendingPathComponent("organize.json"), atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.updateOrganization { $0.categories.append(ProjectCategory(name: "K")) }  // the file as Relaybox writes it
        return pool
    }

    func testSetModelWritesOnlyItsEntryAndKeepsUnknownKeys() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"},"modelle":{"bauen":{"neue-ki":"x"},"zaubern":{"claude":"y"}},"fremd":1}"#)
        let before = try organizeJSON()
        try pool.setModel("opus", role: .bauen, drive: "claude", project: nil)
        var after = try organizeJSON()
        let models = try XCTUnwrap(after["modelle"] as? [String: Any])
        XCTAssertEqual((models["bauen"] as? [String: Any])?["claude"] as? String, "opus")
        XCTAssertEqual((models["bauen"] as? [String: Any])?["neue-ki"] as? String, "x", "an unknown AI stays")
        XCTAssertEqual((models["zaubern"] as? [String: Any])?["claude"] as? String, "y", "an unknown role stays")
        after["modelle"] = nil
        var rest = before
        rest["modelle"] = nil
        XCTAssertEqual(try canonical(after), try canonical(rest), "everything but this key stays as it was")
        XCTAssertEqual(pool.loadOrganization().models.global[.bauen]?["claude"], "opus")

        try pool.setModel("sonnet", role: .bauen, drive: "claude", project: "wetterstation")
        try pool.setModel("", role: .planen, drive: "claude", project: "wetterstation")
        let org = pool.loadOrganization()
        XCTAssertEqual(org.models.perProject["wetterstation"]?[.bauen]?["claude"], "sonnet")
        XCTAssertEqual(org.models.perProject["wetterstation"]?[.planen]?["claude"], "")
        XCTAssertEqual(ModelChoice.resolve(role: .planen, drive: "claude", project: "wetterstation", explicit: nil,
                                           settings: org.models).source, .project)

        // nil removes the entry and the levels that become empty
        try pool.setModel(nil, role: .bauen, drive: "claude", project: "wetterstation")
        try pool.setModel(nil, role: .planen, drive: "claude", project: "wetterstation")
        XCTAssertNil(try organizeJSON()["modelleJeProjekt"])
        try pool.setModel(nil, role: .bauen, drive: "claude", project: nil)
        XCTAssertEqual(try canonical(try organizeJSON()["modelle"]), try canonical(before["modelle"]))
    }

    func testSetModelRefusesWrongNamesAndWritesNothing() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude"}}"#)
        let bytes = try organizeBytes()
        func assertInvalidModel(_ block: () throws -> Void, line: UInt = #line) {
            XCTAssertThrowsError(try block(), line: line) { error in
                guard case TaskPool.PoolError.invalidModel = error else { return XCTFail("\(error)", line: line) }
            }
        }
        assertInvalidModel { try pool.setModel("", role: .bauen, drive: "claude", project: nil) }
        assertInvalidModel { try pool.setModel("--dangerously-skip-permissions", role: .bauen, drive: "claude", project: nil) }
        assertInvalidModel { try pool.setModel("a b", role: .bauen, drive: "claude", project: "wetterstation") }
        XCTAssertThrowsError(try pool.setModel("opus", role: .bauen, drive: "claude", project: "../x"))
        XCTAssertThrowsError(try pool.setModel("opus", role: .bauen, drive: "gemini3", project: nil))
        XCTAssertEqual(try organizeBytes(), bytes)
        XCTAssertEqual(
            (TaskPool.PoolError.invalidModel(ModelName.problem("a b") ?? "")).localizedDescription, ModelName.problem("a b"))
    }

    func testSetProjectDriveWritesOnlyItsEntry() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","plan":"claude","review":"agy","design":"codex"},"kiJeProjekt":{"wetterstation":{"zaubern":"x","planen":7},"andere":{"bauen":"neue-ki"}}}"#)
        let cliBefore = try canonical(try organizeJSON()["cli"])
        XCTAssertNil(try pool.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: DriveKind.allCases),
                     "agy may review codex's work: the reviewer stays")
        let json = try organizeJSON()
        XCTAssertEqual(try canonical(json["cli"]), cliBefore, "cli stays byte for byte")
        let entries = try XCTUnwrap((json["kiJeProjekt"] as? [String: Any])?["wetterstation"] as? [String: Any])
        XCTAssertEqual(entries["bauen"] as? String, "codex")
        XCTAssertEqual(entries["zaubern"] as? String, "x", "an unknown role word stays")
        XCTAssertEqual(entries["planen"] as? Int, 7, "a foreign value stays")
        XCTAssertNil(entries["pruefen"])
        XCTAssertEqual(((json["kiJeProjekt"] as? [String: Any])?["andere"] as? [String: Any])?["bauen"] as? String, "neue-ki")

        let drives = pool.drives(project: "wetterstation")
        XCTAssertEqual(drives.config.develop, .codex)
        XCTAssertEqual(drives.sources[.bauen], .project)
        XCTAssertEqual(pool.drives(project: "rezeptbuch").config.develop, .claude)
        XCTAssertEqual(pool.drives(project: nil).config, pool.loadOrganization().cli)
        XCTAssertNotNil(pool.drives(project: "andere").problem(.bauen))

        // an alias is stored as the short name; design takes claude-design
        _ = try pool.setProjectDrive("gemini", role: .planen, project: "wetterstation", installed: [])
        _ = try pool.setProjectDrive("claude-design", role: .design, project: "wetterstation", installed: [])
        let after = try XCTUnwrap((try organizeJSON()["kiJeProjekt"] as? [String: Any])?["wetterstation"] as? [String: Any])
        XCTAssertEqual(after["planen"] as? String, "agy")
        XCTAssertEqual(after["design"] as? String, "claude-design")
        XCTAssertEqual(try canonical(try organizeJSON()["cli"]), cliBefore)
    }

    func testSettingTheProjectBuilderSwitchesTheProjectReviewerToo() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"}}"#)
        let cliBefore = try canonical(try organizeJSON()["cli"])
        let reviewer = try pool.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: [.claude, .codex])
        XCTAssertEqual(reviewer, .claude, "the first allowed reviewer that is installed")
        let entries = try XCTUnwrap((try organizeJSON()["kiJeProjekt"] as? [String: Any])?["wetterstation"] as? [String: Any])
        XCTAssertEqual(entries["bauen"] as? String, "codex")
        XCTAssertEqual(entries["pruefen"] as? String, "claude")
        XCTAssertEqual(try canonical(try organizeJSON()["cli"]), cliBefore, "all projects keep their AIs")
        let drives = pool.drives(project: "wetterstation")
        XCTAssertEqual(drives.config.review, .claude)
        XCTAssertEqual(drives.sources[.pruefen], .project)
        XCTAssertEqual(pool.drives(project: "andere").config.review, .codex)
    }

    func testUndoingTheProjectBuilderTakesTheSpareReviewerAlong() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"}}"#)
        XCTAssertEqual(try pool.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: [.claude, .codex]), .claude)
        // back to the builder for all projects: the reviewer Relaybox entered would now be switched anyway
        XCTAssertNil(try pool.setProjectDrive(nil, role: .bauen, project: "wetterstation", installed: [.claude, .codex]))
        XCTAssertNil(try organizeJSON()["kiJeProjekt"], "nothing of the project is left")
        XCTAssertFalse(pool.loadOrganization().hasOwnDrivesOrModels("wetterstation"))
        XCTAssertEqual(pool.drives(project: "wetterstation").sources[.pruefen], .global)

        // a reviewer equal to the one for all projects goes too; another planned role stays
        _ = try pool.setProjectDrive("agy", role: .bauen, project: "wetterstation", installed: [])
        _ = try pool.setProjectDrive("codex", role: .pruefen, project: "wetterstation", installed: [])
        _ = try pool.setProjectDrive("agy", role: .planen, project: "wetterstation", installed: [])
        _ = try pool.setProjectDrive(nil, role: .bauen, project: "wetterstation", installed: [])
        XCTAssertEqual(pool.loadOrganization().drives.perProject["wetterstation"], [.planen: "agy"])

        // a reviewer of its own that still deviates stays
        let pool2 = try writeOrganize(#"{"cli":{"develop":"codex","review":"agy"},"kiJeProjekt":{"wetterstation":{"bauen":"agy","pruefen":"claude"}}}"#)
        _ = try pool2.setProjectDrive(nil, role: .bauen, project: "wetterstation", installed: [])
        XCTAssertEqual(pool2.loadOrganization().drives.perProject["wetterstation"], [.pruefen: "claude"])
    }

    func testAReviewerOfTheProjectBuildersVendorIsRefused() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"},"kiJeProjekt":{"wetterstation":{"bauen":"codex","pruefen":"claude"}}}"#)
        let bytes = try organizeBytes()
        XCTAssertThrowsError(try pool.setProjectDrive("codex", role: .pruefen, project: "wetterstation", installed: [])) { error in
            guard case TaskPool.PoolError.invalidDrive(let sentence) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(sentence, "Prüfen muss in wetterstation eine KI eines anderen Herstellers sein als Bauen (dort: ChatGPT (Codex)).")
        }
        XCTAssertThrowsError(try pool.setProjectDrive("copilot", role: .pruefen, project: "wetterstation", installed: []))
        XCTAssertThrowsError(try pool.setProjectDrive("claude", role: .design, project: "wetterstation", installed: []))
        XCTAssertThrowsError(try pool.setProjectDrive("neue-ki", role: .bauen, project: "wetterstation", installed: []))
        XCTAssertThrowsError(try pool.setProjectDrive("codex", role: .bauen, project: "a/b", installed: []))
        XCTAssertEqual(try organizeBytes(), bytes, "nothing was written")
    }

    func testSettingTheDocumentRoleWritesOnlyDocument() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex","zukunft":"x"}}"#)
        try pool.updateOrganization { $0.cli.document = .agy }
        var cli = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertEqual(cli["document"] as? String, "agy")
        XCTAssertEqual(cli["zukunft"] as? String, "x", "an unknown key stays")
        XCTAssertEqual(pool.loadOrganization().cli.effectiveDocument, .agy)
        // a change of another role doesn't touch document; nil removes the key (the builder documents)
        try pool.updateOrganization { $0.cli.plan = .codex }
        XCTAssertEqual((try organizeJSON()["cli"] as? [String: Any])?["document"] as? String, "agy")
        try pool.updateOrganization { $0.cli.document = nil }
        cli = try XCTUnwrap(try organizeJSON()["cli"] as? [String: Any])
        XCTAssertNil(cli["document"])
        XCTAssertEqual(pool.loadOrganization().cli.effectiveDocument, .claude)
    }

    func testDocumentRoleInAProjectIsSetAndChecked() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex","document":"claude"},"kiJeProjekt":{"wetterstation":{"bauen":"codex"}}}"#)
        let bytes = try organizeBytes()
        XCTAssertThrowsError(try pool.setProjectDrive("copilot", role: .doku, project: "wetterstation", installed: [])) { error in
            guard case TaskPool.PoolError.invalidDrive(let sentence) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(sentence, DriveRules.documentProblem(.copilot))
        }
        XCTAssertEqual(try organizeBytes(), bytes, "nothing was written")
        _ = try pool.setProjectDrive("BAU-KI", role: .doku, project: "wetterstation", installed: [])
        var entries = try XCTUnwrap((try organizeJSON()["kiJeProjekt"] as? [String: Any])?["wetterstation"] as? [String: Any])
        XCTAssertEqual(entries["doku"] as? String, "bau-ki")
        XCTAssertEqual(pool.drives(project: "wetterstation").config.effectiveDocument, .codex)
        XCTAssertEqual(pool.drives(project: "wetterstation").sources[.doku], .buildDrive)
        _ = try pool.setProjectDrive("gemini", role: .doku, project: "wetterstation", installed: [])
        entries = try XCTUnwrap((try organizeJSON()["kiJeProjekt"] as? [String: Any])?["wetterstation"] as? [String: Any])
        XCTAssertEqual(entries["doku"] as? String, "agy")
        XCTAssertEqual(pool.drives(project: "wetterstation").config.effectiveDocument, .agy)
        XCTAssertEqual(pool.drives(project: "andere").config.effectiveDocument, .claude)
        // bau-ki is a word of the documenting role only
        XCTAssertThrowsError(try pool.setProjectDrive("bau-ki", role: .pruefen, project: "wetterstation", installed: []))
    }

    func testRemovingAProjectDriveDropsTheEmptyLevel() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"},"kiJeProjekt":{"wetterstation":{"planen":"agy"}}}"#)
        XCTAssertNil(try pool.setProjectDrive(nil, role: .planen, project: "wetterstation", installed: []))
        XCTAssertNil(try organizeJSON()["kiJeProjekt"])
        XCTAssertEqual(pool.drives(project: "wetterstation").config, pool.loadOrganization().cli)
        // removing what isn't there writes nothing
        let bytes = try organizeBytes()
        _ = try pool.setProjectDrive(nil, role: .bauen, project: "wetterstation", installed: [])
        XCTAssertEqual(try organizeBytes(), bytes)
    }

    /// `saveOrganization` and `updateOrganization` – of this version and of 1.0.1, which only knew `categories` and
    /// `cli` – keep the three keys exactly as they are.
    func testSavingTheOrganizationKeepsModelsAndProjectDrives() throws {
        let three = #"{"modelle":{"bauen":{"claude":"opus"},"neu":{"x":"y"}},"modelleJeProjekt":{"w":{"planen":{"claude":""}}},"kiJeProjekt":{"w":{"bauen":"codex","doku":"bau-ki"}}}"#
        let pool = try writeOrganize(three)
        let keys = ["modelle", "modelleJeProjekt", "kiJeProjekt"]
        let before = try keys.map { try canonical(try organizeJSON()[$0]) }
        func assertKept(_ step: String) throws {
            XCTAssertEqual(try keys.map { try canonical(try organizeJSON()[$0]) }, before, step)
        }
        var org = pool.loadOrganization()
        XCTAssertEqual(org.drives.perProject["w"]?[.bauen], "codex")
        org.cli.plan = .agy
        org.models = ModelSettings()
        org.drives = DriveSettings()
        try pool.saveOrganization(org)
        try assertKept("saveOrganization")
        try pool.updateOrganization { $0.cli.review = .agy; $0.models = ModelSettings(); $0.drives = DriveSettings() }
        try assertKept("updateOrganization")

        // what 1.0.1 does: encode its own two keys and lay them over the raw file
        struct OldOrganization: Encodable { var categories: [ProjectCategory]; var cli: CLIDriveConfig }
        var raw = try organizeJSON()
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OldOrganization(categories: [], cli: CLIDriveConfig())))
        for (k, v) in (old as? [String: Any]) ?? [:] { raw[k] = v }
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
            .write(to: tmp.appendingPathComponent("organize.json"))
        try assertKept("a 1.0.1 writing categories and cli")
    }

    func testRemovingAProjectRemovesItsModelsAndDrives() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation"), ProjectEntry(name: "andere")])
        try pool.setModel("sonnet", role: .bauen, drive: "claude", project: "wetterstation")
        try pool.setModel("opus", role: .bauen, drive: "claude", project: "andere")
        _ = try pool.setProjectDrive("agy", role: .planen, project: "wetterstation", installed: [])
        XCTAssertTrue(try pool.removeProject(named: "wetterstation"))
        let json = try organizeJSON()
        XCTAssertNil((json["modelleJeProjekt"] as? [String: Any])?["wetterstation"])
        XCTAssertNotNil((json["modelleJeProjekt"] as? [String: Any])?["andere"])
        XCTAssertNil(json["kiJeProjekt"])
    }

    func testRemovingAProjectKeepingItsSettingsLeavesThemAndTheListEntryGoes() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation")])
        try pool.setModel("sonnet", role: .bauen, drive: "claude", project: "wetterstation")
        _ = try pool.setProjectDrive("agy", role: .planen, project: "wetterstation", installed: [])
        XCTAssertTrue(try pool.removeProject(named: "wetterstation", keepSettings: true))
        XCTAssertTrue(pool.loadProjects().isEmpty)
        XCTAssertTrue(pool.loadOrganization().hasOwnDrivesOrModels("wetterstation"))
    }

    func testResettingAProjectRemovesOnlyItsEntries() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"},"modelle":{"bauen":{"claude":"opus"}},"modelleJeProjekt":{"wetterstation":{"bauen":{"codex":"x"},"zaubern":{"a":"b"}},"andere":{"planen":{"claude":""}}},"kiJeProjekt":{"wetterstation":{"bauen":"codex","neu":"y"}}}"#)
        let before = try organizeJSON()
        XCTAssertTrue(pool.loadOrganization().hasOwnDrivesOrModels("wetterstation"))
        XCTAssertTrue(pool.loadOrganization().hasOwnDrivesOrModels("andere"))
        XCTAssertFalse(pool.loadOrganization().hasOwnDrivesOrModels("rezeptbuch"))
        try pool.resetProjectSettings(project: "wetterstation")
        let json = try organizeJSON()
        XCTAssertNil((json["modelleJeProjekt"] as? [String: Any])?["wetterstation"], "also entries this version doesn't know")
        XCTAssertNotNil((json["modelleJeProjekt"] as? [String: Any])?["andere"])
        XCTAssertNil(json["kiJeProjekt"], "the empty level goes")
        XCTAssertEqual(try canonical(json["cli"]), try canonical(before["cli"]))
        XCTAssertEqual(try canonical(json["modelle"]), try canonical(before["modelle"]))
        XCTAssertFalse(pool.loadOrganization().hasOwnDrivesOrModels("wetterstation"))
        // nothing entered: nothing is written
        let bytes = try organizeBytes()
        try pool.resetProjectSettings(project: "rezeptbuch")
        XCTAssertEqual(try organizeBytes(), bytes)
    }

    func testOnlineOnlyOrganizeJSONIsNeverWrittenForModelsOrDrives() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"}}"#)
        let bytes = try organizeBytes()
        PoolFile.presenceOverride = { $0.lastPathComponent == "organize.json" ? .onlineOnly(.oneDrive) : nil }
        XCTAssertThrowsError(try pool.setModel("opus", role: .bauen, drive: "claude", project: nil))
        XCTAssertThrowsError(try pool.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: []))
        XCTAssertThrowsError(try pool.resetProjectSettings(project: "wetterstation"))
        PoolFile.presenceOverride = nil
        XCTAssertEqual(try organizeBytes(), bytes)
    }

    // MARK: backlog per project (organize.json › backlogs, RF-16)

    func testBacklogSettingRoundTripWritesOnlyItsEntry() throws {
        let pool = try writeOrganize(#"{"cli":{"develop":"claude","review":"codex"},"kiJeProjekt":{"w":{"bauen":"codex"}},"fremd":{"a":1}}"#)
        let before = try organizeJSON()
        XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private, "no entry: private")
        try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        try pool.setBacklogSetting(BacklogSetting(isShared: true, branch: "team/backlog"), for: "rezeptbuch")
        var json = try organizeJSON()
        let backlogs = try XCTUnwrap(json["backlogs"] as? [String: Any])
        XCTAssertEqual(backlogs["wetterstation"] as? [String: String], ["art": "gemeinsam", "zweig": "relaybox/backlog"])
        XCTAssertEqual(backlogs["rezeptbuch"] as? [String: String], ["art": "gemeinsam", "zweig": "team/backlog"])
        for key in ["cli", "kiJeProjekt", "fremd", "categories"] {
            XCTAssertEqual(try canonical(json[key]), try canonical(before[key]), key)
        }
        XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), BacklogSetting(isShared: true, branch: "relaybox/backlog"))
        XCTAssertEqual(pool.loadOrganization().backlogSetting(of: "rezeptbuch").branch, "team/backlog")
        XCTAssertEqual(pool.loadOrganization().backlogs.count, 2)
        // the same again writes nothing
        let bytes = try organizeBytes()
        try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        XCTAssertEqual(try organizeBytes(), bytes)
        // private removes the entry, the empty level goes
        try pool.setBacklogSetting(.private, for: "wetterstation")
        try pool.setBacklogSetting(.private, for: "rezeptbuch")
        json = try organizeJSON()
        XCTAssertNil(json["backlogs"])
        XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private)
        // a name that can't be a branch or a project: nothing written
        XCTAssertThrowsError(try pool.setBacklogSetting(BacklogSetting(isShared: true, branch: "--upload-pack=x"), for: "wetterstation")) {
            XCTAssertTrue($0.localizedDescription.contains("Zweig"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "../x"))
        XCTAssertEqual(try canonical(try organizeJSON()), try canonical(json))
    }

    func testBacklogSettingKeepsUnknownKeysOfItsEntry() throws {
        let pool = try writeOrganize(#"{"backlogs":{"wetterstation":{"art":"privat","server":"tfs","zweig":"alt"},"andere":{"art":"gemeinsam","neu":[1]}}}"#)
        XCTAssertEqual(try pool.backlogSetting(of: "andere"), BacklogSetting(isShared: true), "no zweig: the default branch")
        XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private)
        try pool.setBacklogSetting(BacklogSetting(isShared: true, branch: "neu/zweig"), for: "wetterstation")
        let backlogs = try XCTUnwrap(try organizeJSON()["backlogs"] as? [String: Any])
        let entry = try XCTUnwrap(backlogs["wetterstation"] as? [String: Any])
        XCTAssertEqual(entry["server"] as? String, "tfs", "a key this version doesn't know stays")
        XCTAssertEqual(entry["art"] as? String, "gemeinsam")
        XCTAssertEqual(entry["zweig"] as? String, "neu/zweig")
        XCTAssertEqual((backlogs["andere"] as? [String: Any])?["neu"] as? [Int], [1], "another project's entry stays as it is")
    }

    /// `saveOrganization`/`updateOrganization` of this version and what 1.0.1 does (only `categories` and `cli`) keep
    /// the entries.
    func testSavingTheOrganizationKeepsTheBacklogSettings() throws {
        let pool = try writeOrganize(#"{"backlogs":{"wetterstation":{"art":"gemeinsam","zweig":"relaybox/backlog","x":1}}}"#)
        let before = try canonical(try organizeJSON()["backlogs"])
        var org = pool.loadOrganization()
        org.backlogs = [:]
        org.cli.plan = .agy
        try pool.saveOrganization(org)
        XCTAssertEqual(try canonical(try organizeJSON()["backlogs"]), before, "saveOrganization")
        try pool.updateOrganization { $0.cli.review = .agy; $0.backlogs = [:] }
        XCTAssertEqual(try canonical(try organizeJSON()["backlogs"]), before, "updateOrganization")

        struct OldOrganization: Encodable { var categories: [ProjectCategory]; var cli: CLIDriveConfig }
        var raw = try organizeJSON()
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OldOrganization(categories: [], cli: CLIDriveConfig())))
        for (k, v) in (old as? [String: Any]) ?? [:] { raw[k] = v }
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
            .write(to: tmp.appendingPathComponent("organize.json"))
        XCTAssertEqual(try canonical(try organizeJSON()["backlogs"]), before, "a 1.0.1 writing categories and cli")
        XCTAssertTrue(try pool.backlogSetting(of: "wetterstation").isShared)
    }

    func testBrokenBacklogEntriesArePrivateWithoutAnError() throws {
        let broken = [
            #""gemeinsam""#, #"{"art":"irgendwas"}"#, #"{"zweig":"relaybox/backlog"}"#, #"{"art":1}"#,
            #"{"art":"gemeinsam","zweig":3}"#, #"{"art":"gemeinsam","zweig":"-x"}"#, #"{"art":"gemeinsam","zweig":""}"#,
            #"{"art":"gemeinsam","zweig":"a..b"}"#, #"[1]"#, "null",
        ]
        for entry in broken {
            let pool = try writeOrganize(#"{"backlogs":{"wetterstation":"# + entry + #","andere":{"art":"gemeinsam"}}}"#)
            XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private, entry)
            XCTAssertEqual(pool.loadOrganization().backlogSetting(of: "wetterstation"), .private, entry)
            XCTAssertTrue(try pool.backlogSetting(of: "andere").isShared, "the other entry still counts (\(entry))")
        }
        for whole in [#""x""#, "[]", "3"] {
            let pool = try writeOrganize(#"{"backlogs":"# + whole + "}")
            XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private, whole)
            XCTAssertTrue(pool.loadOrganization().backlogs.isEmpty, whole)
            try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
            XCTAssertTrue(try pool.backlogSetting(of: "wetterstation").isShared, "a broken level is replaced when set (\(whole))")
        }
    }

    func testUnreadableOrOnlineOnlyOrganizeJSONIsNeverWrittenForTheBacklog() throws {
        let pool = try writeOrganize(#"{"backlogs":{"wetterstation":{"art":"gemeinsam"}}}"#)
        let bytes = try organizeBytes()
        PoolFile.presenceOverride = { $0.lastPathComponent == "organize.json" ? .onlineOnly(.oneDrive) : nil }
        XCTAssertThrowsError(try pool.backlogSetting(of: "wetterstation"), "unknown is never private")
        XCTAssertThrowsError(try pool.setBacklogSetting(.private, for: "wetterstation"))
        XCTAssertThrowsError(try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "andere"))
        PoolFile.presenceOverride = nil
        XCTAssertEqual(try organizeBytes(), bytes)

        let cut = Data(#"{"backlogs":{"wetterstation":{"art":"#.utf8)
        try cut.write(to: tmp.appendingPathComponent("organize.json"))
        XCTAssertThrowsError(try pool.backlogSetting(of: "wetterstation"))
        XCTAssertThrowsError(try pool.setBacklogSetting(BacklogSetting(isShared: true), for: "andere"))
        XCTAssertEqual(try organizeBytes(), cut)

        try FileManager.default.removeItem(at: tmp.appendingPathComponent("organize.json"))
        XCTAssertEqual(try pool.backlogSetting(of: "wetterstation"), .private, "no organize.json at all (new pool): private")
    }

    func testRemovingAProjectRemovesItsBacklogSettingUnlessKept() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "wetterstation"), ProjectEntry(name: "andere"), ProjectEntry(name: "archiv")])
        for name in ["wetterstation", "andere", "archiv"] { try pool.setBacklogSetting(BacklogSetting(isShared: true), for: name) }
        XCTAssertTrue(try pool.removeProject(named: "wetterstation"))
        XCTAssertFalse(try pool.backlogSetting(of: "wetterstation").isShared)
        XCTAssertTrue(try pool.backlogSetting(of: "andere").isShared)
        XCTAssertTrue(try pool.removeProject(named: "archiv", keepSettings: true))
        XCTAssertTrue(try pool.backlogSetting(of: "archiv").isShared, "archiving: a reactivated project is shared again")
    }

    func testBacklogSettingCodableAndBranchNames() throws {
        let shared = BacklogSetting(isShared: true, branch: "team/backlog")
        let data = try JSONEncoder().encode(shared)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? [String: String], ["art": "gemeinsam", "zweig": "team/backlog"])
        XCTAssertEqual(try JSONDecoder().decode(BacklogSetting.self, from: data), shared)
        XCTAssertEqual(try JSONDecoder().decode(BacklogSetting.self, from: Data(#"{"art":"gemeinsam"}"#.utf8)).branch, "relaybox/backlog")
        XCTAssertThrowsError(try JSONDecoder().decode(BacklogSetting.self, from: Data(#"{"art":"geteilt"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(BacklogSetting.self, from: Data(#"{"art":"gemeinsam","zweig":"a b"}"#.utf8)))
        for good in ["relaybox/backlog", "backlog", "team-1/back_log.v2", "Ä/ü"] {
            XCTAssertTrue(BacklogSetting.isValidBranch(good), good)
        }
        for bad in ["", "-x", "/a", "a/", "a//b", "a..b", "a.", "@", "a@{1}", "a b", "a~1", "a^", "a:b", "a?", "a*", "a[b",
                    "a\\b", ".a", "a/.b", "a.lock", "a/b.lock/c", "a\u{7}b", "a\tb", String(repeating: "x", count: 201)] {
            XCTAssertFalse(BacklogSetting.isValidBranch(bad), bad)
        }
    }

    // MARK: conflict copies of projects.conf

    private func writeConf(_ name: String, _ projects: [String]) throws {
        let lines = projects.map { "\($0)\t-" }.joined(separator: "\n") + "\n"
        try lines.write(to: tmp.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func confFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasSuffix(".conf") && !$0.hasPrefix(".") }.sorted()
    }

    func testProjectsConfConflictCopiesAreMergedAndRemoved() throws {
        try writeConf("projects.conf", ["A", "B"])
        try writeConf("projects.sync-conflict-20260101-120000-ABCDEFG.conf", ["A", "C"])
        try writeConf("projects (conflicted copy).conf", ["D"])
        try writeConf(".projects 2.conf", ["Versteckt"])
        try writeConf("other.conf", ["Fremd"])
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let loaded = pool.loadProjects().map(\.name)
        XCTAssertEqual(Array(loaded.prefix(2)), ["A", "B"], "entries of projects.conf come first and win")
        XCTAssertEqual(Set(loaded), ["A", "B", "C", "D"])
        XCTAssertEqual(loaded.count, 4)

        XCTAssertEqual(Set(try pool.mergeProjectConflictCopies()), ["C", "D"])
        XCTAssertEqual(try confFiles(), ["other.conf", "projects.conf"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent(".projects 2.conf").path))
        XCTAssertEqual(Set(pool.loadProjects().map(\.name)), ["A", "B", "C", "D"])
        XCTAssertEqual(try pool.mergeProjectConflictCopies(), [], "nothing left to merge")
        XCTAssertEqual(TaskPool.projectConflictMergedMessage(["C", "D"]),
                       "Projektliste: Konfliktkopie des Sync-Dienstes zusammengeführt (2 Projekte wieder da: C, D).")
    }

    func testSavingTheProjectListRemovesConflictCopiesItMerged() throws {
        try writeConf("projects.conf", ["A"])
        try writeConf("projects 2.conf", ["B"])
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.addProject(ProjectEntry(name: "C"))
        XCTAssertEqual(try confFiles(), ["projects.conf"])
        XCTAssertEqual(pool.loadProjects().map(\.name), ["A", "B", "C"])
    }

    func testConflictCopiesInLegacyPoolAreNotDeleted() throws {
        try writeConf("projects.conf", ["A"])
        try writeConf("projects 2.conf", ["B"])
        let task = tmp.appendingPathComponent("projects/A/tasks/t1")
        try FileManager.default.createDirectory(at: task, withIntermediateDirectories: true)
        try "---\ntitle: T\n---\n".write(to: task.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        XCTAssertThrowsError(try pool.mergeProjectConflictCopies()) { error in
            guard case TaskPool.PoolError.legacyPool = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try confFiles(), ["projects 2.conf", "projects.conf"])
    }

    func testMissingOrganizeJSONIsCreated() throws {
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("neu").path, machineName: "m")
        try pool.updateOrganization { $0.categories = [ProjectCategory(name: "K", projects: [])] }
        XCTAssertEqual(pool.loadOrganization().categories.map(\.name), ["K"])
    }

    // MARK: review verdict

    func testReviewVerdictUsesLastResultLine() {
        let echoed = """
        Antworte am Ende mit ERGEBNIS: OK <…>
        ERGEBNIS: OK <kurze Zusammenfassung>
        oder
        ERGEBNIS: ZURUECK Test für Leerlauf fehlt
        """
        XCTAssertEqual(ReviewVerdict.parse(echoed), ReviewVerdict(outcome: .rejected, summary: "Test für Leerlauf fehlt"))
        XCTAssertEqual(ReviewVerdict.parse("Alles gut.\n**ERGEBNIS: OK – Tests grün**"), ReviewVerdict(outcome: .passed, summary: "Tests grün"))
        XCTAssertEqual(ReviewVerdict.parse("**ERGEBNIS:** OK sauber"), ReviewVerdict(outcome: .passed, summary: "sauber"))
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: ZURÜCK fehlt"), ReviewVerdict(passed: false, summary: "fehlt"))
        XCTAssertFalse(ReviewVerdict.parse("keine klare Antwort").passed)
    }

    func testReviewVerdictWordMustStandOnItsOwn() {
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OKAY ist das nicht, Tests rot").outcome, .unclear)
        XCTAssertFalse(ReviewVerdict.parse("ERGEBNIS: OKAY ist das nicht, Tests rot").passed)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OK1 passt").outcome, .unclear)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: ZURUECKGEGEBEN").outcome, .unclear)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OK"), ReviewVerdict(outcome: .passed, summary: ""))
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OK.").outcome, .passed)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OK – passt"), ReviewVerdict(outcome: .passed, summary: "passt"))
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: OK: passt"), ReviewVerdict(outcome: .passed, summary: "passt"))
        XCTAssertEqual(ReviewVerdict.parse("**ERGEBNIS:** OK passt"), ReviewVerdict(outcome: .passed, summary: "passt"))
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: ok passt").outcome, .passed)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: ZURUECK, weil Tests fehlen").outcome, .rejected)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: ZURÜCK").outcome, .rejected)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: zurück – Test fehlt"), ReviewVerdict(outcome: .rejected, summary: "Test fehlt"))
    }

    func testReviewVerdictWithoutResultIsUnclear() {
        XCTAssertEqual(ReviewVerdict.parse("").outcome, .unclear)
        XCTAssertEqual(ReviewVerdict.parse("Text ohne Ergebnis").outcome, .unclear)
        XCTAssertEqual(ReviewVerdict.parse("ERGEBNIS: vielleicht").outcome, .unclear)
        XCTAssertFalse(ReviewVerdict.parse("ERGEBNIS: vielleicht").passed)
    }

    func testReviewVerdictNamesTheReviewersWorkFolder() {
        let v = ReviewVerdict.parse("ORDNER: /a/b\nERGEBNIS: OK passt")
        XCTAssertEqual(v.workFolder, "/a/b")
        XCTAssertEqual(v.outcome, .passed)
        XCTAssertEqual(v.summary, "passt")
        XCTAssertEqual(ReviewVerdict.parse("ORDNER: `/a/b`\nERGEBNIS: OK").workFolder, "/a/b")
        XCTAssertEqual(ReviewVerdict.parse("**ORDNER:** /a/b c\nERGEBNIS: OK").workFolder, "/a/b c")
        XCTAssertEqual(ReviewVerdict.parse("**ORDNER: `/a/b`**").workFolder, "/a/b")
        XCTAssertEqual(ReviewVerdict.parse("- ORDNER: \"/a/b/\"").workFolder, "/a/b/")
        XCTAssertNil(ReviewVerdict.parse("ERGEBNIS: OK passt").workFolder)
        XCTAssertNil(ReviewVerdict.parse("ORDNER:\nERGEBNIS: OK").workFolder)
        XCTAssertEqual(ReviewVerdict.parse("ORDNER: /erst\nText\nORDNER: /dann\nERGEBNIS: OK").workFolder, "/dann")
    }

    // Windows: symbolische Links und POSIX-Pfade (/tmp, /private/tmp) – ausgenommen; sameFolder im Windows-Stil prüft PathRulesTests.
    #if !os(Windows)
    func testSameFolderComparesResolvedPaths() throws {
        XCTAssertTrue(ReviewVerdict.sameFolder("/a/B", "/a/b"))
        XCTAssertTrue(ReviewVerdict.sameFolder("/a/b/", "/a/b"))
        XCTAssertTrue(ReviewVerdict.sameFolder("/a/./c/../b", "/a/b"))
        XCTAssertFalse(ReviewVerdict.sameFolder("/a/c", "/a/b"))
        XCTAssertFalse(ReviewVerdict.sameFolder("b", "/a/b"), "a relative path says nothing")
        XCTAssertFalse(ReviewVerdict.sameFolder("", "/a/b"))
        XCTAssertTrue(ReviewVerdict.sameFolder("~/x", RelayboxPaths.home + "/x"))
        // a symlinked folder is the folder it points to
        let real = tmp.appendingPathComponent("echt")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = tmp.appendingPathComponent("verweis")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertTrue(ReviewVerdict.sameFolder(link.path, real.path))
        #if os(macOS)
        let x = "/tmp/relaybox-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: x, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: x) }
        XCTAssertTrue(ReviewVerdict.sameFolder(x + "/", "/private" + x))
        XCTAssertTrue(ReviewVerdict.sameFolder("/private" + x, x))
        XCTAssertTrue(ReviewVerdict.sameFolder("/tmp/x/", "/private/tmp/x"), "also when the folder doesn't exist")
        #endif
    }
    #endif

    // MARK: local configuration (`RELAYBOX_CONFIG`)

    func testConfigSavesToAndLoadsFromAGivenFile() throws {
        env.set("RELAYBOX_POOL", nil)
        env.set("RELAYBOX_PROJECTS", nil)
        let realBefore = realConfigModificationDate()
        let file = tmp.appendingPathComponent("conf/config")
        try RelayboxConfig(poolPath: "/p/pool", projectsDir: "/p/projekte", machineName: "testrechner").save(to: file)
        let loaded = try XCTUnwrap(RelayboxConfig.load(from: file))
        XCTAssertEqual(loaded, RelayboxConfig(poolPath: "/p/pool", projectsDir: "/p/projekte", machineName: "testrechner"))
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    func testRelayboxConfigVariablePointsTheConfigFileElsewhere() throws {
        let realBefore = realConfigModificationDate()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        XCTAssertEqual(RelayboxConfig.configURL?.path, file.path)
        try RelayboxConfig(poolPath: "/p/pool", projectsDir: "/p/projekte", machineName: "m").save()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(RelayboxConfig.load()?.projectsDir, "/p/projekte")
        XCTAssertEqual(realConfigModificationDate(), realBefore)

        XCTAssertNil(RelayboxConfig.configVariableProblem)

        // set but empty or relative (a typo in a script): never the real file – nothing can be read or written
        let usual = RelayboxPaths.configDir.appendingPathComponent("config").path
        // Windows: a variable can't be set to "" there – setting it so removes it (`_putenv_s`), the usual file would
        // count and the test would write into the machine's real configuration
        #if os(Windows)
        let unusable = ["  ", "relativ/config", "config"]
        #else
        let unusable = ["", "  ", "relativ/config", "config"]
        #endif
        for value in unusable {
            env.set("RELAYBOX_CONFIG", value)
            XCTAssertNil(RelayboxConfig.configURL, "„\(value)“")
            XCTAssertNotNil(RelayboxConfig.configVariableProblem, "„\(value)“")
            XCTAssertNil(RelayboxConfig.load())
            XCTAssertThrowsError(try RelayboxConfig(poolPath: "/p/pool", projectsDir: "/p/projekte", machineName: "m").save()) {
                XCTAssertEqual($0 as? RelayboxConfig.ConfigError, .unusableLocation)
                XCTAssertEqual($0.localizedDescription, RelayboxConfig.configVariableProblem)
            }
        }
        XCTAssertEqual(realConfigModificationDate(), realBefore)
        env.set("RELAYBOX_CONFIG", nil)
        XCTAssertEqual(RelayboxConfig.configURL?.path, usual)
        XCTAssertNil(RelayboxConfig.configVariableProblem)
    }

    // Windows: POSIX-Pfade im Stil des eigenen Systems – ausgenommen; den Windows-Stil prüfen PathRulesTests/PlatformFilesTests.
    #if !os(Windows)
    func testTildePathShortensOnlyTheHomeFolder() {
        XCTAssertEqual(RelayboxPaths.tildePath("/tmp/h/Developer", home: "/tmp/h"), "~/Developer")
        XCTAssertEqual(RelayboxPaths.tildePath("/tmp/h", home: "/tmp/h"), "~")
        // a folder whose name only starts like the home folder stays as it is
        XCTAssertEqual(RelayboxPaths.tildePath("/tmp/hallo/Developer", home: "/tmp/h"), "/tmp/hallo/Developer")
        XCTAssertEqual(RelayboxPaths.tildePath("/srv/projekte", home: "/tmp/h"), "/srv/projekte")
        XCTAssertEqual(RelayboxPaths.tildePath("/srv/projekte", home: "/"), "/srv/projekte")
    }
    #endif

    // Windows: POSIX-Ordnerwahl – ausgenommen; die Windows-Wahl prüft PlatformFilesTests.
    #if !os(Windows)
    func testHomeAndConfigFolderFollowTheEnvironment() {
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": "/tmp/h"]), "/tmp/h")
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": "/tmp/h/"]), "/tmp/h")
        // empty, relative or missing: the user database's entry
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": ""]), NSHomeDirectory())
        XCTAssertEqual(RelayboxPaths.home(environment: ["HOME": "relativ/h"]), NSHomeDirectory())
        XCTAssertEqual(RelayboxPaths.home(environment: [:]), NSHomeDirectory())

        XCTAssertEqual(RelayboxPaths.configDir(environment: ["HOME": "/tmp/h"]).path, "/tmp/h/.config/relaybox")
        XCTAssertEqual(RelayboxPaths.configDir(environment: ["HOME": "/tmp/h", "XDG_CONFIG_HOME": "relativ"]).path,
                       "/tmp/h/.config/relaybox")
        let xdg = RelayboxPaths.configDir(environment: ["HOME": "/tmp/h", "XDG_CONFIG_HOME": "/tmp/xdg"]).path
        #if os(Linux)
        XCTAssertEqual(xdg, "/tmp/xdg/relaybox")
        #else
        XCTAssertEqual(xdg, "/tmp/h/.config/relaybox", "macOS keeps ~/.config/relaybox")
        #endif
    }
    #endif

    // Windows: POSIX-Ordnerwahl – ausgenommen; die Windows-Wahl prüft PlatformFilesTests.
    #if !os(Windows)
    func testStateFolderFollowsTheEnvironment() {
        // RELAYBOX_STATE: an absolute path wins over everything (trailing `/` dropped, `~` expanded)
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": "/tmp/zustand"]).path,
                       "/tmp/zustand")
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": "/tmp/zustand/",
                                                            "XDG_STATE_HOME": "/tmp/xdg"]).path, "/tmp/zustand")
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": "~/zustand"]).path,
                       "/tmp/h/zustand")
        XCTAssertNil(RelayboxPaths.stateVariableProblem(environment: ["RELAYBOX_STATE": "/tmp/zustand"]))
        XCTAssertNil(RelayboxPaths.stateVariableProblem(environment: [:]))

        // set, but no absolute path (empty, blank, relative): never the real folder – one nothing can be created in
        for raw in ["", "  ", "relativ/zustand", "zustand"] {
            let dir = RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "RELAYBOX_STATE": raw])
            XCTAssertEqual(dir.path, "/dev/null/relaybox-state", "RELAYBOX_STATE=„\(raw)“")
            XCTAssertThrowsError(try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true))
            XCTAssertEqual(RelayboxPaths.stateVariableProblem(environment: ["RELAYBOX_STATE": raw]),
                           "RELAYBOX_STATE muss ein absoluter Pfad sein (gesetzt: „\(raw)“) – sonst ohne die Variable starten.")
        }

        // standard: ~/.local/state/relaybox – XDG_STATE_HOME only under Linux and only when absolute
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h"]).path, "/tmp/h/.local/state/relaybox")
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "XDG_STATE_HOME": "relativ"]).path,
                       "/tmp/h/.local/state/relaybox")
        XCTAssertEqual(RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "XDG_STATE_HOME": ""]).path,
                       "/tmp/h/.local/state/relaybox")
        let xdg = RelayboxPaths.stateDir(environment: ["HOME": "/tmp/h", "XDG_STATE_HOME": "/tmp/xdg"]).path
        #if os(Linux)
        XCTAssertEqual(xdg, "/tmp/xdg/relaybox")
        #else
        XCTAssertEqual(xdg, "/tmp/h/.local/state/relaybox", "macOS keeps ~/.local/state/relaybox")
        #endif
    }
    #endif

    func testIsolateStatePointsTheProcessAtTheTestFolder() {
        let folder = tmp.appendingPathComponent("zustand")
        env.isolateState(at: folder)
        XCTAssertEqual(RelayboxPaths.stateDir.path, folder.path)
        XCTAssertNil(RelayboxPaths.stateVariableProblem)
        env.restore()
    }

    // Windows: die Konfiguration liegt dort unter %LOCALAPPDATA%, nicht unter HOME (die Wahl prüft PlatformFilesTests);
    // nur mit HOME schriebe der Test in die echte Konfiguration des Rechners – ausgenommen.
    #if !os(Windows)
    func testConfigFollowsHomeVariable() throws {
        let realBefore = realConfigModificationDate()
        let home = tmp.appendingPathComponent("home")
        env.set("RELAYBOX_CONFIG", nil)
        env.set("RELAYBOX_POOL", nil)
        env.set("RELAYBOX_PROJECTS", nil)
        env.set("XDG_CONFIG_HOME", nil)
        env.set("HOME", home.path)
        XCTAssertEqual(RelayboxPaths.home, home.path)
        XCTAssertEqual(RelayboxConfig.configURL?.path, home.path + "/.config/relaybox/config")
        XCTAssertEqual(RelayboxConfig.expandTilde("~/pool"), home.path + "/pool")

        try PoolMigration.setPool(path: tmp.appendingPathComponent("pool").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.path + "/.config/relaybox/config"))
        XCTAssertEqual(RelayboxConfig.loadFile()["PROJECTS"], home.path + "/Developer")
        XCTAssertEqual(RelayboxConfig.configURL.map { ProjectArchive.displayPath($0.path) }, "~/.config/relaybox/config")
        env.restore()
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }
    #endif

    func testSetPoolChangesOnlyPoolInTheFileAndNoEnvironmentValues() throws {
        let realBefore = realConfigModificationDate()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        try """
        # von Hand
        POOL="/alt/pool"
        PROJECTS="/a"
        MACHINE="rechner-a"
        NEUER_SCHALTER=1

        """.write(to: file, atomically: true, encoding: .utf8)
        env.set("RELAYBOX_PROJECTS", "/b")
        env.set("RELAYBOX_POOL", "/c/pool")
        let target = tmp.appendingPathComponent("pool")

        try PoolMigration.setPool(path: target.path)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), """
        # von Hand
        POOL="\(target.path)"
        PROJECTS="/a"
        MACHINE="rechner-a"
        NEUER_SCHALTER=1

        """)
        XCTAssertEqual(RelayboxConfig.loadFile()["PROJECTS"], "/a")
        XCTAssertEqual(RelayboxConfig.load()?.projectsDir, "/b", "the environment still wins on reading")

        // given on purpose, PROJECTS changes; `~` in the file stays as it is
        try PoolMigration.setPool(path: target.path, projectsDir: "/d")
        XCTAssertEqual(RelayboxConfig.loadFile()["PROJECTS"], "/d")
        try "POOL=\"/p\"\nPROJECTS=\"~/projekte\"\n".write(to: file, atomically: true, encoding: .utf8)
        try PoolMigration.setPool(path: target.path)
        XCTAssertEqual(RelayboxConfig.loadFile()["PROJECTS"], "~/projekte")
        // no PROJECTS/MACHINE in the file: the defaults are written out (not the environment's value)
        try "POOL=\"~/pool\"\n".write(to: file, atomically: true, encoding: .utf8)
        try PoolMigration.setPool(path: target.path)
        let written = RelayboxConfig.loadFile()
        XCTAssertEqual(written["POOL"], target.path)
        XCTAssertEqual(written["PROJECTS"], URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent("Developer").path)
        XCTAssertEqual(written["MACHINE"], RelayboxConfig.defaultMachineName())
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    func testProjectsFolderIsSetOnItsOwnAndOnlyWhenItExists() throws {
        let realBefore = realConfigModificationDate()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        env.set("RELAYBOX_PROJECTS", nil)
        let code = tmp.appendingPathComponent("code")
        try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)

        // no pool yet: nothing to change, no file written
        XCTAssertThrowsError(try PoolMigration.setProjectsDir(code.path)) { error in
            XCTAssertEqual(error as? PoolMigration.ProjectsFolderError, .noPool)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        try "# von Hand\nPOOL=\"~/pool\"\nPROJECTS=\"/a\"\nMACHINE=\"rechner-a\"\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try PoolMigration.setProjectsDir(code.path + "/"), code.standardized.path)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8),
                       "# von Hand\nPOOL=\"~/pool\"\nPROJECTS=\"\(code.standardized.path)\"\nMACHINE=\"rechner-a\"\n")
        XCTAssertEqual(RelayboxConfig.load()?.projectsDir, code.standardized.path)
        XCTAssertEqual(RelayboxConfig.load()?.poolPath, RelayboxConfig.expandTilde("~/pool"), "POOL stays")
        XCTAssertEqual(RelayboxConfig.load()?.machineName, "rechner-a")

        // a folder that isn't there (or a file): refused, the file stays as it is
        let before = try Data(contentsOf: file)
        let missing = tmp.appendingPathComponent("gibtsnicht").path
        XCTAssertThrowsError(try PoolMigration.setProjectsDir(missing)) { error in
            XCTAssertEqual(error as? PoolMigration.ProjectsFolderError, .missing(missing))
            XCTAssertEqual(error.localizedDescription, "Den Ordner \(missing) gibt es nicht.")
        }
        XCTAssertThrowsError(try PoolMigration.setProjectsDir(file.path))
        XCTAssertThrowsError(try PoolMigration.setProjectsDir(""))
        XCTAssertEqual(try Data(contentsOf: file), before)

        // `rb pool setzen <Pfad> --projekte <Ordner>`: both values, the folder checked the same way
        let pool = tmp.appendingPathComponent("pool2")
        try PoolMigration.setPool(path: pool.path, projectsDir: try PoolMigration.projectsFolder(code.path))
        XCTAssertEqual(RelayboxConfig.loadFile()["POOL"], pool.path)
        XCTAssertEqual(RelayboxConfig.loadFile()["PROJECTS"], code.standardized.path)
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    func testPathsWithQuoteOrLineBreakAreRefused() throws {
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        try "POOL=\"/p\"\nPROJECTS=\"/a\"\n".write(to: file, atomically: true, encoding: .utf8)
        let before = try Data(contentsOf: file)
        for bad in [tmp.appendingPathComponent("po\"ol").path, tmp.appendingPathComponent("po\nol").path] {
            XCTAssertThrowsError(try PoolMigration.setPool(path: bad)) { error in
                XCTAssertEqual(error as? RelayboxConfig.ConfigError, .invalidPath(bad))
                XCTAssertEqual(error.localizedDescription,
                               "Der Pfad enthält ein Anführungszeichen oder einen Zeilenumbruch – bitte einen anderen Ordner wählen.")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: bad), "no folder created for a refused path")
        }
        XCTAssertThrowsError(try PoolMigration.setPool(path: tmp.path, projectsDir: "/x/\"y"))
        XCTAssertThrowsError(try RelayboxConfig(poolPath: "/x/po\"ol", projectsDir: "/a").save())
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    // MARK: pool that moved away (`UMGEZOGEN.json`)

    func testMovedPoolIsOnlyReadAnyMore() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "B")
        try pool.addProject(ProjectEntry(name: "Demo"))
        let item = try pool.createItem(project: "Demo", title: "Vorher")
        XCTAssertNil(PoolMigration.movedMarker(in: tmp.path))

        let at = Date(timeIntervalSince1970: 1_765_000_000)  // 06.12.2025
        try PoolMigration.writeMovedMarker(PoolMigration.MovedMarker(at: at, machine: "A", folder: "neu2"), in: tmp.path)
        let marker = try XCTUnwrap(PoolMigration.movedMarker(in: tmp.path))
        XCTAssertEqual(marker.machine, "A")
        XCTAssertEqual(marker.folder, "neu2")
        XCTAssertEqual(marker.at, at)
        XCTAssertEqual(marker.terminalNotice,
                       "Dieser Pool ist am 06.12.2025 auf A umgezogen (neuer Ordner: „neu2“). Bitte hier den neuen Ordner verbinden: rb pool setzen <Pfad>")
        XCTAssertEqual(marker.appNotice, "Dieser Pool ist am 06.12.2025 auf A umgezogen (neuer Ordner: „neu2“).")
        XCTAssertEqual(marker.reuseQuestion, "Dieser Ordner wurde am 06.12.2025 als umgezogen markiert. Trotzdem wieder benutzen?")
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: tmp.appendingPathComponent("UMGEZOGEN.json"))) as? [String: Any]
        XCTAssertEqual(Set(raw?.keys.map { $0 } ?? []), ["at", "machine", "folder"])

        let refused = "Dieser Pool ist umgezogen (neuer Ordner: „neu2“) – hier wird nichts mehr geändert. Bitte den neuen Ordner verbinden."
        func assertMoved(_ what: String, _ body: () throws -> Void) {
            XCTAssertThrowsError(try body(), what) { error in
                XCTAssertEqual(error.localizedDescription, refused, what)
            }
        }
        assertMoved("createItem") { _ = try pool.createItem(project: "Demo", title: "Neu") }
        assertMoved("addProject") { try pool.addProject(ProjectEntry(name: "Zwei")) }
        assertMoved("saveOrganization") { try pool.saveOrganization(Organization()) }
        assertMoved("updateOrganization") { try pool.updateOrganization { $0.cli.autoMergeAfterGreenReview.toggle() } }
        assertMoved("update") { _ = try pool.update(id: item.id, project: "Demo") { $0.title = "Geändert" } }
        assertMoved("moveItem") { _ = try pool.moveItem(id: item.id, from: "Demo", to: nil) }
        assertMoved("saveFeature") { _ = try pool.createFeature(project: "Demo", title: "F") }
        assertMoved("saveAttachment") { _ = try pool.saveAttachment(data: Data("x".utf8), filename: "a.txt", to: item) }
        assertMoved("saveArchiveRecord") { try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "", slug: "o/demo", previousVisibility: "PUBLIC", machine: "B")) }
        assertMoved("removeArchiveRecord") { try pool.removeArchiveRecord(named: "Demo") }

        // reading goes on – nothing changed
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Demo"])
        XCTAssertEqual(pool.loadItems(project: "Demo").map(\.title), ["Vorher"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("projects/Demo/attachments").path))

        // used again on purpose: the marker goes, writing works
        try PoolMigration.clearMovedMarker(in: tmp.path)
        XCTAssertNil(PoolMigration.movedMarker(in: tmp.path))
        XCTAssertNoThrow(try pool.createItem(project: "Demo", title: "Neu"))
    }

    func testMovePoolMarksTheOldFolderNotTheNewOne() throws {
        let realBefore = realConfigModificationDate()
        env.isolateConfig(at: tmp.appendingPathComponent("config"))
        let src = tmp.appendingPathComponent("alt"), dst = tmp.appendingPathComponent("ziel/neu2")
        let old = TaskPool(poolPath: src.path, machineName: "A")
        try old.addProject(ProjectEntry(name: "Demo"))
        _ = try old.createItem(project: "Demo", title: "Eins")
        // a marker from an earlier move of this folder doesn't travel along
        try PoolMigration.writeMovedMarker(PoolMigration.MovedMarker(machine: "X", folder: "frueher"), in: src.path)
        try RelayboxConfig(poolPath: src.path, projectsDir: "/p", machineName: "A").save()

        let report = try PoolMigration.movePool(from: src.path, to: dst.path)
        XCTAssertTrue(report.markerWritten)
        XCTAssertEqual(report.copiedFiles, 2)
        XCTAssertNil(PoolMigration.movedMarker(in: dst.path))
        let marker = try XCTUnwrap(PoolMigration.movedMarker(in: src.path))
        XCTAssertEqual(marker.folder, "neu2")
        XCTAssertEqual(marker.machine, "A")
        XCTAssertThrowsError(try old.createItem(project: "Demo", title: "Zwei"))
        XCTAssertNoThrow(try TaskPool(poolPath: dst.path, machineName: "A").createItem(project: "Demo", title: "Zwei"))
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    // MARK: legacy pool import

    func testLegacyPoolImport() throws {
        let old = tmp.appendingPathComponent("old")
        let task = old.appendingPathComponent("projects/Demo/tasks/20261111-1200-dark-mode")
        let bug = old.appendingPathComponent("projects/Demo/tasks/20261112-1200-absturz")
        let gone = old.appendingPathComponent("projects/Demo/tasks/20261113-1200-weg")
        let feat = old.appendingPathComponent("projects/Demo/features/20261110-feature")
        for d in [task, bug, gone, feat] {
            try FileManager.default.createDirectory(at: d.appendingPathComponent("events"), withIntermediateDirectories: true)
        }
        try "Demo   Demo   git@github.com:example/demo.git\n".write(to: old.appendingPathComponent("projects.conf"), atomically: true, encoding: .utf8)
        try #"{"categories":[{"name":"Spaß","projects":["Demo"]}],"drives":{}}"#.write(to: old.appendingPathComponent("organize.json"), atomically: true, encoding: .utf8)
        try "---\ntitle: Dark Mode\ncreated: 2026-11-11T12:00:00Z\nnr: 7\n---\nRuhige Farben.\n"
            .write(to: task.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try #"{"kind":"created","mac":"A","to":"ideen","at":1794400000000}"#.write(to: task.appendingPathComponent("events/1-A-created.json"), atomically: true, encoding: .utf8)
        try #"{"kind":"moved","mac":"A","to":"erkunden","at":1794400001000}"#.write(to: task.appendingPathComponent("events/2-A-moved.json"), atomically: true, encoding: .utf8)
        try #"{"kind":"note","mac":"A","text":"bitte dunkler","at":1794400002000}"#.write(to: task.appendingPathComponent("events/3-A-note.json"), atomically: true, encoding: .utf8)
        try #"{"kind":"criteria","mac":"A","text":"agent","criteria":[{"id":"c1","text":"Kontrast passt","by":"agent"}],"at":1794400003000}"#.write(to: task.appendingPathComponent("events/4-A-criteria.json"), atomically: true, encoding: .utf8)
        try #"{"kind":"feature","mac":"A","to":"20261110-feature","rank":1,"at":1794400004000}"#.write(to: task.appendingPathComponent("events/5-A-feature.json"), atomically: true, encoding: .utf8)
        try "---\ntitle: Absturz\nkind: bug\nnr: 8\n---\n".write(to: bug.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try #"{"kind":"moved","to":"fertig","at":1794400005000}"#.write(to: bug.appendingPathComponent("events/1-A-moved.json"), atomically: true, encoding: .utf8)
        try "---\ntitle: Weg\nnr: 9\n---\n".write(to: gone.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try #"{"kind":"discarded","at":1794400006000}"#.write(to: gone.appendingPathComponent("events/1-A-discarded.json"), atomically: true, encoding: .utf8)
        try "---\ntitle: Ruhiger\nnr: 1\n---\nAlles leiser.\n".write(to: feat.appendingPathComponent("feature.md"), atomically: true, encoding: .utf8)

        XCTAssertTrue(LegacyPoolImport.isLegacyPool(old.path))
        let newPool = TaskPool(poolPath: tmp.appendingPathComponent("new").path, machineName: "m")
        let rep = try LegacyPoolImport.run(from: old.path, into: newPool)
        XCTAssertEqual(rep.projects, 1)
        XCTAssertEqual(rep.items, 3)
        XCTAssertEqual(rep.features, 1)
        XCTAssertFalse(LegacyPoolImport.isLegacyPool(newPool.rootURL.path))

        XCTAssertEqual(newPool.loadProjects(), [ProjectEntry(name: "Demo", remote: "git@github.com:example/demo.git")])
        XCTAssertEqual(newPool.loadOrganization().categories, [ProjectCategory(name: "Spaß", projects: ["Demo"])])
        let items = newPool.loadItems(project: "Demo")
        let dark = try XCTUnwrap(items.first { $0.title == "Dark Mode" })
        XCTAssertEqual(dark.tag, "V-7")
        XCTAssertEqual(dark.stage, .build)
        XCTAssertEqual(dark.details, "Ruhige Farben.")
        XCTAssertEqual(dark.notes.map(\.text), ["bitte dunkler"])
        XCTAssertEqual(dark.criteria.map(\.text), ["Kontrast passt"])
        XCTAssertEqual(dark.featureID, "20261110-feature")
        let crash = try XCTUnwrap(items.first { $0.title == "Absturz" })
        XCTAssertEqual(crash.tag, "B-8")
        XCTAssertEqual(crash.stage, .done)
        XCTAssertTrue(try XCTUnwrap(items.first { $0.title == "Weg" }).isDiscarded)
        XCTAssertEqual(newPool.nextNumber(in: "Demo"), 10)
        XCTAssertEqual(newPool.loadFeatures(project: "Demo").map(\.tag), ["F-1"])

        // running again neither duplicates nor undoes what was changed in Relaybox since
        var edited = dark
        edited.stage = .done
        try newPool.saveItem(edited)
        let again = try LegacyPoolImport.run(from: old.path, into: newPool)
        XCTAssertEqual(again.items, 0)
        XCTAssertEqual(again.unchanged, 4)
        XCTAssertEqual(newPool.loadItems(project: "Demo").count, 3)
        XCTAssertEqual(newPool.loadItems(project: "Demo").first { $0.id == dark.id }?.stage, .done)

        // an old-format pool's projects.conf is never rewritten in the new layout
        let legacyPool = TaskPool(poolPath: old.path)
        XCTAssertThrowsError(try legacyPool.addProject(ProjectEntry(name: "X")))
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("projects.conf"), encoding: .utf8),
                       "Demo   Demo   git@github.com:example/demo.git\n")
        XCTAssertThrowsError(try LegacyPoolImport.run(from: old.path, into: TaskPool(poolPath: old.path)))
    }

    // MARK: Git sync (real git, local bare remote)

    @discardableResult
    private func git(_ args: [String], in dir: URL) throws -> String {
        let r = GitSync.runGit(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + args, cwd: dir.path)
        guard r.ok else { throw NSError(domain: "git", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "git \(args): \(r.stderr)"]) }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commit(_ file: String, _ text: String, in dir: URL) throws {
        try text.write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", file], in: dir)
    }

    func testParkAndSyncOnlyFastForwardSameBranch() throws {
        let remote = tmp.appendingPathComponent("remote.git")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)

        let devA = tmp.appendingPathComponent("A"), devB = tmp.appendingPathComponent("B")
        try FileManager.default.createDirectory(at: devA.appendingPathComponent("Demo"), withIntermediateDirectories: true)
        let a = devA.appendingPathComponent("Demo")
        try git(["init", "-q", "-b", "main"], in: a)
        try git(["config", "user.name", "Test"], in: a)
        try git(["config", "user.email", "test@example.invalid"], in: a)
        try commit("readme", "1", in: a)
        try git(["remote", "add", "origin", remote.path], in: a)
        try git(["push", "-q", "-u", "origin", "main"], in: a)

        let project = ProjectEntry(name: "Demo", remote: remote.path)
        // B clones through sync
        XCTAssertTrue(GitSync.sync(project: project, projectsDir: devB.path, machine: "B").ok)
        let b = devB.appendingPathComponent("Demo")
        try git(["config", "user.name", "Test"], in: b)
        try git(["config", "user.email", "test@example.invalid"], in: b)

        // A has an old 1.0.0-style flat ref on the remote; parking must replace it with <machine>/<branch>
        try git(["push", "-q", "origin", "HEAD:refs/relaybox/A"], in: a)

        // A parks unfinished work on a feature branch → B (on main) must NOT move main
        try git(["switch", "-q", "-c", "feature/x"], in: a)
        try "wip".write(to: a.appendingPathComponent("wip"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(parked.message, "Demo: Stand gesichert (1 Datei) → feature/x auf A")
        XCTAssertFalse(GitSync.runGit(["ls-remote", "--exit-code", "origin", "refs/relaybox/A"], cwd: a.path).ok)

        let mainBefore = try git(["rev-parse", "HEAD"], in: b)
        let s1 = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(s1.ok, s1.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: b), mainBefore, "main must not jump to another branch's parked work")
        XCTAssertEqual(GitSync.parseParkRef(GitSync.parkRef(machine: "A", branch: "feature/x"))?.branch, "feature/x")
        XCTAssertNil(GitSync.parseParkRef("refs/relaybox/A"))

        // parking `feature` after `feature/x` (branch since deleted) must not collide as file vs. folder ref
        try git(["switch", "-q", "main"], in: a)
        try git(["branch", "-q", "-D", "feature/x"], in: a)
        try git(["switch", "-q", "-c", "feature"], in: a)
        let p2 = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(p2.ok, p2.message)
        XCTAssertEqual(p2.message, "Demo: Stand gesichert (aktueller Commit) → feature auf A")

        // A parks on main → B fast-forwards
        try git(["switch", "-q", "main"], in: a)
        try "more".write(to: a.appendingPathComponent("more"), atomically: true, encoding: .utf8)
        try "andere".write(to: a.appendingPathComponent("andere"), atomically: true, encoding: .utf8)
        let p3 = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(p3.ok, p3.message)
        XCTAssertEqual(p3.message, "Demo: Stand gesichert (2 Dateien) → main auf A")
        let s2 = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(s2.ok, s2.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: b), try git(["rev-parse", "HEAD"], in: a))

        XCTAssertEqual(s2.issue, .none)
        XCTAssertEqual(s2.project, "Demo")

        // dirty working copy blocks sync
        try "x".write(to: b.appendingPathComponent("dirty"), atomically: true, encoding: .utf8)
        let blocked = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertFalse(blocked.ok)
        XCTAssertEqual(blocked.issue, .dirty)
        XCTAssertEqual(blocked.message, "Demo: Offene lokale Änderungen – bitte erst mit `rb park` sichern.")
        XCTAssertNil(blocked.techHint)
    }

    func testSyncNamesDivergedUpstream() throws {
        let (project, _, a, devB, b, _) = try twoClones()
        try commit("a.txt", "von A", in: a)
        try git(["push", "-q", "origin", "main"], in: a)
        try commit("b.txt", "von B", in: b)
        let res = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.issue, .diverged)
        XCTAssertEqual(res.message, "Demo: main und der Server sind auseinandergelaufen – bitte zusammenführen (nicht vorspulbar).")
    }

    func testSyncNamesParkedWorkThatDiffers() throws {
        let (project, devA, a, devB, b, _) = try twoClones()
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "A").ok)
        try commit("b.txt", "von B", in: b)  // local commit, not pushed: A's parked work can't be fast-forwarded
        let res = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(res.issue, .parkDiffers(machine: "A"))
        XCTAssertEqual(res.message, "Demo: Aktuell (main) – Stand von A weicht ab – nicht übernommen "
                       + "(dort erneut „Stand sichern“, dann passt es wieder).")
        XCTAssertEqual(res.techHint, "ansehen: git log HEAD..refs/relaybox/A/main")

        let failedPark = GitSync.park(project: ProjectEntry(name: "Fehlt"), projectsDir: devB.path, machine: "B")
        XCTAssertFalse(failedPark.ok)
        XCTAssertEqual(failedPark.issue, .other)
    }

    func testParkedStateLeftBehindByARewrittenCommitSaysWhatToDo() throws {
        let (project, devA, a, devB, _, _) = try twoClones()
        try "zwischen".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "a")
        XCTAssertTrue(parked.ok, parked.message)
        // the same work goes up as another commit
        try git(["reset", "-q", "--soft", "HEAD~1"], in: a)
        try git(["commit", "-qm", "fertig"], in: a)
        try git(["push", "-q", "origin", "main"], in: a)

        for _ in 0..<2 {
            let onB = GitSync.sync(project: project, projectsDir: devB.path, machine: "b")
            XCTAssertTrue(onB.ok, onB.message)
            XCTAssertEqual(onB.issue, .parkDiffers(machine: "a"))
            XCTAssertTrue(onB.message.contains("weicht ab"), onB.message)
            XCTAssertTrue(onB.message.contains("dort erneut „Stand sichern“"), onB.message)
            XCTAssertFalse(onB.message.contains("git "), "git commands only go into techHint")
            XCTAssertTrue(onB.techHint?.contains("git log HEAD..refs/relaybox/a/main") == true, onB.techHint ?? "-")
        }

        let onA = GitSync.sync(project: project, projectsDir: devA.path, machine: "a")
        XCTAssertTrue(onA.ok, onA.message)
        XCTAssertEqual(onA.message, "Demo: Aktuell (main) – der früher gesicherte Stand dieses Rechners ist überholt; "
                       + "„Stand sichern“ aktualisiert ihn.")
        XCTAssertNil(onA.techHint)

        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "a").ok)
        let after = GitSync.sync(project: project, projectsDir: devB.path, machine: "b")
        XCTAssertEqual(after.message, "Demo: Aktuell (main).")
        XCTAssertEqual(after.issue, .none)
        XCTAssertNil(after.techHint)
        XCTAssertEqual(GitSync.sync(project: project, projectsDir: devA.path, machine: "a").message, "Demo: Aktuell (main).")
    }

    func testSyncPointsToParkedWorkOnAnotherBranch() throws {
        let (project, devA, a, devB, b, _) = try twoClones()
        try git(["switch", "-q", "-c", "feature/x"], in: a)
        try "wip".write(to: a.appendingPathComponent("wip"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)

        let head = try git(["rev-parse", "HEAD"], in: b)
        let res = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(res.issue, .none)
        XCTAssertTrue(res.message.contains("liegt auf Branch feature/x"), res.message)
        XCTAssertEqual(res.message, "Demo: Aktuell (main) – gesicherte Arbeit von A liegt auf Branch feature/x (hier ist main gewählt).")
        XCTAssertFalse(res.message.contains("weicht ab"))
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: b), head, "nothing switched or merged")
        XCTAssertEqual(try git(["rev-parse", "--abbrev-ref", "HEAD"], in: b), "main")

        // the branch itself is on the server and holds the parked work → nothing to point out
        try git(["push", "-q", "origin", "feature/x"], in: a)
        XCTAssertEqual(GitSync.sync(project: project, projectsDir: devB.path, machine: "B").message, "Demo: Aktuell (main).")
        try git(["push", "-q", "origin", "--delete", "feature/x"], in: a)
        XCTAssertTrue(GitSync.sync(project: project, projectsDir: devB.path, machine: "B").message.contains("feature/x"))

        // merged into main on the server → B fast-forwards and the parked work is contained
        try git(["switch", "-q", "main"], in: a)
        try git(["merge", "-q", "--ff-only", "feature/x"], in: a)
        try git(["push", "-q", "origin", "main"], in: a)
        let merged = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(merged.ok, merged.message)
        XCTAssertEqual(merged.message, "Demo: Aktuell (main).")
    }

    func testSyncPointsToAtMostThreeOtherBranchesAndSkipsOldWork() throws {
        let (project, devA, a, devB, _, _) = try twoClones()
        for name in ["eins", "zwei", "drei", "vier", "fuenf"] {
            try git(["switch", "-q", "-c", name, "main"], in: a)
            try name.write(to: a.appendingPathComponent(name), atomically: true, encoding: .utf8)
            let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
            XCTAssertTrue(parked.ok, parked.message)
        }
        let res = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(res.message.components(separatedBy: "gesicherte Arbeit von A").count - 1, 3, res.message)
        XCTAssertTrue(res.message.hasSuffix(" und 2 weitere (hier ist main gewählt)."), res.message)

        // work parked more than 14 days ago is no longer pointed out
        let (oldProject, oldDevA, oldA, oldDevB, _, _) = try twoClones(in: "alt")
        try git(["switch", "-q", "-c", "alt"], in: oldA)
        try "alt".write(to: oldA.appendingPathComponent("alt"), atomically: true, encoding: .utf8)
        try git(["add", "-A"], in: oldA)
        let past = Date().addingTimeInterval(-20 * 24 * 60 * 60)
        try gitWithEnvironment(["GIT_COMMITTER_DATE": "@\(Int(past.timeIntervalSince1970)) +0000"], ["commit", "-qm", "alt"], in: oldA)
        XCTAssertTrue(GitSync.park(project: oldProject, projectsDir: oldDevA.path, machine: "A").ok)
        XCTAssertEqual(GitSync.sync(project: oldProject, projectsDir: oldDevB.path, machine: "B").message, "Demo: Aktuell (main).")
    }

    /// git with extra environment values (e.g. a commit date in the past).
    private func gitWithEnvironment(_ extra: [String: String], _ args: [String], in dir: URL) throws {
        let git = try XCTUnwrap(AIRunner.findExecutable("git"), "git fehlt auf diesem Rechner")
        let r = Shell.run(executable: git, arguments: args, cwd: dir.path, environment: extra)
        guard r.exitCode == 0 else {
            throw NSError(domain: "git", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "git \(args): \(r.stderr)"])
        }
    }

    /// A bare remote and two clones `A` and `B` of project `Demo` (both clean, on main).
    private func twoClones(in sub: String = "") throws -> (project: ProjectEntry, devA: URL, a: URL, devB: URL, b: URL, remote: URL) {
        let base = sub.isEmpty ? tmp! : tmp.appendingPathComponent(sub)
        let remote = base.appendingPathComponent("remote.git")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)
        let devA = base.appendingPathComponent("A"), devB = base.appendingPathComponent("B")
        let a = devA.appendingPathComponent("Demo")
        try makeRepo(a)
        try git(["remote", "add", "origin", remote.path], in: a)
        try git(["push", "-q", "-u", "origin", "main"], in: a)
        let project = ProjectEntry(name: "Demo", remote: remote.path)
        XCTAssertTrue(GitSync.sync(project: project, projectsDir: devB.path, machine: "B").ok)
        let b = devB.appendingPathComponent("Demo")
        try git(["config", "user.name", "Test"], in: b)
        try git(["config", "user.email", "test@example.invalid"], in: b)
        return (project, devA, a, devB, b, remote)
    }

    func testTwoMachinesWithTheSameNameDoNotOverwriteEachOther() throws {
        let (project, devA, a, devB, b, remote) = try twoClones()
        let ref = GitSync.parkRef(machine: "gleich", branch: "main")
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let first = GitSync.park(project: project, projectsDir: devA.path, machine: "gleich")
        XCTAssertTrue(first.ok, first.message)
        let parkedByA = try git(["rev-parse", ref], in: remote)

        try "von B".write(to: b.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        let second = GitSync.park(project: project, projectsDir: devB.path, machine: "gleich")
        XCTAssertFalse(second.ok)
        XCTAssertTrue(second.message.contains("heißen zwei Rechner gleich"), second.message)
        XCTAssertTrue(second.message.contains("nichts überschrieben"), second.message)
        XCTAssertTrue(second.message.contains("Einstellungen › Pool & Rechner › Dieser Rechner"), second.message)
        XCTAssertEqual(second.issue, .sameMachineName(machine: "gleich"), "the app words this itself, without rb commands")
        XCTAssertEqual(try git(["rev-parse", ref], in: remote), parkedByA, "A's parked work is still on the server")

        // A itself parks again without trouble
        try "mehr".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "gleich").ok)
    }

    func testSameNameIsDetectedEvenAfterSync() throws {
        let (project, devA, a, devB, b, remote) = try twoClones()
        let ref = GitSync.parkRef(machine: "gleich", branch: "main")
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "gleich").ok)
        let parkedByA = try git(["rev-parse", ref], in: remote)

        // B fetches (A's commit object is now known there) but skips refs of its own name
        let synced = GitSync.sync(project: project, projectsDir: devB.path, machine: "gleich")
        XCTAssertTrue(synced.ok, synced.message)
        XCTAssertTrue(synced.message.contains("den dieser Ordner nicht kennt"), synced.message)
        XCTAssertFalse(synced.message.contains("aktualisiert ihn"), "never promise what park then refuses")
        try "von B".write(to: b.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        let second = GitSync.park(project: project, projectsDir: devB.path, machine: "gleich")
        XCTAssertFalse(second.ok, second.message)
        XCTAssertTrue(second.message.contains("heißen zwei Rechner gleich"), second.message)
        XCTAssertEqual(try git(["rev-parse", ref], in: remote), parkedByA)
    }

    /// Parked by a version that didn't remember the commit yet (or the key got lost), then rewritten and pushed:
    /// the parked commit is still in HEAD's reflog, so it counts as this machine's own – sync and park agree.
    func testOwnParkedStateWithoutRememberedIdCanBeParkedOverAfterARewrite() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        let ref = GitSync.parkRef(machine: "a", branch: "main")
        try "zwischen".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "a").ok)
        try git(["config", "--local", "--unset", "relaybox.main.parked"], in: a)
        try git(["reset", "-q", "--soft", "HEAD~1"], in: a)
        try git(["commit", "-qm", "fertig"], in: a)
        try git(["push", "-q", "origin", "main"], in: a)

        let synced = GitSync.sync(project: project, projectsDir: devA.path, machine: "a")
        XCTAssertTrue(synced.message.contains("überholt; „Stand sichern“ aktualisiert ihn"), synced.message)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "a")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["rev-parse", ref], in: remote), try git(["rev-parse", "HEAD"], in: a))
    }

    /// A folder cloned anew doesn't know the machine's old parked commit: park keeps it, and sync and park say how to
    /// get it without git (another name – then it is picked up like another machine's).
    func testFreshCloneOfTheSameMachineIsToldHowToGoOn() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        let ref = GitSync.parkRef(machine: "a", branch: "main")
        try "zwischen".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "a").ok)
        let parkedBefore = try git(["rev-parse", ref], in: remote)

        let devC = tmp.appendingPathComponent("C")
        let synced = GitSync.sync(project: project, projectsDir: devC.path, machine: "a")
        XCTAssertTrue(synced.ok, synced.message)
        XCTAssertTrue(synced.message.contains("den dieser Ordner nicht kennt"), synced.message)
        let c = devC.appendingPathComponent("Demo")
        try git(["config", "user.name", "Test"], in: c)
        try git(["config", "user.email", "test@example.invalid"], in: c)
        try "neu".write(to: c.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devC.path, machine: "a")
        XCTAssertFalse(parked.ok, parked.message)
        XCTAssertTrue(parked.message.contains("neuen Namen geben"), parked.message)
        XCTAssertFalse(parked.message.contains("Dann erst „Stand holen“"), parked.message)
        XCTAssertEqual(try git(["rev-parse", ref], in: remote), parkedBefore)

        // under another name the old state is fetched like any other machine's (the refused park kept its local
        // commit – dropped here, so the old state can be fast-forwarded)
        try git(["reset", "-q", "--hard", "origin/main"], in: c)
        let takenOver = GitSync.sync(project: project, projectsDir: devC.path, machine: "a-neu")
        XCTAssertTrue(takenOver.ok, takenOver.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: c), parkedBefore)
    }

    // MARK: rb rechner (RB-122)

    private func serverRefs(_ remote: URL) throws -> [String] {
        try git(["for-each-ref", "--format=%(refname)", "refs/relaybox/"], in: remote).split(separator: "\n").map(String.init)
    }

    func testParkedStatesMoveToTheNewNameAndTheNameIsCheckedFirst() throws {
        let (project, devA, a, devB, b, remote) = try twoClones()
        try git(["checkout", "-q", "-b", "feature/x"], in: a)
        try "auf x".write(to: a.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        try git(["checkout", "-q", "main"], in: a)
        try "auf main".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        let mainID = try git(["rev-parse", "refs/relaybox/alt/main"], in: remote)
        let featureID = try git(["rev-parse", "refs/relaybox/alt/feature%2Fx"], in: remote)

        XCTAssertEqual(try GitSync.parkedRefs(of: "alt", in: a.path).get().map(\.ref).sorted(),
                       ["refs/relaybox/alt/feature%2Fx", "refs/relaybox/alt/main"])
        XCTAssertEqual(try GitSync.parkedRefs(of: "neu", in: a.path).get().count, 0)
        XCTAssertEqual(try GitSync.moveParkedRefs(from: "alt", to: "neu", in: a.path).get(), GitSync.ParkMove(moved: 2, notOurs: 0))
        XCTAssertEqual(try serverRefs(remote).sorted(), ["refs/relaybox/neu/feature%2Fx", "refs/relaybox/neu/main"])
        XCTAssertEqual(try git(["rev-parse", "refs/relaybox/neu/main"], in: remote), mainID)
        XCTAssertEqual(try git(["rev-parse", "refs/relaybox/neu/feature%2Fx"], in: remote), featureID)
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/relaybox/alt/main"], cwd: a.path).ok, "old local ref gone")

        // parking again under the new name works (the remembered commit belongs to the branch, not to the name)
        try "mehr".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "neu").ok)
        // another machine syncs: no note about a state that „weicht ab“, the old name is gone there as well
        let synced = GitSync.sync(project: project, projectsDir: devB.path, machine: "b")
        XCTAssertTrue(synced.ok, synced.message)
        XCTAssertFalse(synced.message.contains("alt"), synced.message)
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/relaybox/alt/main"], cwd: b.path).ok)

        // a second machine that parks as „neu“: the name is taken – the base of the ✗ message of `rb rechner`
        XCTAssertFalse(try GitSync.parkedRefs(of: "neu", in: b.path).get().isEmpty)
    }

    func testStatesThisFolderDoesNotKnowStayUnderTheOldName() throws {
        let (project, devA, a, devB, b, remote) = try twoClones()
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "gleich").ok)
        let parkedByA = try git(["rev-parse", "refs/relaybox/gleich/main"], in: remote)
        // B carries the same name and gives itself a new one: A's work stays where it is
        _ = GitSync.sync(project: project, projectsDir: devB.path, machine: "gleich")
        XCTAssertEqual(try GitSync.moveParkedRefs(from: "gleich", to: "b", in: b.path).get(), GitSync.ParkMove(moved: 0, notOurs: 1))
        XCTAssertEqual(try git(["rev-parse", "refs/relaybox/gleich/main"], in: remote), parkedByA)
        XCTAssertEqual(try serverRefs(remote), ["refs/relaybox/gleich/main"])
    }

    /// Azure DevOps / TFS can't do `git push --atomic`: the states move in two steps (new ref, then old one deleted).
    func testParkedStatesMoveWithoutAtomicPush() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        try git(["config", "receive.advertiseAtomic", "false"], in: remote)
        try git(["checkout", "-q", "-b", "feature/x"], in: a)
        try "auf x".write(to: a.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        try git(["checkout", "-q", "main"], in: a)
        try "auf main".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        let mainID = try git(["rev-parse", "refs/relaybox/alt/main"], in: remote)

        // the server really refuses --atomic
        let atomic = GitSync.runGit(["push", "--atomic", "--dry-run", "origin", "\(mainID):refs/relaybox/probe/main"], cwd: a.path)
        XCTAssertFalse(atomic.ok)
        XCTAssertTrue(GitSync.atomicUnsupported(atomic.stderr), atomic.stderr)

        XCTAssertEqual(try GitSync.moveParkedRefs(from: "alt", to: "neu", in: a.path).get(), GitSync.ParkMove(moved: 2, notOurs: 0))
        XCTAssertEqual(try serverRefs(remote).sorted(), ["refs/relaybox/neu/feature%2Fx", "refs/relaybox/neu/main"])
        XCTAssertEqual(try git(["rev-parse", "refs/relaybox/neu/main"], in: remote), mainID)
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/relaybox/alt/main"], cwd: a.path).ok, "old local ref gone")
        XCTAssertTrue(GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/relaybox/neu/main"], cwd: a.path).ok)
    }

    /// Without `--atomic` and with a server that refuses deleting refs: both stay, and the result says so.
    /// A server like Azure DevOps without the permission to delete refs: no `--atomic`, deleting a ref is refused.
    private func refuseAtomicAndDeleting(_ remote: URL) throws {
        try git(["config", "receive.advertiseAtomic", "false"], in: remote)
        let hook = remote.appendingPathComponent("hooks/pre-receive")
        try """
            #!/bin/sh
            while read old new ref; do
              case "$new" in *[!0]*) ;; *) echo "TF401027: You need the Git 'ForcePush' permission to delete refs." >&2; exit 1 ;; esac
            done
            exit 0

            """.write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
    }

    func testParkedStatesStayUnderBothNamesWhenTheServerKeepsTheOldOnes() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        try refuseAtomicAndDeleting(remote)
        try "auf main".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)

        let move = try GitSync.moveParkedRefs(from: "alt", to: "neu", in: a.path).get()
        XCTAssertEqual(move.moved, 1)
        XCTAssertEqual(move.oldKept, 1)
        XCTAssertEqual(move.oldKeptReason, "TF401027: You need the Git 'ForcePush' permission to delete refs.")
        XCTAssertEqual(try serverRefs(remote).sorted(), ["refs/relaybox/alt/main", "refs/relaybox/neu/main"])
        XCTAssertEqual(GitSync.oldParkedRefsKeptMessage(new: "neu", old: "alt", reason: move.oldKeptReason),
                       "Die gesicherten Stände liegen jetzt unter „neu“; die alten unter „alt“ ließen sich nicht entfernen "
                        + "(TF401027: You need the Git 'ForcePush' permission to delete refs.).")
        XCTAssertEqual(GitSync.oldParkedRefsKeptMessage(new: "neu", old: "alt", reason: nil),
                       "Die gesicherten Stände liegen jetzt unter „neu“; die alten unter „alt“ ließen sich nicht entfernen.")
        XCTAssertTrue(GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/relaybox/neu/main"], cwd: a.path).ok)
    }

    func testMachineRenameSaysWhenTheOldStatesCouldNotBeRemoved() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        try refuseAtomicAndDeleting(remote)
        try "auf main".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        env.isolateConfig(at: tmp.appendingPathComponent("config"))
        let report = MachineRename.run(config: RelayboxConfig(poolPath: "/p", projectsDir: devA.path, machineName: "alt"),
                                       projects: [project], newName: "neu")
        XCTAssertNil(report.problem)
        XCTAssertFalse(report.hasFailures, "the states are under the new name – the old copies are no failure")
        XCTAssertEqual(report.projects.first?.outcome, .moved(1))
        XCTAssertEqual(report.projects.first?.oldKept, 1)
        XCTAssertEqual(report.projects.first?.oldKeptReason, "TF401027: You need the Git 'ForcePush' permission to delete refs.")
        XCTAssertEqual(try serverRefs(remote).sorted(), ["refs/relaybox/alt/main", "refs/relaybox/neu/main"])
    }

    func testProjectWithoutOriginHasNothingParked() throws {
        let dir = tmp.appendingPathComponent("ohne")
        try makeRepo(dir)
        XCTAssertEqual(try GitSync.parkedRefs(of: "a", in: dir.path).get().count, 0)
        XCTAssertEqual(try GitSync.moveParkedRefs(from: "a", to: "b", in: dir.path).get(), GitSync.ParkMove())
    }

    func testMachineRenameWritesOnlyTheNameAndMovesTheStates() throws {
        let realBefore = realConfigModificationDate()
        let (project, devA, a, devB, _, remote) = try twoClones()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        try "# von Hand\nPOOL=\"/p\"\nPROJECTS=\"~/code\"\nMACHINE=\"alt\"\n".write(to: file, atomically: true, encoding: .utf8)
        env.set("RELAYBOX_POOL", "/umgebung/pool")
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        let config = RelayboxConfig(poolPath: "/umgebung/pool", projectsDir: devA.path, machineName: "alt")
        let elsewhere = ProjectEntry(name: "Anderswo", remote: remote.path)

        var steps: [MachineRename.Step] = []
        let report = MachineRename.run(config: config, projects: [project, elsewhere], newName: " neu ") { steps.append($0) }
        XCTAssertNil(report.problem)
        XCTAssertFalse(report.nameWasCleaned)
        XCTAssertEqual(report.projects, [MachineRename.ProjectResult(name: "Demo", outcome: .moved(1)),
                                         MachineRename.ProjectResult(name: "Anderswo", outcome: .notHere)])
        XCTAssertFalse(report.projects.contains(where: \.nameUnchecked), "a reachable server checks the name")
        XCTAssertEqual(steps, [.checking(project: "Demo"), .renamed(name: "neu", cleaned: false), .moving(project: "Demo"),
                               .done(MachineRename.ProjectResult(name: "Demo", outcome: .moved(1))),
                               .done(MachineRename.ProjectResult(name: "Anderswo", outcome: .notHere))])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8),
                       "# von Hand\nPOOL=\"/p\"\nPROJECTS=\"~/code\"\nMACHINE=\"neu\"\n")
        XCTAssertEqual(try serverRefs(remote), ["refs/relaybox/neu/main"])

        // same name again: nothing to do
        let again = MachineRename.run(config: RelayboxConfig(poolPath: "/p", projectsDir: devA.path, machineName: "neu"),
                                      projects: [project], newName: "neu")
        XCTAssertTrue(again.unchanged)
        XCTAssertEqual(again.projects, [])

        // a name another machine parks under is refused, and nothing changes
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devB.path, machine: "b-rechner").ok)
        let taken = MachineRename.run(config: RelayboxConfig(poolPath: "/p", projectsDir: devA.path, machineName: "neu"),
                                      projects: [project], newName: "b rechner")
        XCTAssertEqual(taken.problem, .nameTaken(project: "Demo"))
        XCTAssertTrue(taken.nameWasCleaned)
        XCTAssertEqual(RelayboxConfig.loadFile()["MACHINE"], "neu")
        XCTAssertEqual(try serverRefs(remote).sorted(), ["refs/relaybox/b-rechner/main", "refs/relaybox/neu/main"])

        // nothing left of the name; `--von` only towards this machine's own name
        XCTAssertEqual(MachineRename.run(config: config, projects: [], newName: " . ").problem, .emptyName)
        XCTAssertEqual(MachineRename.run(config: config, projects: [], newName: "x", oldName: "neu").problem,
                       .notOwnName(current: "alt"))
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    func testMachineRenameFromAnOldNameOnlyMoves() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        try "POOL=\"/p\"\nMACHINE=\"neu\"\n".write(to: file, atomically: true, encoding: .utf8)
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "alt").ok)
        let config = RelayboxConfig(poolPath: "/p", projectsDir: devA.path, machineName: "neu")
        let report = MachineRename.run(config: config, projects: [project], newName: "neu", oldName: "alt")
        XCTAssertNil(report.problem)
        XCTAssertEqual(report.previous, "alt")
        XCTAssertEqual(report.projects, [MachineRename.ProjectResult(name: "Demo", outcome: .moved(1))])
        XCTAssertEqual(try serverRefs(remote), ["refs/relaybox/neu/main"])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "POOL=\"/p\"\nMACHINE=\"neu\"\n")
    }

    func testUnreachableServerIsReportedPerProject() throws {
        let (project, devA, a, _, _, _) = try twoClones()
        let file = tmp.appendingPathComponent("config")
        env.isolateConfig(at: file)
        try git(["remote", "set-url", "origin", tmp.appendingPathComponent("weg.git").path], in: a)
        let report = MachineRename.run(config: RelayboxConfig(poolPath: "/p", projectsDir: devA.path, machineName: "alt"),
                                       projects: [project], newName: "neu")
        XCTAssertNil(report.problem, "an unreachable server doesn't stop the rename")
        XCTAssertTrue(report.hasFailures)
        guard case .failed(let reason) = report.projects.first?.outcome else { return XCTFail("\(report.projects)") }
        XCTAssertTrue(reason.hasPrefix("Server nicht erreichbar ("), reason)
        XCTAssertEqual(report.projects.first?.nameUnchecked, true, "the project's line says the name wasn't checked there")
        XCTAssertEqual(RelayboxConfig.loadFile()["MACHINE"], "neu")
        XCTAssertNil(RelayboxConfig.loadFile()["POOL"], "no POOL written when the file had none")
    }

    /// A parked commit that a branch on the server contains can be overwritten: nothing gets lost.
    func testParkedCommitContainedInAServerBranchIsNoForeignWork() throws {
        let (project, devA, a, devB, b, remote) = try twoClones()
        try "von A".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devA.path, machine: "gleich").ok)
        try git(["push", "-q", "origin", "HEAD:refs/heads/seite"], in: a)
        XCTAssertTrue(GitSync.sync(project: project, projectsDir: devB.path, machine: "gleich").ok)
        try "von B".write(to: b.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devB.path, machine: "gleich")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["rev-parse", GitSync.parkRef(machine: "gleich", branch: "main")], in: remote),
                       try git(["rev-parse", "HEAD"], in: b))
    }

    func testParkingTwiceWithAmendInBetweenIsFine() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        let ref = GitSync.parkRef(machine: "A", branch: "main")
        try "eins".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let first = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(first.ok, first.message)
        try "zwei".write(to: a.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["commit", "-qa", "--amend", "-m", "umgeschrieben"], in: a)
        let second = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(second.ok, second.message)
        XCTAssertEqual(try git(["rev-parse", ref], in: remote), try git(["rev-parse", "HEAD"], in: a))
        XCTAssertEqual(try git(["config", "--local", "--get", "relaybox.main.parked"], in: a), try git(["rev-parse", "HEAD"], in: a))
    }

    func testParkRefusesAnUnfinishedMerge() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        try commit("f.txt", "basis", in: a)
        try git(["switch", "-q", "-c", "seite"], in: a)
        try commit("f.txt", "seite", in: a)
        try git(["switch", "-q", "main"], in: a)
        try commit("f.txt", "haupt", in: a)
        XCTAssertFalse(GitSync.runGit(["merge", "seite"], cwd: a.path).ok, "precondition: the merge stops with a conflict")
        XCTAssertTrue(GitSync.hasUnmergedPaths(in: a.path))

        let head = try git(["rev-parse", "HEAD"], in: a)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertFalse(parked.ok)
        XCTAssertTrue(parked.message.contains("Zusammenführen"), parked.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: a), head, "nothing committed")
        XCTAssertTrue(try git(["status", "--porcelain"], in: a).contains("UU f.txt"), "the conflict is still open")
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", GitSync.parkRef(machine: "A", branch: "main")], cwd: remote.path).ok,
                       "nothing pushed")

        // conflicts solved: the merge may be parked (and is closed by it)
        try "gelöst".write(to: a.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
        try git(["add", "f.txt"], in: a)
        XCTAssertFalse(GitSync.hasUnmergedPaths(in: a.path))
        let solved = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(solved.ok, solved.message)
        XCTAssertEqual(try git(["rev-list", "--parents", "-n", "1", "HEAD"], in: a).split(separator: " ").count, 3, "a merge commit")
    }

    func testParkCommitsAnOrdinaryDirtyWorkingCopy() throws {
        let (project, devA, a, _, _, _) = try twoClones()
        let head = try git(["rev-parse", "HEAD"], in: a)
        try "neu".write(to: a.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        XCTAssertFalse(GitSync.hasUnmergedPaths(in: a.path))
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertNotEqual(try git(["rev-parse", "HEAD"], in: a), head)
        XCTAssertEqual(try git(["status", "--porcelain"], in: a), "")
    }

    func testBrokenIndexIsNeverTakenForACleanWorkingCopy() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        try "neu".write(to: a.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        let index = URL(fileURLWithPath: try git(["rev-parse", "--absolute-git-dir"], in: a)).appendingPathComponent("index")
        try "kein Index".write(to: index, atomically: true, encoding: .utf8)
        if case .success = GitSync.dirtyState(in: a.path) { XCTFail("git status must fail on a broken index") }

        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertFalse(parked.ok, parked.message)
        XCTAssertTrue(parked.message.contains("ließ sich nicht prüfen"), parked.message)
        XCTAssertTrue(parked.message.hasSuffix("– nichts gesichert."), parked.message)
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", GitSync.parkRef(machine: "A", branch: "main")],
                                      cwd: remote.path).ok, "nothing pushed")

        let synced = GitSync.sync(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertFalse(synced.ok, synced.message)
        XCTAssertEqual(synced.issue, .other)
        XCTAssertTrue(synced.message.contains("ließ sich nicht prüfen"), synced.message)
        XCTAssertTrue(synced.message.hasSuffix("– nichts geholt."), synced.message)
    }

    // Windows: Dateirechte (posixPermissions 0) sperren dort nichts – ausgenommen.
    #if !os(Windows)
    func testUnreadableNewFileStopsParkWithGitsReason() throws {
        try XCTSkipIf(TestEnvironment.runsAsRoot, "root reads every file")
        let (project, devA, a, _, _, remote) = try twoClones()
        let head = try git(["rev-parse", "HEAD"], in: a)
        let secret = a.appendingPathComponent("geheim.txt")
        try "geheim".write(to: secret, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: secret.path) }

        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertFalse(parked.ok, parked.message)
        XCTAssertTrue(parked.message.hasPrefix("Demo: Konnte Stand nicht sichern – "), parked.message)
        XCTAssertTrue(parked.message.contains("geheim.txt"), parked.message)
        XCTAssertTrue(parked.message.contains("Permission denied"), parked.message)
        XCTAssertTrue(parked.message.hasSuffix("Es wurde nichts gesichert."), parked.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: a), head, "no commit")
        XCTAssertFalse(GitSync.runGit(["rev-parse", "--verify", "--quiet", GitSync.parkRef(machine: "A", branch: "main")],
                                      cwd: remote.path).ok, "nothing pushed")
    }
    #endif

    // MARK: Backlog mirror (`.relaybox/backlog.md`)

    private func makeRepo(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"], in: dir)
        try git(["config", "user.name", "Test"], in: dir)
        try git(["config", "user.email", "test@example.invalid"], in: dir)
        try commit("readme", "1", in: dir)
    }

    private func excludeFile(of dir: URL) throws -> String {
        let path = try git(["rev-parse", "--git-path", "info/exclude"], in: dir)
        let url = PathRules.isAbsolute(path) ? URL(fileURLWithPath: path) : dir.appendingPathComponent(path)
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func testBacklogMirrorIsExcludedInWorktree() throws {
        let dev = tmp.appendingPathComponent("dev")
        let main = dev.appendingPathComponent("Demo")
        try makeRepo(main)
        try git(["worktree", "add", "-q", "-b", "zweig", dev.appendingPathComponent("Zweig").path], in: main)
        let worktree = dev.appendingPathComponent("Zweig")
        XCTAssertTrue(GitSync.isGitProject(at: worktree.path))

        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "m")
        let project = ProjectEntry(name: "Zweig")
        try pool.createItem(project: "Zweig", title: "Erstes Vorhaben")
        pool.syncBacklogFile(project: project, projectsDir: dev.path)

        XCTAssertTrue(FileManager.default.fileExists(atPath: worktree.appendingPathComponent(".relaybox/backlog.md").path))
        XCTAssertTrue(try excludeFile(of: worktree).components(separatedBy: .newlines).contains(".relaybox/backlog.md"))
        XCTAssertEqual(try git(["status", "--porcelain"], in: worktree), "", "git itself must ignore the mirror")
        XCTAssertEqual(GitSync.gitDirtyCount(in: worktree.path), 0)

        // twice: the line is not added again
        pool.syncBacklogFile(project: project, projectsDir: dev.path)
        XCTAssertEqual(try excludeFile(of: worktree).components(separatedBy: .newlines).filter { $0 == ".relaybox/backlog.md" }.count, 1)
    }

    func testBacklogMirrorIsExcludedInNormalRepoAndSkipsPlainFolder() throws {
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        // a repository without `.git/info` (some tools don't create it): it is created
        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git/info"))
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "m")
        pool.syncBacklogFile(project: ProjectEntry(name: "Demo"), projectsDir: dev.path)
        let exclude = try String(contentsOf: repo.appendingPathComponent(".git/info/exclude"), encoding: .utf8)
        XCTAssertTrue(exclude.components(separatedBy: .newlines).contains(".relaybox/backlog.md"))
        XCTAssertEqual(try git(["status", "--porcelain"], in: repo), "")

        // a folder without git: no mirror (only git projects get one), no `.git` created
        let plain = dev.appendingPathComponent("Ohne")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        pool.syncBacklogFile(project: ProjectEntry(name: "Ohne"), projectsDir: dev.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.appendingPathComponent(".relaybox").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.appendingPathComponent(".git").path))
    }

    /// RF-95: under „Features“ the mirror names each feature's documentation in the project – so AI sessions find
    /// what is built already; a feature without one stays as before.
    func testBacklogMirrorNamesTheFeatureDocumentation() throws {
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "m")
        let documented = try pool.createFeature(project: "Demo", title: "Auswertung")
        let plain = try pool.createFeature(project: "Demo", title: "Anzeige")
        var item = try pool.createItem(project: "Demo", title: "Diagramm")
        item.featureID = documented.id
        try pool.saveItem(item)
        let mirror = repo.appendingPathComponent(".relaybox/backlog.md")
        func features() throws -> String {
            let text = try String(contentsOf: mirror, encoding: .utf8)
            let part = try XCTUnwrap(text.components(separatedBy: "## Features\n\n").last)
            // features made in the same second come in the order of their IDs: sorted by line
            return (part.components(separatedBy: "\n\n").first ?? "").components(separatedBy: "\n").sorted().joined(separator: "\n")
        }

        pool.syncBacklogFile(project: ProjectEntry(name: "Demo"), projectsDir: dev.path)
        XCTAssertEqual(try features(), "- **F-1 · Auswertung** (1 offen: V-1)\n- **F-2 · Anzeige** (0 offen)")

        let docDir = repo.appendingPathComponent("docs/features")
        try FileManager.default.createDirectory(at: docDir, withIntermediateDirectories: true)
        try Data(DocPaths.compose(kind: .feature, id: documented.id, stand: Date(), body: "# F-1 · Auswertung\n").utf8)
            .write(to: docDir.appendingPathComponent("F-1-auswertung.md"))
        pool.syncBacklogFile(project: ProjectEntry(name: "Demo"), projectsDir: dev.path)
        XCTAssertEqual(try features(), "- **F-1 · Auswertung** (1 offen: V-1) · Doku: docs/features/F-1-auswertung.md\n"
                       + "- **F-2 · Anzeige** (0 offen)")
        XCTAssertEqual(plain.tag, "F-2")
    }

    func testCommittedBacklogMirrorNeverCountsAsChange() throws {
        let remote = tmp.appendingPathComponent("remote.git")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)
        let devA = tmp.appendingPathComponent("A"), devB = tmp.appendingPathComponent("B")
        let a = devA.appendingPathComponent("Demo")
        try makeRepo(a)
        // an older version let the mirror slip into the repository
        try FileManager.default.createDirectory(at: a.appendingPathComponent(".relaybox"), withIntermediateDirectories: true)
        try commit(".relaybox/backlog.md", "alt", in: a)
        try git(["remote", "add", "origin", remote.path], in: a)
        try git(["push", "-q", "-u", "origin", "main"], in: a)

        let project = ProjectEntry(name: "Demo", remote: remote.path)
        XCTAssertTrue(GitSync.sync(project: project, projectsDir: devB.path, machine: "B").ok)
        let b = devB.appendingPathComponent("Demo")
        try git(["config", "user.name", "Test"], in: b)
        try git(["config", "user.email", "test@example.invalid"], in: b)

        // the mirror is rewritten locally: no change, no commit when parking
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "B")
        try pool.createItem(project: "Demo", title: "Neu")
        pool.syncBacklogFile(project: project, projectsDir: devB.path)
        XCTAssertNotEqual(try git(["status", "--porcelain"], in: b), "", "precondition: git sees the tracked mirror as modified")
        XCTAssertEqual(GitSync.gitDirtyCount(in: b.path), 0)
        let headBefore = try git(["rev-parse", "HEAD"], in: b)
        let parked = GitSync.park(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: b), headBefore, "park must not commit the mirror")

        // a real change next to it is committed without the mirror
        try "neu".write(to: b.appendingPathComponent("datei"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitSync.gitDirtyCount(in: b.path), 1)
        XCTAssertTrue(GitSync.park(project: project, projectsDir: devB.path, machine: "B").ok)
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"], in: b), "datei")
        try git(["reset", "-q", "--hard", headBefore], in: b)
        pool.syncBacklogFile(project: project, projectsDir: devB.path)

        // sync fast-forwards in spite of the locally rewritten mirror – even when the incoming commit changes it too
        try commit(".relaybox/backlog.md", "von A", in: a)
        try git(["push", "-q", "origin", "main"], in: a)
        let synced = GitSync.sync(project: project, projectsDir: devB.path, machine: "B")
        XCTAssertTrue(synced.ok, synced.message)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], in: b), try git(["rev-parse", "HEAD"], in: a))
    }

    /// The usual state: the mirror was written (and is ignored through `info/exclude`) – park must still save the rest.
    func testParkSavesChangesNextToTheIgnoredBacklogMirror() throws {
        let (project, devA, a, _, _, remote) = try twoClones()
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "A")
        try pool.createItem(project: "Demo", title: "Neu")
        pool.syncBacklogFile(project: project, projectsDir: devA.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.appendingPathComponent(".relaybox/backlog.md").path))
        try "neu".write(to: a.appendingPathComponent("datei"), atomically: true, encoding: .utf8)
        let before = try git(["rev-parse", "HEAD"], in: a)

        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["rev-list", "--count", "\(before)..HEAD"], in: a), "1", "exactly one new commit")
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"], in: a), "datei", "the mirror is not in it")
        XCTAssertEqual(try git(["rev-parse", GitSync.parkRef(machine: "A", branch: "main")], in: remote),
                       try git(["rev-parse", "HEAD"], in: a))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.appendingPathComponent(".relaybox/backlog.md").path))
    }

    func testParkSavesChangesNextToTheBacklogMirrorInAWorktree() throws {
        let (_, devA, a, _, _, remote) = try twoClones()
        try git(["worktree", "add", "-q", "-b", "zweig", devA.appendingPathComponent("Zweig").path], in: a)
        let worktree = devA.appendingPathComponent("Zweig")
        let project = ProjectEntry(name: "Zweig", remote: remote.path)
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "A")
        try pool.createItem(project: "Zweig", title: "Neu")
        pool.syncBacklogFile(project: project, projectsDir: devA.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: worktree.appendingPathComponent(".relaybox/backlog.md").path))
        try "neu".write(to: worktree.appendingPathComponent("datei"), atomically: true, encoding: .utf8)
        let before = try git(["rev-parse", "HEAD"], in: worktree)

        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["rev-list", "--count", "\(before)..HEAD"], in: worktree), "1")
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"], in: worktree), "datei")
        XCTAssertEqual(try git(["rev-parse", GitSync.parkRef(machine: "A", branch: "zweig")], in: remote),
                       try git(["rev-parse", "HEAD"], in: worktree))
    }

    /// A mirror that isn't ignored (no exclude line) is left out of the commit as well.
    func testParkLeavesAnUnignoredBacklogMirrorOut() throws {
        let (project, devA, a, _, _, _) = try twoClones()
        try FileManager.default.createDirectory(at: a.appendingPathComponent(".relaybox"), withIntermediateDirectories: true)
        try "spiegel".write(to: a.appendingPathComponent(".relaybox/backlog.md"), atomically: true, encoding: .utf8)
        try "neu".write(to: a.appendingPathComponent("datei"), atomically: true, encoding: .utf8)
        let parked = GitSync.park(project: project, projectsDir: devA.path, machine: "A")
        XCTAssertTrue(parked.ok, parked.message)
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"], in: a), "datei")
        XCTAssertFalse(GitSync.runGit(["ls-files", "--error-unmatch", "--", ".relaybox/backlog.md"], cwd: a.path).ok)
    }

    func testFailedCloneNamesTheCauseNotGitsAdvice() throws {
        let missing = ProjectEntry(name: "Weg", remote: tmp.appendingPathComponent("gibtsnicht.git").path)
        let r = GitSync.sync(project: missing, projectsDir: tmp.appendingPathComponent("C").path, machine: "C")
        XCTAssertFalse(r.ok)
        XCTAssertTrue(r.message.contains("gibtsnicht.git"), r.message)  // the cause names the address (wording depends on git)
        XCTAssertFalse(r.message.contains("repository exists"), r.message)

        // GitHub over SSH: its own ERROR line wins over git's fatal/advice lines
        let ssh = """
            Cloning into 'old'...
            ERROR: Repository not found.
            fatal: Could not read from remote repository.

            Please make sure you have the correct access rights
            and the repository exists.
            """
        XCTAssertEqual(GitSync.errorReason(ssh), "Repository not found.")
        XCTAssertEqual(GitSync.errorReason("Cloning into 'x'...\nremote: Repository not found.\nfatal: repository 'https://github.com/a/b.git/' not found\n"),
                       "repository 'https://github.com/a/b.git/' not found")
        XCTAssertEqual(GitSync.errorReason("Cloning into 'x'...\nsomething odd\n"), "something odd")
        XCTAssertEqual(GitSync.errorReason("", exitCode: 128), "Fehler 128")
        // a missing login, in all of git's wordings
        XCTAssertEqual(GitSync.errorReason("fatal: could not read Username for 'https://x': terminal prompts disabled"),
                       "Anmeldung beim Git-Server nötig")
        XCTAssertEqual(GitSync.errorReason("fatal: could not read Password for 'https://u@x': Device not configured"),
                       "Anmeldung beim Git-Server nötig")
        XCTAssertEqual(GitSync.errorReason("remote: Invalid username or token.\nfatal: Authentication failed for 'https://x/'"),
                       "Anmeldung beim Git-Server nötig")
        XCTAssertEqual(GitSync.errorReason("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository."),
                       "Anmeldung beim Git-Server nötig")
    }

    /// Error texts of git, GitHub and Azure DevOps / TFS, word for word: the reason, a missing login, a server that
    /// can't be reached.
    func testErrorTextsOfForeignGitServers() {
        struct Case { let stderr: String; let reason: String; let login: Bool; let unreachable: Bool }
        let cases: [Case] = [
            // Azure DevOps: branch policy – the server's reason, not git's „failed to push some refs“
            Case(stderr: """
                To https://dev.azure.com/firma/wetterstation/_git/wetterstation
                 ! [remote rejected] main -> main (TF402455: Pushes to this branch are not permitted; you must use a pull request to update this branch.)
                error: failed to push some refs to 'https://dev.azure.com/firma/wetterstation/_git/wetterstation'
                """,
                 reason: "TF402455: Pushes to this branch are not permitted; you must use a pull request to update this branch.",
                 login: false, unreachable: false),
            // a TF line of the server wins over the rest
            Case(stderr: """
                remote: TF401027: You need the Git 'GenericContribute' permission to perform this action.
                fatal: unable to access 'https://tfs.example.ts.net/tfs/Sammlung/_git/wetterstation/': The requested URL returned error: 500
                """,
                 reason: "TF401027: You need the Git 'GenericContribute' permission to perform this action.", login: false, unreachable: false),
            Case(stderr: "remote: error: TF402455: Pushes to this branch are not permitted.\nerror: failed to push some refs to 'x'",
                 reason: "TF402455: Pushes to this branch are not permitted.", login: false, unreachable: false),
            // a plain git hook
            Case(stderr: " ! [remote rejected] relaybox/backlog -> relaybox/backlog (pre-receive hook declined)\nerror: failed to push some refs to '/srv/x.git'",
                 reason: "pre-receive hook declined", login: false, unreachable: false),
            // GitHub: protected branch
            Case(stderr: """
                remote: error: GH006: Protected branch update failed for refs/heads/main.
                To https://github.com/anna/wetterstation.git
                 ! [remote rejected] main -> main (protected branch hook declined)
                error: failed to push some refs to 'https://github.com/anna/wetterstation.git'
                """,
                 reason: "protected branch hook declined", login: false, unreachable: false),
            // missing login: HTTP 401/403 and the Azure DevOps codes
            Case(stderr: "fatal: unable to access 'https://dev.azure.com/firma/x/_git/x/': The requested URL returned error: 401",
                 reason: GitSync.loginReason, login: true, unreachable: false),
            Case(stderr: "remote: Permission to anna/wetterstation.git denied to ben.\nfatal: unable to access 'https://github.com/anna/wetterstation.git/': The requested URL returned error: 403",
                 reason: GitSync.loginReason, login: true, unreachable: false),
            Case(stderr: "remote: TF400813: The user 'Anna' is not authorized to access this resource.\nfatal: Authentication failed for 'https://tfs.example.ts.net/'",
                 reason: GitSync.loginReason, login: true, unreachable: false),
            Case(stderr: "remote: TF401019: The Git repository with name or identifier wetterstation does not exist or you do not have permissions for the operation you are attempting.\nfatal: repository 'https://dev.azure.com/firma/x/_git/wetterstation/' not found",
                 reason: GitSync.loginReason, login: true, unreachable: false),
            // not reachable (VPN off, no network)
            Case(stderr: "fatal: unable to access 'https://tfs.example.ts.net/tfs/Sammlung/_git/wetterstation/': Could not resolve host: tfs.example.ts.net",
                 reason: "unable to access 'https://tfs.example.ts.net/tfs/Sammlung/_git/wetterstation/': Could not resolve host: tfs.example.ts.net",
                 login: false, unreachable: true),
            Case(stderr: "fatal: unable to access 'https://10.0.0.5/x.git/': Failed to connect to 10.0.0.5 port 443 after 75003 ms: Couldn't connect to server",
                 reason: "unable to access 'https://10.0.0.5/x.git/': Failed to connect to 10.0.0.5 port 443 after 75003 ms: Couldn't connect to server",
                 login: false, unreachable: true),
            Case(stderr: "ssh: connect to host bauserver port 22: Operation timed out\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.",
                 reason: "Could not read from remote repository.", login: false, unreachable: true),
            Case(stderr: "ssh: connect to host bauserver port 22: Connection timed out\nfatal: Could not read from remote repository.",
                 reason: "Could not read from remote repository.", login: false, unreachable: true),
            Case(stderr: "ssh: connect to host bauserver port 22: Network is unreachable\nfatal: Could not read from remote repository.",
                 reason: "Could not read from remote repository.", login: false, unreachable: true),
            Case(stderr: "fatal: unable to access 'https://tfs.example.ts.net/x/': Recv failure: Connection reset by peer",
                 reason: "unable to access 'https://tfs.example.ts.net/x/': Recv failure: Connection reset by peer", login: false, unreachable: true),
            // the server answered: an HTTP status or a certificate problem is no „not reachable“
            Case(stderr: "fatal: unable to access 'https://tfs.example.ts.net/x/': The requested URL returned error: 503",
                 reason: "unable to access 'https://tfs.example.ts.net/x/': The requested URL returned error: 503", login: false, unreachable: false),
            Case(stderr: "fatal: unable to access 'https://tfs.example.ts.net/x/': SSL certificate problem: unable to get local issuer certificate",
                 reason: "unable to access 'https://tfs.example.ts.net/x/': SSL certificate problem: unable to get local issuer certificate",
                 login: false, unreachable: false),
            // a refused ssh connection: the server is there – and a rejected push that isn't the server's
            Case(stderr: "ssh: connect to host bauserver port 22: Connection refused\nfatal: Could not read from remote repository.",
                 reason: "Could not read from remote repository.", login: false, unreachable: false),
            Case(stderr: " ! [rejected]        main -> main (fetch first)\nerror: failed to push some refs to 'x'",
                 reason: "failed to push some refs to 'x'", login: false, unreachable: false),
        ]
        for c in cases {
            XCTAssertEqual(GitSync.errorReason(c.stderr), c.reason, c.stderr)
            XCTAssertEqual(GitSync.isLoginProblem(c.stderr), c.login, c.stderr)
            XCTAssertEqual(GitSync.isUnreachable(c.stderr), c.unreachable, c.stderr)
        }
        XCTAssertTrue(GitSync.atomicUnsupported("fatal: the receiving end does not support --atomic push"))
        XCTAssertTrue(GitSync.atomicUnsupported("fatal: die Gegenseite unterstützt keinen --atomic Push"))
        XCTAssertFalse(GitSync.atomicUnsupported(" ! [rejected] x -> y (atomic push failed)"))
    }

    /// A server that can't be reached (the „server“ is a stand-in for ssh that fails like a missing VPN – no network):
    /// `sync` and `park` say so in one sentence, git's words go to the terminal line only.
    func testUnreachableServerIsReportedInPlainWords() throws {
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        try git(["remote", "add", "origin", "ssh://git@bauserver.invalid/demo.git"], in: repo)
        try git(["config", "core.sshCommand",
                 "sh -c 'echo \"ssh: connect to host bauserver.invalid port 22: Operation timed out\" >&2; exit 255'"], in: repo)
        let project = ProjectEntry(name: "Demo", remote: "ssh://git@bauserver.invalid/demo.git")

        let sync = GitSync.sync(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertFalse(sync.ok)
        XCTAssertEqual(sync.message, "Demo: Der Git-Server ist nicht erreichbar (VPN an?).")
        XCTAssertEqual(sync.issue, .unreachable)
        XCTAssertEqual(sync.techHint, "Meldung von git: Could not read from remote repository.")

        let park = GitSync.park(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertFalse(park.ok)
        XCTAssertEqual(park.message, "Demo: Der Git-Server ist nicht erreichbar (VPN an?).")
        XCTAssertEqual(park.issue, .unreachable)
    }

    func testRunGitTakesAnOwnTimeLimit() throws {
        let start = Date()
        let r = GitSync.runGit(["-c", "alias.warte=!sleep 30", "warte"], cwd: tmp.path, timeout: 1)
        XCTAssertTrue(r.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 15)
        // without one, a local call has no limit
        XCTAssertNil(GitSync.networkTimeout(for: ["status"]))
        XCTAssertTrue(GitSync.runGit(["--version"], cwd: tmp.path).ok)
    }

    /// A project whose server wants a login: `sync` and `park` say so in plain words, give the terminal line and
    /// `needsLogin` for the app. The „server“ is a stand-in for ssh that refuses like GitHub does (no network).
    func testMissingLoginIsReportedInPlainWords() throws {
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        try git(["remote", "add", "origin", "ssh://git@example.invalid/demo.git"], in: repo)
        try git(["config", "core.sshCommand", "sh -c 'echo \"git@example.invalid: Permission denied (publickey).\" >&2; exit 255'"], in: repo)
        let project = ProjectEntry(name: "Demo", remote: "ssh://git@example.invalid/demo.git")

        let sync = GitSync.sync(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertFalse(sync.ok)
        XCTAssertEqual(sync.message, "Demo: Abholen fehlgeschlagen (Anmeldung beim Git-Server nötig).")
        XCTAssertEqual(sync.issue, .needsLogin)
        XCTAssertEqual(sync.techHint, GitSync.loginTechHint)

        let park = GitSync.park(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertFalse(park.ok)
        XCTAssertTrue(park.message.contains("(Anmeldung beim Git-Server nötig)"), park.message)
        XCTAssertEqual(park.issue, .needsLogin)
        XCTAssertEqual(park.techHint, GitSync.loginTechHint)
    }

    /// A server that takes the connection and never answers: the call is ended after the limit and `sync`/`park`
    /// say so (the limit shortened through the internal test switch).
    func testServerThatNeverAnswersIsCutOff() throws {
        let env = TestEnvironment()
        defer { env.restore() }
        env.set("RELAYBOX_TEST_GIT_TIMEOUT", "1")
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        try git(["remote", "add", "origin", "ssh://git@example.invalid/demo.git"], in: repo)
        // `exec`: the stand-in is the process git started, so it goes when git is ended
        try git(["config", "core.sshCommand", "sh -c 'exec sleep 30'"], in: repo)
        let project = ProjectEntry(name: "Demo", remote: "ssh://git@example.invalid/demo.git")

        var start = Date()
        let sync = GitSync.sync(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertFalse(sync.ok)
        XCTAssertEqual(sync.message, "Demo: Abholen abgebrochen – der Git-Server hat 1 Sekunde lang nicht fertig geantwortet. "
            + "Netz prüfen und nochmal versuchen.")
        XCTAssertEqual(sync.issue, .other)

        start = Date()
        let park = GitSync.park(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertFalse(park.ok)
        XCTAssertTrue(park.message.hasPrefix("Demo: Sichern abgebrochen – der Git-Server hat 1 Sekunde lang"), park.message)
    }

    /// „Abbrechen“ in the app while a server never answers: the running git call ends at once, `sync`/`park` say
    /// „abgebrochen“ with `.cancelled`, and until the group is let go again no further call of it starts.
    func testCancelStopsAHangingServer() throws {
        let dev = tmp.appendingPathComponent("dev")
        let repo = dev.appendingPathComponent("Demo")
        try makeRepo(repo)
        try git(["remote", "add", "origin", "ssh://git@example.invalid/demo.git"], in: repo)
        try git(["config", "core.sshCommand", "sh -c 'exec sleep 30'"], in: repo)
        let project = ProjectEntry(name: "Demo", remote: "ssh://git@example.invalid/demo.git")
        defer { Shell.resetCancel(group: GitSync.networkCancelGroup) }

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { Shell.cancel(group: GitSync.networkCancelGroup) }
        let start = Date()
        let sync = GitSync.sync(project: project, projectsDir: dev.path, machine: "A")
        // on Linux the end of a child ended by a signal is seen later (as with the time limit): more room there
        #if os(macOS)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        #else
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        #endif
        XCTAssertFalse(sync.ok)
        XCTAssertEqual(sync.message, "Demo: abgebrochen.")
        XCTAssertEqual(sync.issue, .cancelled)

        // still cancelled: parking doesn't even ask the server
        let parkStart = Date()
        let park = GitSync.park(project: project, projectsDir: dev.path, machine: "A")
        XCTAssertLessThan(Date().timeIntervalSince(parkStart), 2)
        XCTAssertEqual(park.message, "Demo: abgebrochen.")
        XCTAssertEqual(park.issue, .cancelled)
        // local git calls aren't in the group
        XCTAssertTrue(GitSync.runGit(["status", "--porcelain"], cwd: repo.path).ok)
    }

    // MARK: Project folders from the pool

    /// A bare remote with one commit on main.
    private func bareRemote(_ name: String = "remote.git") throws -> URL {
        let remote = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)
        let src = tmp.appendingPathComponent("src-\(name)")
        try makeRepo(src)
        try git(["remote", "add", "origin", remote.path], in: src)
        try git(["push", "-q", "-u", "origin", "main"], in: src)
        return remote
    }

    /// `rb status` „Stand“: ahead/behind against the upstream, and whether there is one at all.
    func testStatusKnowsUpstreamAndAhead() throws {
        let remote = try bareRemote()
        let dev = tmp.appendingPathComponent("dev")
        try FileManager.default.createDirectory(at: dev, withIntermediateDirectories: true)
        try git(["clone", "-q", remote.path, dev.appendingPathComponent("Demo").path], in: tmp)
        let demo = dev.appendingPathComponent("Demo")
        try git(["config", "user.name", "Test"], in: demo)
        try git(["config", "user.email", "test@example.invalid"], in: demo)
        let project = ProjectEntry(name: "Demo", remote: remote.path)
        var st = GitSync.status(of: project, projectsDir: dev.path)
        XCTAssertTrue(st.hasUpstream)
        XCTAssertEqual(st.aheadCount, 0)
        try commit("neu", "x", in: demo)
        st = GitSync.status(of: project, projectsDir: dev.path)
        XCTAssertEqual(st.aheadCount, 1)
        XCTAssertEqual(StatusRow.stateText(ahead: st.aheadCount, behind: st.behindCount, hasUpstream: st.hasUpstream), "1 voraus")

        try makeRepo(dev.appendingPathComponent("Lokal"))
        let local = GitSync.status(of: ProjectEntry(name: "Lokal"), projectsDir: dev.path)
        XCTAssertTrue(local.existsLocally)
        XCTAssertFalse(local.hasUpstream)
        XCTAssertFalse(GitSync.status(of: ProjectEntry(name: "Fehlt"), projectsDir: dev.path).hasUpstream)
    }

    func testPathWithDotDotFromThePoolIsInvalid() throws {
        let remote = try bareRemote()
        let dev = tmp.appendingPathComponent("dev")
        let project = ProjectEntry(name: "Fremd", remote: remote.path, relativePath: "../outside/fake")
        XCTAssertTrue(project.hasUnsafePath)
        XCTAssertFalse(ProjectEntry(name: "Gut", relativePath: "Kunde/..x/App").hasUnsafePath)
        let r = GitSync.sync(project: project, projectsDir: dev.path, machine: "m")
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.message, "Fremd: Der Ordner im Pool ist ungültig („../outside/fake“) – bitte das Projekt mit „rb projekt add <Pfad>“ neu aufnehmen.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("outside").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dev.path), "nothing created")

        // an existing folder behind `..` isn't used either
        try makeRepo(tmp.appendingPathComponent("outside/fake"))
        let park = GitSync.park(project: project, projectsDir: dev.path, machine: "m")
        XCTAssertFalse(park.ok)
        XCTAssertTrue(park.message.contains("ungültig"), park.message)
        XCTAssertFalse(GitSync.status(of: project, projectsDir: dev.path).existsLocally)
    }

    // Windows: symbolische Links brauchen dort Sonderrechte – ausgenommen.
    #if !os(Windows)
    func testCloneOnlyInsideTheProjectsFolder() throws {
        let remote = try bareRemote()
        let dev = tmp.appendingPathComponent("dev")
        let outside = tmp.appendingPathComponent("outside/abs-ziel")
        let project = ProjectEntry(name: "Abs", remote: remote.path, relativePath: outside.path)
        XCTAssertFalse(project.isInsideProjectsDir(dev.path))
        let r = GitSync.sync(project: project, projectsDir: dev.path, machine: "m")
        XCTAssertFalse(r.ok)
        XCTAssertTrue(r.message.hasPrefix("Abs: Liegt auf diesem Rechner nicht vor. Der Pool nennt dafür einen Ordner außerhalb des Projekte-Ordners ("), r.message)
        XCTAssertTrue(r.message.contains("dorthin holt Relaybox nichts von selbst"), r.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("outside").path), "nothing cloned, no folder created")

        // cloned there by hand: used as before
        try git(["clone", "-q", remote.path, outside.path], in: tmp)
        let again = GitSync.sync(project: project, projectsDir: dev.path, machine: "m")
        XCTAssertTrue(again.ok, again.message)
        XCTAssertTrue(GitSync.status(of: project, projectsDir: dev.path).existsLocally)

        // inside the projects folder (relative path or name) it clones as before
        let inside = ProjectEntry(name: "Innen", remote: remote.path, relativePath: "Kunde/Innen")
        XCTAssertTrue(inside.isInsideProjectsDir(dev.path))
        XCTAssertTrue(GitSync.sync(project: inside, projectsDir: dev.path, machine: "m").ok)
        XCTAssertTrue(GitSync.isGitProject(at: dev.appendingPathComponent("Kunde/Innen").path))
        XCTAssertTrue(ProjectEntry(name: "X").isInsideProjectsDir(dev.path))
        // the same folder written through a symlink (macOS: /var → /private/var) still counts as inside
        let link = tmp.appendingPathComponent("dev-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dev)
        XCTAssertTrue(ProjectEntry(name: "X", relativePath: dev.path + "/Neu/X").isInsideProjectsDir(link.path))
        XCTAssertTrue(ProjectEntry(name: "X", relativePath: link.path + "/./Neu/X").isInsideProjectsDir(dev.path))
        XCTAssertFalse(ProjectEntry(name: "X", relativePath: dev.path).isInsideProjectsDir(dev.path), "the projects folder itself isn't inside")
    }
    #endif

    func testGitAddressStartingWithDashIsRefusedBeforeCloning() throws {
        let dev = tmp.appendingPathComponent("dev")
        let marker = tmp.appendingPathComponent("PWNED")
        let project = ProjectEntry(name: "Evil", remote: "--upload-pack=touch \(marker.path)")
        let r = GitSync.sync(project: project, projectsDir: dev.path, machine: "m")
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.message, "Evil: Die Git-Adresse im Pool ist ungültig („--upload-pack=touch \(marker.path)“).")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dev.path), "no folder created")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))

        // an ordinary address still clones (with `--` before it)
        let remote = try bareRemote()
        XCTAssertTrue(GitSync.sync(project: ProjectEntry(name: "Gut", remote: remote.path), projectsDir: dev.path, machine: "m").ok)
        XCTAssertTrue(GitSync.isGitProject(at: dev.appendingPathComponent("Gut").path))
    }

    func testBacklogMirrorOnlyGoesIntoGitProjects() throws {
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "m")
        let plain = tmp.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        pool.syncBacklogFile(project: ProjectEntry(name: "Plain", relativePath: plain.path), projectsDir: tmp.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.appendingPathComponent(".relaybox").path))

        let repo = tmp.appendingPathComponent("dev/Repo")
        try makeRepo(repo)
        pool.syncBacklogFile(project: ProjectEntry(name: "Repo"), projectsDir: tmp.appendingPathComponent("dev").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".relaybox/backlog.md").path))

        // behind `..`: nothing, even in a git folder
        pool.syncBacklogFile(project: ProjectEntry(name: "Repo", relativePath: "../dev/Repo2"), projectsDir: tmp.appendingPathComponent("dev").path)
        try makeRepo(tmp.appendingPathComponent("dev/Repo2"))
        pool.syncBacklogFile(project: ProjectEntry(name: "Repo2", relativePath: "../dev/Repo2"), projectsDir: tmp.appendingPathComponent("dev").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("dev/Repo2/.relaybox").path))
    }

    // MARK: files the sync service keeps only online (RF-2)

    /// Makes every pool path whose last part is in `names` lie only online at `service`.
    private func onlineOnly(_ names: Set<String>, _ service: OnDemandService = .kDrive) {
        PoolFile.presenceOverride = { names.contains($0.lastPathComponent) ? .onlineOnly(service) : nil }
    }

    private func assertNotLocal(_ file: String, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { error in
            guard case TaskPool.PoolError.notLocal(file, _) = error else { return XCTFail("\(error)", line: line) }
        }
    }

    func testOnlineOnlyItemIsCountedNotShownAndNotWritten() throws {
        for service in [OnDemandService.kDrive, .other(name: nil)] {
            let pool = TaskPool(poolPath: tmp.appendingPathComponent(UUID().uuidString).path, machineName: "m")
            let items = try (1...3).map { try pool.createItem(project: "demo", title: "V\($0)") }
            let away = items[1]
            let file = pool.rootURL.appendingPathComponent("projects/demo/tasks/\(away.id).json")
            let before = try Data(contentsOf: file)
            onlineOnly(["\(away.id).json"], service)

            let scan = pool.scanItems(project: "demo")
            XCTAssertEqual(scan.items.count, 2)
            XCTAssertEqual(scan.notLocal, ["\(away.id).json"])
            XCTAssertEqual(scan.service, service)
            XCTAssertTrue(scan.unreadable.isEmpty)
            assertNotLocal("\(away.id).json") { _ = try pool.update(id: away.id, project: "demo") { $0.title = "geändert" } }
            XCTAssertEqual(try Data(contentsOf: file), before)
            // its number is unknown: no new number, no renumbering, no moving in
            assertNotLocal("\(away.id).json") { _ = try pool.createItem(project: "demo", title: "Neu") }
            assertNotLocal("\(away.id).json") { _ = try pool.renumberDuplicates(project: "demo") }
            let idea = try pool.createItem(project: nil, title: "Idee")
            assertNotLocal("\(away.id).json") { _ = try pool.moveItem(id: idea.id, from: nil, to: "demo") }
            XCTAssertEqual(pool.loadItems(project: nil).map(\.id), [idea.id], "the idea stays in the inbox")
            PoolFile.presenceOverride = nil
            XCTAssertEqual(pool.loadItems(project: "demo").count, 3)
        }
    }

    func testOnlineOnlyProjectListIsNeverNoProjects() throws {
        for service in [OnDemandService.iCloud, .other(name: nil)] {
            PoolFile.presenceOverride = nil
            let pool = TaskPool(poolPath: tmp.appendingPathComponent(UUID().uuidString).path, machineName: "m")
            try pool.addProject(ProjectEntry(name: "A"))
            let conf = pool.rootURL.appendingPathComponent("projects.conf")
            let before = try Data(contentsOf: conf)
            onlineOnly(["projects.conf"], service)
            assertNotLocal("projects.conf") { _ = try pool.readProjects() }
            assertNotLocal("projects.conf") { try pool.addProject(ProjectEntry(name: "B")) }
            XCTAssertEqual(pool.projectsProblem(), PoolPresenceNotice.projectListNotLocal(service: service))
            XCTAssertEqual(try Data(contentsOf: conf), before)
        }
    }

    func testProjectListThatDoesntAnswerIsNeverNoProjects() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.addProject(ProjectEntry(name: "A"))
        let conf = tmp.appendingPathComponent("projects.conf")
        let before = try Data(contentsOf: conf)
        PoolFile.limitOverride = 0.2
        env.set(PoolFile.readPauseVariable, "1")
        PoolFile.resetReaderForTests()
        XCTAssertThrowsError(try pool.readProjects()) { error in
            guard case TaskPool.PoolError.timedOut = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(PoolFile.stalled)
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "B")))
        XCTAssertEqual(pool.projectsProblem(), "Der Pool antwortet nicht: „projects.conf“ ließ sich in 5 Sekunden nicht lesen.")
        XCTAssertEqual(try Data(contentsOf: conf), before)
        // items that can't be looked at in time give no number either
        XCTAssertThrowsError(try pool.createItem(project: "A", title: "Neu"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("projects/A/tasks").path))
    }

    func testOnlyANextcloudPlaceholderOfTheProjectList() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try Data().write(to: tmp.appendingPathComponent("projects.conf.nextcloud"))
        XCTAssertThrowsError(try pool.readProjects()) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .nextcloud) = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "A")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("projects.conf").path))
    }

    func testProjectListOfZeroBytesOrNothingIsNotLoadedYet() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let conf = tmp.appendingPathComponent("projects.conf")
        for content in [Data(repeating: 0, count: 64), Data()] {
            try content.write(to: conf)
            XCTAssertThrowsError(try pool.readProjects()) { error in
                guard case TaskPool.PoolError.unreadable("projects.conf", PoolFile.notFullyLoadedReason) = error else {
                    return XCTFail("\(error)")
                }
            }
            XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "A")))
            XCTAssertEqual(try Data(contentsOf: conf), content)
        }
    }

    func testOnlineOnlySettingsAreNotWritten() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.updateOrganization { $0.categories = [ProjectCategory(name: "K", projects: [])] }
        let file = tmp.appendingPathComponent("organize.json")
        let before = try Data(contentsOf: file)
        onlineOnly(["organize.json"])
        assertNotLocal("organize.json") { try pool.updateOrganization { $0.categories = [] } }
        XCTAssertEqual(pool.loadOrganization().categories, [], "shown with the defaults")
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testOnlineOnlyTasksFolderIsNotListedAndGetsNoNumberOne() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        _ = try pool.createItem(project: "demo", title: "Eins")
        onlineOnly(["tasks"], .dropbox)
        let scan = pool.scanItems(project: "demo")
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertEqual(scan.notLocal, ["tasks"])
        XCTAssertEqual(scan.service, .dropbox)
        assertNotLocal("tasks") { _ = try pool.createItem(project: "demo", title: "Zwei") }
        PoolFile.presenceOverride = nil
        XCTAssertEqual(pool.loadItems(project: "demo").map(\.tag), ["V-1"])
    }

    func testItemOfZeroBytesBlocksNumbersWhileItIsThere() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let a = try pool.createItem(project: "demo", title: "A")
        var b = try pool.createItem(project: "demo", title: "B")
        b.number = a.number  // a double number that would be renumbered
        try pool.saveItem(b)
        let dir = try tasksDir("demo")
        let zeros = dir.appendingPathComponent("platzhalter.json")
        try Data(repeating: 0, count: 300).write(to: zeros)

        let scan = pool.scanItems(project: "demo")
        XCTAssertEqual(scan.unreadable, ["platzhalter.json"])
        XCTAssertTrue(scan.notLocal.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertThrowsError(try pool.createItem(project: "demo", title: "Neu"))
        XCTAssertThrowsError(try pool.renumberDuplicates(project: "demo"))
        let idea = try pool.createItem(project: nil, title: "Idee")
        XCTAssertThrowsError(try pool.moveItem(id: idea.id, from: nil, to: "demo"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), files, "no file came or went")
        XCTAssertEqual(pool.loadItems(project: "demo").compactMap(\.number), [1, 1], "no number changed")

        try FileManager.default.removeItem(at: zeros)
        XCTAssertEqual(try pool.renumberDuplicates(project: "demo").count, 1)
    }

    func testOnlyANextcloudPlaceholderOfTheMoveMarkerRefusesWriting() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try Data().write(to: tmp.appendingPathComponent("UMGEZOGEN.json.nextcloud"))
        assertNotLocal("UMGEZOGEN.json") { try pool.addProject(ProjectEntry(name: "A")) }
        assertNotLocal("UMGEZOGEN.json") { _ = try pool.createItem(project: nil, title: "Idee") }
        XCTAssertNotNil(pool.writeProblem())
        XCTAssertNil(PoolMigration.movedMarker(in: tmp.path), "for showing: no marker that could be read")
    }

    func testOnlyANextcloudPlaceholderOfAFeatureIsReported() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let feature = try pool.createFeature(project: "demo", title: "Groß")
        let dir = tmp.appendingPathComponent("projects/demo/features")
        try FileManager.default.moveItem(at: dir.appendingPathComponent("\(feature.id).json"),
                                         to: dir.appendingPathComponent("\(feature.id).json.nextcloud"))
        let scan = pool.scanFeatures(project: "demo")
        XCTAssertTrue(scan.features.isEmpty)
        XCTAssertEqual(scan.notLocal, ["\(feature.id).json"])
        XCTAssertEqual(scan.service, .nextcloud)
        assertNotLocal("\(feature.id).json") { _ = try pool.createFeature(project: "demo", title: "Noch eins") }
    }

    func testAvailabilityCountsWithoutOpening() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.addProject(ProjectEntry(name: "demo"))
        let a = try pool.createItem(project: "demo", title: "A")
        _ = try pool.createItem(project: nil, title: "Idee")
        XCTAssertTrue(pool.availability().isComplete)

        onlineOnly(["\(a.id).json", "features"], .oneDrive)
        try Data().write(to: tmp.appendingPathComponent("archive.json.nextcloud"))
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("projects/demo/features"), withIntermediateDirectories: true)
        let seen = pool.availability()
        XCTAssertEqual(seen.notLocalCount, 3)
        XCTAssertEqual(seen.loadingCount, 0)
        XCTAssertFalse(seen.poolNotLocal)
        XCTAssertEqual(Set(seen.examples), ["archive.json", "projects/demo/tasks/\(a.id).json", "Ordner projects/demo/features"])
        XCTAssertEqual(seen.notLocalFolders, ["projects/demo/features"])
        XCTAssertEqual(seen.service, .oneDrive, "the most frequent service, not the first one seen (Nextcloud)")
        let lines = PoolPresenceNotice.warning(availability: seen, poolPath: tmp.path, system: .macOS)
        XCTAssertEqual(lines.first, "2 Dateien im Pool liegen nur online (OneDrive) und sind auf diesem Rechner noch nicht geladen.")
        XCTAssertTrue(lines.contains("Der Ordner „features“ von demo liegt nur online (OneDrive)."))
        // the same looks, each entry for `rb pool laden`
        let found = pool.notLocalEntries()
        XCTAssertEqual(found.availability, seen)
        let byLabel = Dictionary(uniqueKeysWithValues: found.entries.map { ($0.label, $0) })
        XCTAssertEqual(Set(byLabel.keys), ["archive.json", "projects/demo/tasks/\(a.id).json", "Ordner projects/demo/features"])
        XCTAssertEqual(byLabel["archive.json"]?.isPlaceholderFile, true)
        XCTAssertEqual(byLabel["archive.json"]?.url.lastPathComponent, "archive.json.nextcloud", "the placeholder as it lies")
        XCTAssertEqual(byLabel["archive.json"]?.service, .nextcloud)
        XCTAssertEqual(byLabel["Ordner projects/demo/features"]?.isFolder, true)
        XCTAssertEqual(byLabel["projects/demo/tasks/\(a.id).json"]?.isFolder, false)
        XCTAssertEqual(byLabel["projects/demo/tasks/\(a.id).json"]?.isPlaceholderFile, false)

        let rootPath = tmp.standardizedFileURL.path
        PoolFile.presenceOverride = { url in url.standardizedFileURL.path == rootPath ? .onlineOnly(.iCloud) : nil }
        let whole = pool.availability()
        XCTAssertTrue(whole.poolNotLocal)
        XCTAssertEqual(whole.service, .iCloud)
        let wholeEntries = pool.notLocalEntries().entries
        XCTAssertEqual(wholeEntries.map(\.label), ["Pool-Ordner"])
        XCTAssertEqual(wholeEntries.first?.isFolder, true)
    }

    func testMovingAPoolWithAnOnlineOnlyFileIsRefusedAndTheTargetStaysEmpty() throws {
        let realBefore = realConfigModificationDate()
        env.isolateConfig(at: tmp.appendingPathComponent("config"))
        let src = tmp.appendingPathComponent("alt"), dst = tmp.appendingPathComponent("neu")
        let old = TaskPool(poolPath: src.path, machineName: "A")
        try old.addProject(ProjectEntry(name: "Demo"))
        let item = try old.createItem(project: "Demo", title: "Eins")
        try RelayboxConfig(poolPath: src.path, projectsDir: "/p", machineName: "A").save()
        for service in [OnDemandService.kDrive, .other(name: nil)] {
            onlineOnly(["\(item.id).json"], service)
            XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: dst.path)) { error in
                guard case PoolMigration.MigrationError.notAllLocal(1, service) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(error.localizedDescription, PoolPresenceNotice.moveRefused(count: 1, service: service))
                XCTAssertTrue(error.localizedDescription.hasPrefix("Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – 1 Datei ist nur online"))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: dst.path))
            XCTAssertNil(PoolMigration.movedMarker(in: src.path))
            XCTAssertEqual(RelayboxConfig.load()?.poolPath, src.path)
        }
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    func testLegacyImportWithAnOnlineOnlyFileIsRefusedAndTheNewPoolStaysEmpty() throws {
        let old = tmp.appendingPathComponent("old")
        let task = old.appendingPathComponent("projects/Demo/tasks/20261111-1200-a")
        try FileManager.default.createDirectory(at: task, withIntermediateDirectories: true)
        try "---\ntitle: A\nnr: 1\n---\n".write(to: task.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try "Demo Demo git@github.com:example/demo.git\n".write(to: old.appendingPathComponent("projects.conf"), atomically: true, encoding: .utf8)
        onlineOnly(["projects.conf"])
        let newPool = TaskPool(poolPath: tmp.appendingPathComponent("new").path, machineName: "m")
        XCTAssertThrowsError(try LegacyPoolImport.run(from: old.path, into: newPool)) { error in
            guard case LegacyPoolImport.ImportError.notAllLocal(1, .kDrive) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(error.localizedDescription,
                           "Übernehmen geht erst, wenn der ganze alte Pool auf diesem Rechner liegt – 1 Datei ist nur online (\(PoolPresenceNotice.serviceName(.kDrive))).")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: newPool.rootURL.path))
    }

    func testArchiveRecordThatLiesOnlyOnlineIsNotRemovedBlindly() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let record = ArchiveRecord(name: "Demo", remote: "", slug: "example/demo", previousVisibility: "PRIVATE", machine: "m")
        try pool.saveArchiveRecord(record)
        XCTAssertEqual(pool.loadArchiveRecords().map(\.name), ["Demo"])
        onlineOnly(["Demo.json"])
        XCTAssertTrue(pool.loadArchiveRecords().isEmpty, "not opened")
        assertNotLocal("Demo.json") { try pool.removeArchiveRecord(named: "Demo") }
        PoolFile.presenceOverride = nil
        XCTAssertEqual(pool.loadArchiveRecords().map(\.name), ["Demo"])
        onlineOnly(["archive"])
        assertNotLocal("archive") { try pool.removeArchiveRecord(named: "Demo") }
    }

}

final class PoolUpdateTests: XCTestCase {
    func testUpdateRereadsSoConcurrentChangesSurvive() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-upd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let snapshot = try pool.createItem(project: "Demo", title: "Login")

        // meanwhile another writer (rb on another machine, the AI) notes the developer and moves the item to Bauen
        try pool.update(id: snapshot.id, project: "Demo") {
            $0.stage = .build
            $0.notes.append(ItemNote(machine: "B", text: "[entwickelt-mit:codex] Sitzung gestartet"))
        }
        // the holder of the old snapshot only ticks a criterion – nothing else may be undone
        let after = try XCTUnwrap(pool.update(id: snapshot.id, project: "Demo") { $0.criteria.append(Criterion(text: "geht")) })
        XCTAssertEqual(after.stage, .build)
        XCTAssertEqual(after.lastDeveloperDrive, .codex)
        XCTAssertEqual(pool.loadItem(id: snapshot.id, project: "Demo")?.criteria.map(\.text), ["geht"])
        XCTAssertNil(try pool.update(id: "gibt-es-nicht", project: "Demo") { $0.title = "x" })

        let withFile = try pool.saveAttachment(data: Data("png".utf8), filename: "a.png", to: snapshot)
        XCTAssertEqual(withFile.stage, .build, "attaching must not reset the stage from an old snapshot")
        XCTAssertEqual(withFile.attachments, ["a.png"])
    }
}

final class ItemLookupTests: XCTestCase {
    func testLookupIsStrictAndReportsAmbiguity() {
        let pool = TaskPool(poolPath: NSTemporaryDirectory(), machineName: "m")
        let demo1 = WorkItem(id: "aaaaaaaa-1111", number: 1, project: "Demo", title: "Login kaputt")
        let other1 = WorkItem(id: "bbbbbbbb-2222", number: 1, project: "Other", title: "iOS 12 Support")
        let bug3 = WorkItem(id: "cccccccc-3333", number: 3, project: "Demo", title: "Absturz", isBug: true)
        let all = [demo1, other1, bug3]

        XCTAssertEqual(pool.lookupItem("V-1", in: all), .ambiguous([demo1, other1]))
        XCTAssertEqual(pool.lookupItem("V-1", in: [demo1, bug3]), .found(demo1))
        XCTAssertEqual(pool.lookupItem("b-3", in: all), .found(bug3))
        XCTAssertEqual(pool.lookupItem("V-3", in: all), .found(bug3), "number fallback: V-3 finds B-3")
        XCTAssertEqual(pool.lookupItem("3", in: all), .found(bug3))
        XCTAssertEqual(pool.lookupItem("bbbbbbbb", in: all), .found(other1))
        // an unknown number never falls through to a title match
        XCTAssertEqual(pool.lookupItem("12", in: all), .notFound)
        XCTAssertEqual(pool.lookupItem("login", in: all), .notFound)
        XCTAssertNil(pool.findItem("V-1", in: all))

        XCTAssertTrue(TaskPool.looksLikeItemRef("V-12"))
        XCTAssertTrue(TaskPool.looksLikeItemRef(" 7 "))
        XCTAssertFalse(TaskPool.looksLikeItemRef("login reparieren"))
    }
}

final class MoveItemTests: XCTestCase {
    func testInboxItemMovesIntoProjectWithNextNumberAndAttachments() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        try pool.createItem(project: "Demo", title: "Schon da")
        try pool.createItem(project: "Demo", title: "Auch da")
        let idea = try pool.createItem(project: nil, title: "Dark Mode")
        XCTAssertEqual(idea.tag, "V-1")
        try pool.saveAttachment(data: Data("png".utf8), filename: "s.png", to: idea)

        let moved = try XCTUnwrap(pool.moveItem(id: idea.id, from: nil, to: "Demo"))
        XCTAssertEqual(moved.tag, "V-3", "numbers count per project")
        XCTAssertEqual(moved.project, "Demo")
        XCTAssertTrue(pool.loadItems(project: nil).isEmpty, "gone from the inbox")
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pool.attachmentURL(filename: "s.png", of: moved)!.path))
        XCTAssertNil(try pool.moveItem(id: idea.id, from: nil, to: "Demo"), "already moved")
    }
}

final class ConflictCopyTests: XCTestCase {
    func testConflictCopiesAreMergedAndCleanedUp() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-conf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "A")
        var item = try pool.createItem(project: "Demo", title: "Login")
        let dir = tmp.appendingPathComponent("projects/Demo/tasks")

        // machine B edited the same item while apart: its sync service left two conflict copies
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        var other = item
        other.notes.append(ItemNote(date: Date().addingTimeInterval(-60), machine: "B", text: "[entwickelt-mit:codex] Sitzung gestartet"))
        other.updated = Date().addingTimeInterval(-60)
        try enc.encode(other).write(to: dir.appendingPathComponent("\(item.id).sync-conflict-20261215-120000-ABCDEFG.json"))
        try enc.encode(other).write(to: dir.appendingPathComponent("\(item.id) (conflicted copy 2026-12-15).json"))
        // an unrelated item whose id merely starts with this id must survive any clean-up
        let neighbour = WorkItem(id: item.id + "-2", number: 9, project: "Demo", title: "Nachbar")
        try pool.saveItem(neighbour)

        item.stage = .build
        item.updated = Date()
        try enc.encode(item).write(to: dir.appendingPathComponent("\(item.id).json"))

        let loaded = pool.loadItems(project: "Demo")
        XCTAssertEqual(loaded.count, 2, "one entry per id")
        let merged = try XCTUnwrap(loaded.first { $0.id == item.id })
        XCTAssertEqual(merged.stage, .build, "the newer copy wins")
        XCTAssertEqual(merged.lastDeveloperDrive, .codex, "notes of the conflict copy are kept")

        try pool.update(id: item.id, project: "Demo") { $0.title = "Login reparieren" }
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(left, ["\(item.id)-2.json", "\(item.id).json"].sorted(), "conflict copies removed after the merged save")
        XCTAssertEqual(pool.loadItem(id: item.id, project: "Demo")?.lastDeveloperDrive, .codex)
    }

    private func tempPool(_ name: String) -> (URL, TaskPool) {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-\(name)-\(UUID().uuidString)")
        return (tmp, TaskPool(poolPath: tmp.path, machineName: "A"))
    }

    func testConflictCopyWithoutDescriptionKeepsDescriptionAndCriteria() throws {
        let (tmp, pool) = tempPool("conf-desc")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dir = tmp.appendingPathComponent("projects/Demo/tasks")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = "item-1"
        // machine A: long description and two criteria; machine B (5 s later): only moved the item to "Bauen"
        let a = """
        {"id":"\(id)","number":1,"project":"Demo","title":"Login","details":"Lange Beschreibung von Rechner A mit allen Einzelheiten",
         "stage":"ideas","criteria":[{"id":"c1","text":"Anmelden klappt","checked":false},{"id":"c2","text":"Fehlermeldung","checked":false}],
         "created":"2026-12-15T21:00:00Z","updated":"2026-12-15T22:00:00Z"}
        """
        let b = """
        {"id":"\(id)","number":1,"project":"Demo","title":"Login","stage":"build",
         "criteria":[{"id":"c1","text":"Anmelden klappt (B)","checked":true}],
         "created":"2026-12-15T21:00:00Z","updated":"2026-12-15T22:00:05Z"}
        """
        try a.write(to: dir.appendingPathComponent("\(id).json"), atomically: true, encoding: .utf8)
        try b.write(to: dir.appendingPathComponent("\(id).sync-conflict-20261215-220005-ABCDEFG.json"), atomically: true, encoding: .utf8)

        let merged = try XCTUnwrap(pool.loadItem(id: id, project: "Demo"))
        XCTAssertEqual(merged.stage, .build, "the newer copy wins the stage")
        XCTAssertEqual(merged.details, "Lange Beschreibung von Rechner A mit allen Einzelheiten", "an empty description never wins")
        XCTAssertEqual(merged.criteria.map(\.id), ["c1", "c2"], "criteria of both copies, winner's order first")
        XCTAssertEqual(merged.criteria.first?.text, "Anmelden klappt (B)", "text of the winner")
        XCTAssertEqual(merged.criteria.first?.checked, true, "ticked when one copy ticked it")
        XCTAssertFalse(merged.notes.contains { $0.id.hasPrefix("merge-") }, "same title, one description empty: no note")

        // the next save removes the conflict copy – the description must survive it
        try pool.update(id: id, project: "Demo") { $0.stage = .done }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["\(id).json"])
        let saved = try String(contentsOf: dir.appendingPathComponent("\(id).json"), encoding: .utf8)
        XCTAssertTrue(saved.contains("Lange Beschreibung"))
        XCTAssertEqual(pool.loadItem(id: id, project: "Demo")?.criteria.count, 2)
    }

    func testDifferingTitleAndDescriptionAreKeptAsOneNoteInAnyOrder() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = WorkItem(id: "x", number: 3, project: "Demo", title: "Titel A", details: "Beschreibung A",
                         criteria: [Criterion(id: "c1", text: "eins")], created: t0, updated: t0)
        var b = a
        b.title = "Titel B"
        b.details = "Beschreibung B"
        b.stage = .build
        b.updated = t0.addingTimeInterval(5)

        let ab = TaskPool.merge(a, b)
        XCTAssertEqual(ab, TaskPool.merge(b, a), "same result whichever copy comes first")
        XCTAssertEqual(ab.title, "Titel B")
        XCTAssertEqual(ab.details, "Beschreibung B")
        XCTAssertEqual(ab.stage, .build)
        let notes = ab.notes.filter { $0.id.hasPrefix("merge-") }
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.text,
                       "Zwei Rechner haben dieses Vorhaben gleichzeitig geändert. Nicht übernommener Stand – Titel: „Titel A“ · Beschreibung: Beschreibung A")
        XCTAssertEqual(notes.first?.date, t0, "dated like the copy that lost")
        XCTAssertEqual(notes.first?.machine, "")
        XCTAssertEqual(TaskPool.merge(ab, a).notes.filter { $0.id.hasPrefix("merge-") }.count, 1, "never twice")

        // only the title differs: the note names only the title
        var c = a
        c.title = "Titel C"
        c.updated = t0.addingTimeInterval(9)
        XCTAssertEqual(TaskPool.merge(a, c).notes.map(\.text),
                       ["Zwei Rechner haben dieses Vorhaben gleichzeitig geändert. Nicht übernommener Stand – Titel: „Titel A“"])

        // a tie in `updated` is decided the same way in both orders
        var tie = b
        tie.updated = a.updated
        XCTAssertEqual(TaskPool.merge(a, tie), TaskPool.merge(tie, a))
        var tie2 = a
        tie2.title = "Titel Z"
        XCTAssertEqual(TaskPool.merge(a, tie2), TaskPool.merge(tie2, a))
        XCTAssertEqual(TaskPool.merge(a, tie2).title, "Titel Z")
    }

    func testLoadingAndSavingTwiceAddsNoSecondNote() throws {
        let (tmp, pool) = tempPool("conf-twice")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let item = try pool.createItem(project: "Demo", title: "Original", details: "Text von A")
        let dir = tmp.appendingPathComponent("projects/Demo/tasks")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        var other = item
        other.title = "Umbenannt auf B"
        other.updated = item.updated.addingTimeInterval(-30)
        try enc.encode(other).write(to: dir.appendingPathComponent("\(item.id) 2.json"))

        func mergeNotes() -> Int { pool.loadItem(id: item.id, project: "Demo")?.notes.filter { $0.id.hasPrefix("merge-") }.count ?? -1 }
        XCTAssertEqual(mergeNotes(), 1)
        // a save that doesn't clean up (the copy arrives again from the sync service) and a normal one
        try pool.saveItem(try XCTUnwrap(pool.loadItem(id: item.id, project: "Demo")))
        try enc.encode(other).write(to: dir.appendingPathComponent("\(item.id) 2.json"))
        XCTAssertEqual(mergeNotes(), 1)
        try pool.update(id: item.id, project: "Demo") { $0.stage = .build }
        XCTAssertEqual(mergeNotes(), 1)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "Demo")?.title, "Original")
    }

    func testThreeCopiesMergeTheSameWhateverTheFileOrder() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = WorkItem(id: "x", number: 1, project: "Demo", title: "Gleich", details: "",
                         criteria: [Criterion(id: "c1", text: "eins")], created: t0, updated: t0)
        var b = a
        b.title = "Anders"
        b.details = "von B"
        b.criteria = [Criterion(id: "c2", text: "zwei", checked: true)]
        b.notes = [ItemNote(id: "nb", date: t0.addingTimeInterval(1), machine: "B", text: "Notiz B")]
        b.updated = t0.addingTimeInterval(1)
        var c = a
        c.stage = .build
        c.criteria = [Criterion(id: "c1", text: "eins (C)"), Criterion(id: "c3", text: "drei")]
        c.attachments = ["bild.png"]
        c.updated = t0.addingTimeInterval(2)

        let orders = [[a, b, c], [a, c, b], [b, a, c], [b, c, a], [c, a, b], [c, b, a]]
        let results = orders.map(TaskPool.mergeAll)
        for r in results { XCTAssertEqual(r, results[0]) }
        let r = results[0]
        XCTAssertEqual(r.stage, .build)
        XCTAssertEqual(r.title, "Gleich")
        XCTAssertEqual(r.details, "von B")
        XCTAssertEqual(r.criteria.map(\.id), ["c1", "c3", "c2"])
        XCTAssertEqual(r.attachments, ["bild.png"])

        // the same through the pool, with the files named so that each copy once comes first
        for (n, order) in orders.enumerated() {
            let (tmp, pool) = tempPool("conf-three-\(n)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let dir = tmp.appendingPathComponent("projects/Demo/tasks")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            for (i, copy) in order.enumerated() {
                let name = i == 0 ? "x.json" : "x \(i + 1).json"
                try enc.encode(copy).write(to: dir.appendingPathComponent(name))
            }
            XCTAssertEqual(pool.loadItem(id: "x", project: "Demo"), r)
        }
    }
}

final class NumberCollisionTests: XCTestCase {
    func testDuplicateNumbersAreRenumberedYoungestFirst() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-num-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "A")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // machines A and B both created V-7 before the sync folder caught up
        let a = WorkItem(id: "a-older", number: 7, project: "Demo", title: "Von A", created: t0)
        let b = WorkItem(id: "b-younger", number: 7, project: "Demo", title: "Von B", created: t0.addingTimeInterval(5))
        let c = WorkItem(id: "c", number: 3, project: "Demo", title: "Drei", created: t0.addingTimeInterval(-5))
        for it in [a, b, c] { try pool.saveItem(it) }

        let changes = try pool.renumberDuplicates(project: "Demo")
        XCTAssertEqual(changes.map(\.from), ["V-7"])
        XCTAssertEqual(changes.map(\.to), ["V-8"])
        XCTAssertEqual(pool.loadItem(id: "a-older", project: "Demo")?.tag, "V-7", "the older item keeps its number")
        let renamed = try XCTUnwrap(pool.loadItem(id: "b-younger", project: "Demo"))
        XCTAssertEqual(renamed.tag, "V-8")
        XCTAssertTrue(renamed.notes.last?.text.contains("V-7") ?? false)
        XCTAssertTrue(try pool.renumberDuplicates(project: "Demo").isEmpty, "nothing left to do")
        XCTAssertEqual(try pool.createItem(project: "Demo", title: "Neu").tag, "V-9")
    }

    func testImportIntoPoolWithItemsGivesTakenNumbersTheNextFreeOne() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-imp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let old = tmp.appendingPathComponent("old")
        for (folder, nr) in [("20261111-a", 1), ("20261112-b", 2)] {
            let dir = old.appendingPathComponent("projects/Demo/tasks/\(folder)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "---\ntitle: Alt \(nr)\nnr: \(nr)\n---\n".write(to: dir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        }
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("new").path, machineName: "m")
        try pool.createItem(project: "Demo", title: "Schon hier")  // V-1

        _ = try LegacyPoolImport.run(from: old.path, into: pool)
        let byTitle = Dictionary(pool.loadItems(project: "Demo").map { ($0.title, $0.tag) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(byTitle["Schon hier"], "V-1")
        XCTAssertEqual(byTitle["Alt 2"], "V-2", "free numbers are kept")
        XCTAssertEqual(byTitle["Alt 1"], "V-3", "a taken number gets the next free one")

        // a second import keeps the numbers given the first time
        _ = try LegacyPoolImport.run(from: old.path, into: pool)
        XCTAssertEqual(pool.loadItems(project: "Demo").map(\.tag).sorted(), ["V-1", "V-2", "V-3"])
    }
}

final class LegacyReimportTests: XCTestCase {
    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testReimportKeepsAssignedInboxIdeasAndNeverDuplicatesNumbers() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-reimport-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let old = tmp.appendingPathComponent("old")
        try write("Demo  Demo  git@github.com:example/demo.git\n", old.appendingPathComponent("projects.conf"))
        try write("---\ntitle: Idee unterwegs\nnr: 1\n---\n", old.appendingPathComponent("inbox/i1/task.md"))
        try write("---\ntitle: Eins\nnr: 3\n---\n", old.appendingPathComponent("projects/Demo/tasks/a1/task.md"))
        let pool = TaskPool(poolPath: tmp.appendingPathComponent("new").path, machineName: "m")
        _ = try LegacyPoolImport.run(from: old.path, into: pool)

        // the inbox idea is assigned to Demo in Relaybox
        var idea = try XCTUnwrap(pool.loadItems(project: nil).first)
        try FileManager.default.removeItem(at: pool.rootURL.appendingPathComponent("inbox/\(idea.id).json"))
        idea.project = "Demo"
        idea.number = 4
        try pool.saveItem(idea)

        // the old pool gets a new item that also carries number 3
        try write("---\ntitle: Neu im alten Pool\nnr: 3\n---\n", old.appendingPathComponent("projects/Demo/tasks/b2/task.md"))
        _ = try LegacyPoolImport.run(from: old.path, into: pool)

        XCTAssertTrue(pool.loadItems(project: nil).isEmpty, "assigned inbox idea must not come back to the inbox")
        let numbers = pool.loadItems(project: "Demo").compactMap(\.number)
        XCTAssertEqual(numbers.count, Set(numbers).count, "no number twice: \(numbers)")
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3)
    }
}
