import Foundation
import XCTest
@testable import RelayboxCore
#if os(Windows)
import WinSDK
#endif

/// Placeholders of cloud services under Windows (RF-41): the attributes decide, the provider name of the sync folder
/// names the service. The questions to Windows are played on every system (`PoolFile.windowsQueriesOverride`); the real
/// ones run only in the Windows CI (at the end of this file).
final class WindowsCloudFilesTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    private typealias A = PoolFile.WindowsAttribute
    private static let archive: UInt32 = 0x20

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-cloudfiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetReaderForTests()
    }

    override func tearDownWithError() throws {
        PoolFile.windowsQueriesOverride = nil
        PoolFile.beforeOpenHook = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func write(_ relative: String, _ text: String = "x") throws -> URL {
        let url = tmp.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Plays Windows over the real temp folder: what exists gets ordinary attributes (or the ones given by name for
    /// `attributes`, resp. `listed` when the folder is listed), what doesn't is „not found“.
    private func playWindows(attributes: [String: UInt32] = [:], listed: [String: UInt32] = [:],
                             provider: String? = "OneDrive - Privat", providerAsked: PathLog? = nil,
                             attributesAsked: PathLog? = nil) {
        @Sendable func plain(_ path: String) -> UInt32? {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
            return isDir.boolValue ? A.directory : Self.archive
        }
        PoolFile.windowsQueriesOverride = PoolFile.WindowsFileQueries(
            attributes: { path in
                attributesAsked?.add((path as NSString).lastPathComponent)
                if let given = attributes[(path as NSString).lastPathComponent] { return .attributes(given) }
                return plain(path).map { .attributes($0) } ?? .error(2)
            },
            listing: { path in
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return .error(3) }
                return .entries(names.sorted().map { name in
                    let full = (path as NSString).appendingPathComponent(name)
                    return PoolFile.WindowsListedEntry(name: name, attributes: listed[name] ?? attributes[name] ?? plain(full) ?? 0)
                })
            },
            syncProviderName: { path in
                providerAsked?.add(path)
                return provider
            })
    }

    // MARK: pure decisions

    func testEachOfTheThreeAttributesMeansOnlyOnlineAndPinnedAloneIsLocal() {
        XCTAssertTrue(PoolFile.windowsNotLocal(attributes: A.recallOnDataAccess))
        XCTAssertTrue(PoolFile.windowsNotLocal(attributes: A.recallOnOpen))
        XCTAssertTrue(PoolFile.windowsNotLocal(attributes: A.offline))
        XCTAssertTrue(PoolFile.windowsNotLocal(attributes: A.offline | A.unpinned | Self.archive))
        XCTAssertFalse(PoolFile.windowsNotLocal(attributes: A.pinned))
        XCTAssertFalse(PoolFile.windowsNotLocal(attributes: A.pinned | Self.archive))
        XCTAssertFalse(PoolFile.windowsNotLocal(attributes: A.unpinned))
        XCTAssertFalse(PoolFile.windowsNotLocal(attributes: A.directory))
        XCTAssertFalse(PoolFile.windowsNotLocal(attributes: 0))
        // the values Microsoft documents
        XCTAssertEqual(A.recallOnDataAccess, 0x0040_0000)
        XCTAssertEqual(A.recallOnOpen, 0x0004_0000)
        XCTAssertEqual(A.offline, 0x1000)
        XCTAssertEqual(A.pinned, 0x0008_0000)
        XCTAssertEqual(A.unpinned, 0x0010_0000)
        XCTAssertEqual(PoolFile.windowsOpenFlags, 0x0810_0000)  // FILE_FLAG_OPEN_NO_RECALL | FILE_FLAG_SEQUENTIAL_SCAN
    }

    func testKeptLocalFromPinnedAndUnpinned() {
        XCTAssertEqual(PoolFile.keptLocal(windowsAttributes: A.pinned | A.directory), true)
        XCTAssertEqual(PoolFile.keptLocal(windowsAttributes: A.unpinned | A.directory), false)
        XCTAssertNil(PoolFile.keptLocal(windowsAttributes: A.directory))
        XCTAssertNil(PoolFile.keptLocal(windowsAttributes: nil))
    }

    func testAttributeAnswersBecomeWhatLstatWouldSay() {
        XCTAssertEqual(PoolFile.windowsStatOutcome(.attributes(Self.archive)), .found(dataless: false, directory: false))
        XCTAssertEqual(PoolFile.windowsStatOutcome(.attributes(A.directory | A.pinned)), .found(dataless: false, directory: true))
        XCTAssertEqual(PoolFile.windowsStatOutcome(.attributes(A.recallOnDataAccess)), .found(dataless: true, directory: false))
        XCTAssertEqual(PoolFile.windowsStatOutcome(.attributes(A.directory | A.recallOnOpen)), .found(dataless: true, directory: true))
        for missing: UInt32 in [2, 3, 123] { XCTAssertEqual(PoolFile.windowsStatOutcome(.error(missing)), .missing) }
        guard case .failed(let denied) = PoolFile.windowsStatOutcome(.error(5)) else { return XCTFail("kein Fehler") }
        XCTAssertEqual(PoolFile.reason(denied), "keine Leserechte")
        guard case .failed(let locked) = PoolFile.windowsStatOutcome(.error(32)) else { return XCTFail("kein Fehler") }
        XCTAssertTrue(PoolFile.reason(locked).contains("anderes Programm"))
        guard case .failed(let other) = PoolFile.windowsStatOutcome(.error(1117)) else { return XCTFail("kein Fehler") }
        XCTAssertEqual(PoolFile.reason(other), "Windows meldet Fehler 1117")
        XCTAssertFalse(PoolFile.isDatalessError(other))
    }

    func testServiceFromProviderNames() {
        XCTAssertEqual(PoolFile.service(fromProviderName: "OneDrive - Privat"), .oneDrive)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Dropbox"), .dropbox)
        XCTAssertEqual(PoolFile.service(fromProviderName: "iCloudDrive"), .iCloud)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Nextcloud"), .nextcloud)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Wolkenspeicher"), .other(name: "Wolkenspeicher"))
    }

    func testProviderNameIsReadFromTheProviderInfo() {
        func info(_ name: String, status: UInt32 = 1) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: PoolFile.cfProviderInfoSize)
            withUnsafeBytes(of: status.littleEndian) { for (i, b) in $0.enumerated() { bytes[i] = b } }
            for (i, unit) in name.utf16.enumerated() {
                bytes[4 + 2 * i] = UInt8(unit & 0xFF)
                bytes[4 + 2 * i + 1] = UInt8(unit >> 8)
            }
            return bytes
        }
        XCTAssertEqual(PoolFile.cfProviderInfoSize, 4 + 512 + 512)
        XCTAssertEqual(PoolFile.providerName(fromProviderInfo: info("OneDrive - Persönlich")), "OneDrive - Persönlich")
        XCTAssertEqual(PoolFile.providerName(fromProviderInfo: info("Dropbox")), "Dropbox")
        XCTAssertNil(PoolFile.providerName(fromProviderInfo: info("")))
        XCTAssertNil(PoolFile.providerName(fromProviderInfo: info("   ")))
        XCTAssertNil(PoolFile.providerName(fromProviderInfo: [1, 0, 0]))
        // a name of the full length without a zero after it stops at the end of the field, not in the version
        var full = info(String(repeating: "a", count: 256))
        full[4 + 512] = UInt8(ascii: "v")
        XCTAssertEqual(PoolFile.providerName(fromProviderInfo: full)?.count, 256)
    }

    // MARK: looking, listing, reading – Windows played

    func testPresenceFromTheAttributesWithTheServiceOfTheSyncFolder() throws {
        let local = try write("lokal.json")
        let data = try write("daten.json")
        let open = try write("offen.json")
        let offline = try write("offline.json")
        let pinned = try write("angeheftet.json")
        playWindows(attributes: [
            "daten.json": A.recallOnDataAccess | Self.archive, "offen.json": A.recallOnOpen, "offline.json": A.offline,
            "angeheftet.json": A.pinned | Self.archive,
        ])
        XCTAssertEqual(try PoolFile.presence(of: local, root: tmp), .local)
        XCTAssertEqual(try PoolFile.presence(of: data, root: tmp), .onlineOnly(.oneDrive))
        XCTAssertEqual(try PoolFile.presence(of: open, root: tmp), .onlineOnly(.oneDrive))
        XCTAssertEqual(try PoolFile.presence(of: offline, root: tmp), .onlineOnly(.oneDrive))
        XCTAssertEqual(try PoolFile.presence(of: pinned, root: tmp), .local)
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("fehlt.json"), root: tmp), .missing)
        XCTAssertThrowsError(try PoolFile.exists(data, root: tmp)) { error in
            guard case TaskPool.PoolError.notLocal("daten.json", .oneDrive)? = error as? TaskPool.PoolError else {
                return XCTFail("\(error)")
            }
        }
    }

    func testAFolderThatLiesOnlyOnlineMakesEverythingInItOnlyOnlineWithoutLookingAtTheFile() throws {
        let file = try write("projects/wetterstation/tasks/V-1.json")
        let asked = PathLog()
        playWindows(attributes: ["tasks": A.directory | A.recallOnDataAccess], attributesAsked: asked)
        XCTAssertEqual(try PoolFile.presence(of: file, root: tmp), .onlineOnly(.oneDrive))
        XCTAssertEqual(asked.count("V-1.json"), 0)
        XCTAssertThrowsError(try PoolFile.list(file.deletingLastPathComponent(), root: tmp))
    }

    func testTheServiceIsAskedOncePerPoolFolderAndUnknownWhenTheQuestionFails() throws {
        let a = try write("a.json")
        let b = try write("b.json")
        let asked = PathLog()
        playWindows(attributes: ["a.json": A.offline, "b.json": A.offline], provider: nil, providerAsked: asked)
        XCTAssertEqual(try PoolFile.presence(of: a, root: tmp), .onlineOnly(.other(name: nil)))
        XCTAssertEqual(try PoolFile.presence(of: b, root: tmp), .onlineOnly(.other(name: nil)))
        XCTAssertEqual(asked.count(tmp.standardizedFileURL.path), 1)
        // „Neu einlesen“ asks again
        PoolFile.resetStall()
        _ = try PoolFile.presence(of: a, root: tmp)
        XCTAssertEqual(asked.count(tmp.standardizedFileURL.path), 2)
    }

    func testRecallOnOpenFromTheListingCountsForTheScan() throws {
        let pool = tmp.appendingPathComponent("pool")
        try write("pool/inbox/I-1.json", "{}")
        try write("pool/projects.conf", "\n")
        // the attribute appears only in the listing, not when the file itself is asked
        playWindows(listed: ["I-1.json": A.recallOnOpen | Self.archive], provider: "Dropbox")
        let read = PathLog()
        PoolFile.beforeOpenHook = { read.add($0.lastPathComponent) }
        let scan = TaskPool(poolPath: pool.path).scanItems(project: nil)
        XCTAssertEqual(scan.notLocal, ["I-1.json"])
        XCTAssertTrue(scan.unreadable.isEmpty, "\(scan.unreadable)")
        XCTAssertEqual(read.count("I-1.json"), 0, "der Platzhalter wurde geöffnet")
        let availability = TaskPool(poolPath: pool.path).availability()
        XCTAssertEqual(availability.notLocalCount, 1)
        XCTAssertEqual(availability.service, .dropbox)
        // without the listing the file itself says nothing: a look alone finds it local
        XCTAssertEqual(try PoolFile.presence(of: pool.appendingPathComponent("inbox/I-1.json"), root: pool), .local)
    }

    func testReadOfAnOfflineFileIsNotLocalWithoutOpeningIt() throws {
        let url = try write("projects.conf", "wetterstation\n")
        let opened = PathLog()
        PoolFile.beforeOpenHook = { opened.add($0.lastPathComponent) }
        playWindows(attributes: ["projects.conf": A.offline | Self.archive])
        XCTAssertThrowsError(try PoolFile.read(url, root: tmp)) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .oneDrive)? = error as? TaskPool.PoolError else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual(opened.count("projects.conf"), 0)
        // an ordinary file is read as it is
        playWindows()
        XCTAssertEqual(try PoolFile.read(url, root: tmp), Data("wetterstation\n".utf8))
    }

    func testKeptLocalOfTheFolder() throws {
        let pinned = tmp.appendingPathComponent("angeheftet")
        let freed = tmp.appendingPathComponent("freigegeben")
        let plain = tmp.appendingPathComponent("schlicht")
        for dir in [pinned, freed, plain] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        playWindows(attributes: ["angeheftet": A.directory | A.pinned, "freigegeben": A.directory | A.unpinned])
        XCTAssertEqual(PoolFile.keptLocal(folder: pinned), true)
        XCTAssertEqual(PoolFile.keptLocal(folder: freed), false)
        XCTAssertNil(PoolFile.keptLocal(folder: plain))
        XCTAssertNil(PoolFile.keptLocal(folder: tmp.appendingPathComponent("fehlt")))
    }

    func testLocationUnderWindowsNamesTheProviderAndAPinnedPoolStaysLocal() {
        let pool = URL(fileURLWithPath: "/C:/Users/anna/OneDrive/Pool")
        func queries(pinned: Bool, provider: String?) -> PoolFile.LocationQueries {
            PoolFile.LocationQueries(resolve: { $0 }, attribute: { _, _ in nil }, fileSystemType: { _ in nil },
                                     mountInfo: { nil }, syncProviderName: { _ in provider },
                                     windowsDrive: { _ in (false, "NTFS") },
                                     windowsAttributes: { _ in pinned ? A.directory | A.pinned : A.directory })
        }
        let kept = PoolFile.evaluateLocation(of: pool, availability: nil, system: .windows,
                                             queries: queries(pinned: true, provider: "OneDrive - Privat"))
        XCTAssertEqual(kept, PoolLocation(service: .oneDrive, mount: nil, onDemand: false))
        let open = PoolFile.evaluateLocation(of: pool, availability: nil, system: .windows,
                                             queries: queries(pinned: false, provider: "OneDrive - Privat"))
        XCTAssertEqual(open, PoolLocation(service: .oneDrive, mount: nil, onDemand: nil))
        // a Windows attribute means nothing on macOS
        let mac = PoolFile.evaluateLocation(of: pool, availability: nil, system: .macOS, queries: queries(pinned: true, provider: nil))
        XCTAssertNil(mac.onDemand)
        XCTAssertNil(PoolFile.evaluateLocation(of: pool, availability: nil, system: .windows,
                                               queries: queries(pinned: false, provider: nil)).service)
    }

    func testFetchUnderWindowsHandsCmdTheWindowsFormOfThePath() {
        let find: (String) -> String? = { $0 == "cmd.exe" ? "C:\\Windows\\System32\\cmd.exe" : nil }
        XCTAssertEqual(PoolFile.fetchCommand(forPath: "/C:/Users/anna/OneDrive/Pool/projects.conf", isFolder: false,
                                             system: .windows, findBinary: find)?.arguments,
                       ["/d", "/c", "type", "C:\\Users\\anna\\OneDrive\\Pool\\projects.conf"])
        XCTAssertEqual(PoolFile.fetchCommand(forPath: "//bauserver/pool/inbox", isFolder: true, system: .windows,
                                             findBinary: find)?.arguments,
                       ["/d", "/c", "dir", "/b", "\\\\bauserver\\pool\\inbox"])
    }

    // MARK: the real questions – Windows CI only

    #if os(Windows)
    func testWindowsAnOfflineFileIsNotOpenedAndAnOrdinaryOneIsReadWhileHeldOpen() throws {
        let offline = try write("offline.json", "{}")
        let native = PathRules.windowsNativePath(offline.path)
        let set = native.withCString(encodedAs: UTF16.self) {
            SetFileAttributesW($0, DWORD(PoolFile.WindowsAttribute.offline | Self.archive))
        }
        XCTAssertTrue(set)
        defer { _ = native.withCString(encodedAs: UTF16.self) { SetFileAttributesW($0, DWORD(Self.archive)) } }
        XCTAssertThrowsError(try PoolFile.read(offline, root: tmp)) { error in
            guard case TaskPool.PoolError.notLocal("offline.json", .other(name: nil))? = error as? TaskPool.PoolError else {
                return XCTFail("\(error)")
            }
        }

        // a second process holds the file open like a sync program or virus scanner (`rbtestkind halte`: others may
        // only read) – reading still gives every byte
        let text = "{\"titel\":\"Grüße\"}\n"
        let held = try write("gehalten.json", text)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: try TestEnvironment.testChildPath())
        holder.arguments = ["halte", held.path, "4"]
        try holder.run()
        defer { holder.terminate(); holder.waitUntilExit() }
        let start = Date()
        while !FileManager.default.fileExists(atPath: held.path + ".offen") {
            guard Date().timeIntervalSince(start) < 10, holder.isRunning else { return XCTFail("rbtestkind halte hat die Datei nicht geöffnet") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(try PoolFile.read(held, root: tmp), Data(text.utf8))
    }

    func testWindowsTheProviderOfATempFolderIsUnknownWithoutCrashing() {
        XCTAssertNil(CloudFiles.syncProviderName(tmp.path))
        XCTAssertEqual(PoolFile.windowsSyncService(for: tmp, queries: .system), .other(name: nil))
    }
    #endif
}
