// RF-35 (b): Is there `FileManager.trashItem` under Windows – and what does it do? Whether it builds at all is part of
// the answer (run-spike.ps1 notes a failed build as „gibt es nicht“). Argument: further folders to try it in (the
// `subst` drive, the network drive).
import Foundation

var folders = [FileManager.default.temporaryDirectory.path]
folders.append(contentsOf: CommandLine.arguments.dropFirst())
for folder in folders {
    let dir = URL(fileURLWithPath: folder).appendingPathComponent("rbspike-b-\(ProcessInfo.processInfo.processIdentifier)")
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("weg.txt")
        try Data("x".utf8).write(to: file)
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            print("\(folder): trashItem ohne Fehler · Datei noch da: \(FileManager.default.fileExists(atPath: file.path))")
        } catch {
            let ns = error as NSError
            print("\(folder): trashItem wirft \(ns.domain) \(ns.code) – \(ns.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: dir)
    } catch {
        print("\(folder): Vorbereitung fehlgeschlagen – \(error.localizedDescription)")
    }
}
