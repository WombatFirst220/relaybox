import Foundation
import RelayboxCore
#if canImport(AppKit)
import AppKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum UI {
    static let useColor: Bool = {
        if ProcessInfo.processInfo.environment["NO_COLOR"] != nil { return false }
        return isatty(STDOUT_FILENO) != 0
    }()

    static func ansi(_ code: String, _ text: String) -> String {
        useColor ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
    }

    static func bold(_ s: String) -> String { ansi("1", s) }
    static func dim(_ s: String) -> String { ansi("2", s) }
    static func cyan(_ s: String) -> String { ansi("36", s) }
    static func green(_ s: String) -> String { ansi("32", s) }
    static func yellow(_ s: String) -> String { ansi("33", s) }
    static func red(_ s: String) -> String { ansi("31", s) }
    static func magenta(_ s: String) -> String { ansi("35", s) }

    static func pad(_ s: String, to width: Int) -> String {
        if s.count >= width { return String(s.prefix(width)) }
        return s + String(repeating: " ", count: width - s.count)
    }

    static func header(_ title: String, subtitle: String = "") {
        print()
        let sub = subtitle.isEmpty ? "" : "  \(dim("·"))  \(dim(subtitle))"
        print("  \(bold(cyan(title)))\(sub)")
        print("  \(dim(String(repeating: "─", count: 64)))")
    }

    static func section(_ title: String, count: Int? = nil) {
        print()
        let c = count.map { dim(" (\($0))") } ?? ""
        print("  \(bold(title))\(c)")
    }

    static func ok(_ msg: String) { print("  \(green("✓")) \(msg)") }
    static func info(_ msg: String) { print("  \(cyan("•")) \(msg)") }
    static func warn(_ msg: String) { print("  \(yellow("!")) \(msg)") }
    static func err(_ msg: String) { Console.flush(); Console.writeError("  \(red("✗")) \(msg)\n") }

    static func ask(_ prompt: String, defaultValue: String = "") -> String {
        let def = defaultValue.isEmpty ? "" : " \(dim("[\(defaultValue)]"))"
        print("  \(bold(prompt))\(def): ", terminator: "")
        Console.flush()
        let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return line.isEmpty ? defaultValue : line
    }

    static func confirm(_ prompt: String, defaultYes: Bool = false) -> Bool {
        let hint = defaultYes ? "J/n" : "j/N"
        let ans = ask("\(prompt) [\(hint)]").lowercased()
        if ans.isEmpty { return defaultYes }
        return ans == "j" || ans == "ja" || ans == "y" || ans == "yes"
    }
}

enum ClipboardAttachment {
    enum ClipError: LocalizedError {
        case noImage
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .noImage: "Kein Bild/Screenshot in der Zwischenablage gefunden."
            case .saveFailed(let msg): "Screenshot konnte nicht gespeichert werden: \(msg)"
            }
        }
    }

    static func saveScreenshot(to item: WorkItem, pool: TaskPool) -> Result<String, ClipError> {
        let data: Data?
        #if os(macOS)
        let pb = NSPasteboard.general
        if let png = pb.data(forType: .png) {
            data = png
        } else if let tiff = pb.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
            data = png
        } else {
            data = nil
        }
        #else
        data = readLinuxClipboardPNG()
        #endif

        guard let pngData = data, !pngData.isEmpty else {
            return .failure(.noImage)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "screenshot-\(formatter.string(from: Date())).png"
        do {
            _ = try pool.saveAttachment(data: pngData, filename: filename, to: item)
            return .success(filename)
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }
    }

    #if !os(macOS)
    private static func readLinuxClipboardPNG() -> Data? {
        for (bin, args) in [("wl-paste", ["--type", "image/png"]), ("xclip", ["-selection", "clipboard", "-t", "image/png", "-o"])] {
            guard let exe = AIRunner.findBinary(bin) else { continue }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let d = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 && !d.isEmpty { return d }
            }
        }
        return nil
    }
    #endif
}
