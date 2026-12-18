import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
#endif

/// Counts the tries of a played write – shared with `@Sendable` hooks.
private final class TryCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private struct HolderFailed: Error, CustomStringConvertible {
    var description: String { "rbtestkind halte hat die Datei nicht geöffnet" }
}

/// The one atomic write (`PoolFile.writeAtomically`, RF-36c): tries again when another program holds the file open
/// (Windows – played here with `WindowsFileError` on every system), one try everywhere else.
final class AtomicWriteTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-atomic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetReaderForTests()
    }

    override func tearDownWithError() throws {
        PoolFile.atomicAttemptHook = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private let inUseSentence = "„V-1.json“ ließ sich nicht speichern – ein anderes Programm hält sie gerade offen "
        + "(Sync-Programm oder Virenscanner?). Bitte gleich nochmal."

    func testInUseIsTriedAgainThreeTimesThenTheSentenceAndTheFileStaysAsItWas() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        try Data("alt".utf8).write(to: url)
        var tries = 0
        var waits: [TimeInterval] = []
        XCTAssertThrowsError(try PoolFile.writeAtomically(Data("neu".utf8), to: url, delays: PoolFile.inUseRetryDelays,
                                                          attempt: { _, _ in tries += 1; throw WindowsFileError(code: 32) },
                                                          sleep: { waits.append($0) })) { error in
            guard case TaskPool.PoolError.fileInUse("V-1.json") = error else { return XCTFail("\(error)") }
            XCTAssertEqual(error.localizedDescription, self.inUseSentence)
        }
        XCTAssertEqual(tries, 4, "the first try and three more")
        XCTAssertEqual(waits, [0.05, 0.15, 0.4])
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "alt")
    }

    func testSecondTryWins() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        try Data("alt".utf8).write(to: url)
        var tries = 0
        var waits: [TimeInterval] = []
        try PoolFile.writeAtomically(Data("neu".utf8), to: url, delays: PoolFile.inUseRetryDelays, attempt: { data, target in
            tries += 1
            if tries == 1 { throw WindowsFileError(code: 5) }
            try data.write(to: target, options: .atomic)
        }, sleep: { waits.append($0) })
        XCTAssertEqual(tries, 2)
        XCTAssertEqual(waits, [0.05])
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "neu")
    }

    func testOtherErrorsAreNotTriedAgain() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        var tries = 0
        XCTAssertThrowsError(try PoolFile.writeAtomically(Data("neu".utf8), to: url, delays: PoolFile.inUseRetryDelays,
                                                          attempt: { _, _ in tries += 1; throw WindowsFileError(code: 2) },
                                                          sleep: { _ in XCTFail("no wait") })) { error in
            XCTAssertEqual(error as? WindowsFileError, WindowsFileError(code: 2))
        }
        XCTAssertThrowsError(try PoolFile.writeAtomically(Data("neu".utf8), to: url, delays: PoolFile.inUseRetryDelays,
                                                          attempt: { _, _ in tries += 1; throw CocoaError(.fileWriteNoPermission) },
                                                          sleep: { _ in XCTFail("no wait") }))
        XCTAssertEqual(tries, 2)
    }

    func testOnlySharingViolationAndAccessDeniedMeanInUse() {
        XCTAssertTrue(PoolFile.isInUse(windowsCode: 32))
        XCTAssertTrue(PoolFile.isInUse(windowsCode: 5))
        XCTAssertFalse(PoolFile.isInUse(windowsCode: 2))
        XCTAssertFalse(PoolFile.isInUse(windowsCode: 3))
        #if !os(Windows)
        // macOS and Linux: no error of the system counts as „in use“ – one try, as always
        XCTAssertFalse(PoolFile.isInUse(CocoaError(.fileWriteNoPermission)))
        XCTAssertFalse(PoolFile.isInUse(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
        XCTAssertFalse(PoolFile.isInUse(NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))))
        #endif
    }

    func testRealWriteReplacesTheFileWithExactlyTheBytes() throws {
        let url = tmp.appendingPathComponent("config")
        try Data("alt\n".utf8).write(to: url)
        let bytes = Data("POOL=\"/tmp/pool\"\näöü\n".utf8)
        try PoolFile.writeAtomically(bytes, to: url)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        // no temporary file left next to it
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path), ["config"])
    }

    /// Holds `file` open in a second process (`rbtestkind halte`) and returns once it is open – with `sharing` the holder
    /// lets others write and delete too (Windows; elsewhere it makes no difference).
    private func holdOpen(_ file: URL, seconds: Double, sharing: Bool = false) throws -> Process {
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: try TestEnvironment.testChildPath())
        holder.arguments = ["halte", file.path, String(seconds)] + (sharing ? ["teilen"] : [])
        try holder.run()
        let marker = file.path + ".offen"
        let start = Date()
        while !FileManager.default.fileExists(atPath: marker) {
            guard Date().timeIntervalSince(start) < 10, holder.isRunning else {
                holder.terminate()
                throw HolderFailed()
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return holder
    }

    #if os(Windows)
    /// Windows: a file another process holds open (like a sync program or virus scanner, without FILE_SHARE_DELETE)
    /// can't be replaced – after the tries the sentence, the old file unchanged; once it is let go, the write works.
    func testFileHeldOpenByAnotherProcessUnderWindows() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        try Data("alt".utf8).write(to: url)
        let holder = try holdOpen(url, seconds: 4)
        let start = Date()
        XCTAssertThrowsError(try PoolFile.writeAtomically(Data("neu".utf8), to: url)) { error in
            guard case TaskPool.PoolError.fileInUse("V-1.json") = error else { return XCTFail("\(error)") }
        }
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.55, "three more tries with their waits")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "alt")
        holder.waitUntilExit()
        try PoolFile.writeAtomically(Data("neu".utf8), to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "neu")
        let left = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasSuffix(".tmp") }
        XCTAssertEqual(left, [], "no temporary file left behind")
    }

    /// Windows, Spike RF-35 (c): Foundation's atomic write failed with „keine Berechtigung“ (513) even over a file whose
    /// holder shares deleting, and `MoveFileExW` said „in use“ (CI run 50239795075). The rename with POSIX semantics
    /// (`FileRenameInfoEx`) replaces it at once – the holder keeps reading the old content; no temporary file left.
    func testFileHeldOpenWithSharedDeleteUnderWindows() throws {
        let url = tmp.appendingPathComponent("V-2.json")
        try Data("alt".utf8).write(to: url)
        let holder = try holdOpen(url, seconds: 3, sharing: true)
        defer { holder.waitUntilExit() }
        PoolFile.lastWindowsReplace = nil
        let start = Date()
        try PoolFile.writeAtomically(Data("neu".utf8), to: url)
        print("RF-35 (c) mit Löschfreigabe: ersetzt über \(PoolFile.lastWindowsReplace ?? "?") nach \(Date().timeIntervalSince(start)) s")
        XCTAssertEqual(PoolFile.lastWindowsReplace, "FileRenameInfoEx")
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "at the first try")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "neu")
        let left = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasSuffix(".tmp") }
        XCTAssertEqual(left, [], "no temporary file left behind")
    }

    /// Windows: when neither the rename nor `MoveFileExW` works, the code of `MoveFileExW` comes back; a free file is replaced.
    func testReplaceGivesTheSystemCodeWhenNothingWorksUnderWindows() throws {
        let target = tmp.appendingPathComponent("V-3.json")
        try Data("alt".utf8).write(to: target)
        let source = tmp.appendingPathComponent("neu.tmp")
        try Data("neu".utf8).write(to: source)
        // a target in a folder that doesn't exist: both fail – the code of MoveFileExW (3, path not found) comes back
        XCTAssertEqual(PoolFile.windowsReplace(PathRules.windowsNativePath(source.path),
                                               over: PathRules.windowsNativePath(tmp.path + "/fehlt/V-3.json")), 3)
        XCTAssertNil(PoolFile.windowsReplace(PathRules.windowsNativePath(source.path), over: PathRules.windowsNativePath(target.path)))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "neu")
    }
    #else
    /// macOS and Linux: a file another process holds open is replaced at once (the rename doesn't care) – one try.
    func testFileHeldOpenByAnotherProcessIsReplacedOnPosix() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        try Data("alt".utf8).write(to: url)
        let holder = try holdOpen(url, seconds: 2)
        defer { holder.terminate(); holder.waitUntilExit() }
        try PoolFile.writeAtomically(Data("neu".utf8), to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "neu")
    }
    #endif

    func testPoolWriteSaysInUseWithoutStallingAndLeavesTheFile() throws {
        let url = tmp.appendingPathComponent("V-1.json")
        try Data("alt".utf8).write(to: url)
        let tries = TryCounter()
        PoolFile.atomicAttemptHook = { _, _ in tries.next(); throw WindowsFileError(code: 32) }
        XCTAssertThrowsError(try PoolFile.write(Data("neu".utf8), to: url, root: tmp)) { error in
            guard case TaskPool.PoolError.fileInUse("V-1.json") = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(tries.count, 4)
        XCTAssertFalse(PoolFile.stalled)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "alt")

        // the next write – the program let go of the file – works
        PoolFile.atomicAttemptHook = nil
        try PoolFile.write(Data("neu".utf8), to: url, root: tmp)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "neu")
    }
}
