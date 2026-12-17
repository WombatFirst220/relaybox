import Foundation
import XCTest
@testable import RelayboxCore

/// The recycle bin under Windows (RF-39): the decisions of `Trash.moveToWindowsRecycleBin` with simulated answers of
/// Windows on every system – a folder is put into the bin only on a fixed drive that has one, and it is never deleted
/// for good without a word. The real bin only under Windows (CI job `test-windows`).
final class WindowsRecycleBinTests: XCTestCase {
    /// A simulated drive: which paths exist, what the drive is, what the shell does with a delete. Only used on the
    /// test's own thread (`moveToWindowsRecycleBin` asks synchronously).
    private final class FakeWindows: @unchecked Sendable {
        var existing: Set<String>
        var driveType: UInt32 = Trash.WindowsRecycleBin.fixedDrive
        var hasBin = true
        var volumeRoot: String?
        /// What the shell does: removes the path (into the bin) and answers with this result – or leaves it.
        var removes = true
        var result = Trash.ShellDeleteResult(code: 0, aborted: false)
        /// What the bin holds before and after the delete (nil: unknown).
        var binBefore: Trash.RecycleBinContents?
        var binAfter: Trash.RecycleBinContents?
        private(set) var deleted: [String] = []
        private(set) var askedRoots: [String] = []

        init(existing: Set<String>) { self.existing = existing }

        var bin: Trash.WindowsRecycleBin {
            Trash.WindowsRecycleBin(
                volumeRoot: { [self] _ in volumeRoot },
                driveType: { [self] root in
                    askedRoots.append(root)
                    return driveType
                },
                hasRecycleBin: { [self] _ in hasBin },
                delete: { [self] path in
                    deleted.append(path)
                    if removes { existing.remove(path) }
                    return result
                },
                exists: { [self] path in existing.contains(path) },
                contents: { [self] _ in deleted.isEmpty ? binBefore : binAfter }
            )
        }
    }

    private let folder = "C:\\Users\\anna\\Developer\\wetterstation"

    func testFolderGoesIntoTheRecycleBinOfAFixedDrive() {
        let windows = FakeWindows(existing: [folder])
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .trashed(nil))
        XCTAssertEqual(windows.deleted, [folder])
        XCTAssertEqual(windows.askedRoots, ["C:\\"])
    }

    func testFoundationFormOfThePathBecomesAWindowsPath() {
        // Foundation may write `/C:/Users/…` – the shell only takes `C:\Users\…`
        let windows = FakeWindows(existing: [folder])
        XCTAssertEqual(Trash.moveToWindowsRecycleBin("/C:/Users/anna/Developer/wetterstation", using: windows.bin), .trashed(nil))
        XCTAssertEqual(windows.deleted, [folder])
    }

    func testDriveWithoutRecycleBinLeavesTheFolder() {
        let windows = FakeWindows(existing: [folder])
        windows.hasBin = false
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .leftForGood(Trash.noRecycleBin))
        XCTAssertEqual(windows.deleted, [], "never handed to the shell – it would delete for good")
        XCTAssertTrue(windows.existing.contains(folder))
    }

    func testNetworkAndRemovableDrivesLeaveTheFolder() {
        for type: UInt32 in [2, 4, 5, 6, 0, 1] {  // removable, remote, CD-ROM, RAM disk, unknown, no root
            let windows = FakeWindows(existing: [folder])
            windows.driveType = type
            XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .leftForGood(Trash.noRecycleBin), "type \(type)")
            XCTAssertEqual(windows.deleted, [])
        }
        let share = "\\\\bauserver\\projekte\\wetterstation"
        let windows = FakeWindows(existing: [share])
        windows.driveType = 4
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(share, using: windows.bin), .leftForGood(Trash.noRecycleBin))
        XCTAssertEqual(windows.askedRoots, ["\\\\bauserver\\projekte\\"])
    }

    func testVolumeRootFromWindowsWinsOverTheDriveLetter() {
        // a drive mounted into a folder: the bin of that drive counts, not the one of C:
        let windows = FakeWindows(existing: [folder])
        windows.volumeRoot = "C:\\Users\\anna\\Developer\\"
        _ = Trash.moveToWindowsRecycleBin(folder, using: windows.bin)
        XCTAssertEqual(windows.askedRoots, ["C:\\Users\\anna\\Developer\\"])
    }

    func testTooLargeFolderStaysWhenTheWarningIsDeclined() {
        let windows = FakeWindows(existing: [folder])
        windows.removes = false
        windows.result = Trash.ShellDeleteResult(code: 0, aborted: true)
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .leftForGood(Trash.tooLargeForRecycleBin))
        XCTAssertTrue(windows.existing.contains(folder))
    }

    func testFolderStillThereAfterAnErrorMayBeTriedAgain() {
        let windows = FakeWindows(existing: [folder])
        windows.removes = false
        windows.result = Trash.ShellDeleteResult(code: 0x20, aborted: false)
        guard case .left(let why) = Trash.moveToWindowsRecycleBin(folder, using: windows.bin) else {
            return XCTFail("a folder that is still there after an error may be tried again")
        }
        XCTAssertEqual(why, "Windows konnte den Ordner nicht in den Papierkorb legen (Fehler 0x20) – vielleicht hält ein "
                       + "anderes Programm eine Datei darin offen")
    }

    func testGoneFolderCountsAsTrashedEvenWithAnErrorCode() {
        // the shell may report an error for a part, but the folder itself is in the bin
        let windows = FakeWindows(existing: [folder])
        windows.result = Trash.ShellDeleteResult(code: 0x7C, aborted: false)
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .trashed(nil))
    }

    func testGoneFolderThatDidNotReachTheBinIsNeverReportedAsTrashed() {
        // too large for the bin, and the question of Windows was answered with „Ja“: gone for good
        let windows = FakeWindows(existing: [folder])
        windows.binBefore = Trash.RecycleBinContents(items: 4, bytes: 1_000)
        windows.binAfter = Trash.RecycleBinContents(items: 4, bytes: 1_000)
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .deletedForGood(Trash.deletedForGoodByWindows))
        XCTAssertEqual(Trash.deletedForGoodByWindows, "Windows hat den Ordner endgültig gelöscht statt in den Papierkorb "
                       + "gelegt – er war wohl zu groß dafür, und die Frage von Windows wurde mit „Ja“ beantwortet")
        // one entry more – or old entries thrown out to make room, but more bytes: in the bin
        for after in [Trash.RecycleBinContents(items: 5, bytes: 1_000), Trash.RecycleBinContents(items: 2, bytes: 1_500)] {
            let w = FakeWindows(existing: [folder])
            w.binBefore = Trash.RecycleBinContents(items: 4, bytes: 1_000)
            w.binAfter = after
            XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: w.bin), .trashed(nil), "\(after)")
        }
        // unknown before or after: as before, in the bin
        let unknown = FakeWindows(existing: [folder])
        unknown.binBefore = Trash.RecycleBinContents(items: 4, bytes: 1_000)
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: unknown.bin), .trashed(nil))
    }

    func testMissingFolderIsNotHandedToTheShell() {
        let windows = FakeWindows(existing: [])
        XCTAssertEqual(Trash.moveToWindowsRecycleBin(folder, using: windows.bin), .left("\(folder) gibt es nicht"))
        XCTAssertEqual(windows.deleted, [])
    }

    func testShellGetsADoubleNullTerminatedFullPath() {
        let list = Trash.shellPathList("/C:/Users/anna/ä")
        XCTAssertEqual(Array(list.suffix(2)), [0, 0])
        XCTAssertEqual(String(decoding: list.dropLast(2), as: UTF16.self), "C:\\Users\\anna\\ä")
        XCTAssertFalse(list.dropLast(2).contains(0))
    }

    func testShellFlagsPutIntoTheBinAndWarnBeforeDeletingForGood() {
        XCTAssertEqual(Trash.shellDeleteFlags & 0x0040, 0x0040, "FOF_ALLOWUNDO")
        XCTAssertEqual(Trash.shellDeleteFlags & 0x4000, 0x4000, "FOF_WANTNUKEWARNING")
        XCTAssertEqual(Trash.shellDeleteFlags & 0x0010, 0x0010, "FOF_NOCONFIRMATION")
        XCTAssertEqual(Trash.shellDeleteFlags & 0x0004, 0x0004, "FOF_SILENT")
        XCTAssertEqual(Trash.shellDeleteFlags & 0x0400, 0x0400, "FOF_NOERRORUI – an error comes back as a code, no window")
        XCTAssertEqual(Trash.shellDeleteFlags, 0x4454)
        XCTAssertEqual(Trash.shellDeleteFunction, 3, "FO_DELETE")
    }

    func testVolumeRootOfWindowsPaths() {
        XCTAssertEqual(PathRules.windowsVolumeRoot("C:\\Users\\anna"), "C:\\")
        XCTAssertEqual(PathRules.windowsVolumeRoot("/D:/Daten/x"), "D:\\")
        XCTAssertEqual(PathRules.windowsVolumeRoot("C:\\"), "C:\\")
        XCTAssertEqual(PathRules.windowsVolumeRoot("\\\\bauserver\\projekte\\x\\y"), "\\\\bauserver\\projekte\\")
        XCTAssertEqual(PathRules.windowsVolumeRoot("//bauserver/projekte"), "\\\\bauserver\\projekte\\")
        XCTAssertNil(PathRules.windowsVolumeRoot("\\\\bauserver"))
        XCTAssertNil(PathRules.windowsVolumeRoot("Developer\\x"))
        XCTAssertNil(PathRules.windowsVolumeRoot("C:x"))
    }

    #if os(Windows)
    func testRealRecycleBinTakesATempFolder() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-papierkorb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("inhalt.txt"))
        let root = try XCTUnwrap(PathRules.windowsVolumeRoot(dir.path))
        let before = try XCTUnwrap(Trash.WindowsRecycleBin.itemCount(root: root), "the temp drive of the CI has a recycle bin")
        XCTAssertEqual(Trash.moveToTrash(dir), .trashed(nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(Trash.WindowsRecycleBin.itemCount(root: root), before + 1)
    }
    #endif
}
