// RF-35 (h): Does `_write` in text mode turn `\n` into `\r\n`? Checked on a file opened in text and in binary mode, on
// the mode of stdout (`_setmode` tells the previous one) and on what `print` and `FileHandle.standardOutput` write into a
// file that is stdout of a child. For RF-37.
//   h-textmodus.exe          the probe
//   h-textmodus.exe kind     (inner) writes "a\nb\n" with print and with FileHandle
import Foundation
import ucrt

// the values from fcntl.h, share.h and sys/stat.h (written out: not every one of these headers may be in the module)
let oWriteOnly: Int32 = 0x0001, oCreate: Int32 = 0x0100, oTruncate: Int32 = 0x0200
let oText: Int32 = 0x4000, oBinary: Int32 = 0x8000
let shareDenyNone: Int32 = 0x40
let permissionReadWrite: Int32 = 0x0100 | 0x0080

func bytesText(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined(separator: " ") }

if CommandLine.arguments.dropFirst().first == "kind" {
    print("a\nb")
    FileHandle.standardOutput.write(Data("c\nd\n".utf8))
    exit(0)
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rbspike-h-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

for (name, mode) in [("Textmodus", oText), ("Binärmodus", oBinary)] {
    let file = dir.appendingPathComponent("\(name).txt").path
    var fd: Int32 = -1
    let opened = _sopen_s(&fd, file, oWriteOnly | oCreate | oTruncate | mode, shareDenyNone, permissionReadWrite)
    guard opened == 0, fd >= 0 else {
        print("\(name): _sopen_s Fehler \(opened)")
        continue
    }
    let text = Array("a\nb\n".utf8)
    let written = text.withUnsafeBytes { _write(fd, $0.baseAddress, UInt32($0.count)) }
    _close(fd)
    let data = (try? Data(contentsOf: URL(fileURLWithPath: file))) ?? Data()
    print("\(name): _write meldet \(written) Bytes · Datei enthält \(data.count) Bytes: \(bytesText(data))")
}

let previous = _setmode(1, oBinary)
_ = _setmode(1, previous)
print("stdout (fd 1) war im \(previous == oText ? "Textmodus" : previous == oBinary ? "Binärmodus" : "Modus \(previous)")")

let me = Bundle.main.executablePath ?? CommandLine.arguments[0]
let outFile = dir.appendingPathComponent("kind-stdout.txt")
FileManager.default.createFile(atPath: outFile.path, contents: Data())
if let handle = FileHandle(forWritingAtPath: outFile.path) {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: me)
    child.arguments = ["kind"]
    child.standardOutput = handle
    do {
        try child.run()
        child.waitUntilExit()
        try? handle.close()
        let data = (try? Data(contentsOf: outFile)) ?? Data()
        print("Kind mit stdout in eine Datei (print \"a\\nb\", dann FileHandle \"c\\nd\\n\"): \(data.count) Bytes: \(bytesText(data))")
    } catch {
        print("Kind startet nicht – \(error.localizedDescription)")
    }
}
try? FileManager.default.removeItem(at: dir)
