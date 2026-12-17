import Foundation
import RelayboxCore
#if canImport(AppKit)
import AppKit
#endif

enum UI {
    /// Colour is decided per stream: text on stdout only when stdout is a terminal, error lines on stderr only when
    /// stderr is one – and neither with a non-empty `NO_COLOR` or `TERM=dumb` (`TerminalColor.allowed`).
    static let useColorOut: Bool = {
        TerminalColor.usable(environment: ProcessInfo.processInfo.environment, isTerminal: Console.isTerminal(.stdout))
    }()
    static let useColorErr: Bool = {
        TerminalColor.usable(environment: ProcessInfo.processInfo.environment, isTerminal: Console.isTerminal(.stderr))
    }()

    /// stdout is a terminal (git may ask for a login there).
    static var isTerminal: Bool { Console.isTerminal(.stdout) }

    /// Before a call that talks to the git server: names the project, so a question git asks in the terminal stands
    /// under it (only in a terminal).
    static func announce(_ project: String) {
        guard isTerminal else { return }
        print("  \(dim("• \(t(project)) …"))")
        Console.flush()
    }

    static func ansi(_ code: String, _ text: String, enabled: Bool = useColorOut) -> String {
        enabled ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
    }

    /// Pool/git/AI text in a one-line spot, without control characters (`TerminalText.line`).
    static func t(_ s: String) -> String { TerminalText.line(s) }
    /// Pool/git/AI text that may span lines: control characters go, line breaks and tabs stay (`TerminalText.block`).
    static func tb(_ s: String) -> String { TerminalText.block(s) }

    static func bold(_ s: String) -> String { ansi("1", s) }
    static func dim(_ s: String) -> String { ansi("2", s) }
    static func cyan(_ s: String) -> String { ansi("36", s) }
    static func green(_ s: String) -> String { ansi("32", s) }
    static func yellow(_ s: String) -> String { ansi("33", s) }
    static func red(_ s: String) -> String { ansi("31", s) }
    static func magenta(_ s: String) -> String { ansi("35", s) }
    /// Styles for text that goes to stderr (coloured only when stderr is a terminal).
    enum ToErr {
        static func dim(_ s: String) -> String { ansi("2", s, enabled: useColorErr) }
        static func cyan(_ s: String) -> String { ansi("36", s, enabled: useColorErr) }
        static func red(_ s: String) -> String { ansi("31", s, enabled: useColorErr) }
        static func yellow(_ s: String) -> String { ansi("33", s, enabled: useColorErr) }
    }

    /// Pads to a visible width in terminal columns (`TerminalText.width`). Colored strings (ANSI escapes) are never cut,
    /// so a reset code can't get lost.
    static func pad(_ s: String, to width: Int) -> String {
        let visible = visibleWidth(s)
        if visible >= width {
            return s.contains("\u{1B}") ? s : TerminalText.prefix(s, width: width)
        }
        return s + String(repeating: " ", count: width - visible)
    }

    /// Columns of `s` without its colour codes.
    static func visibleWidth(_ s: String) -> Int {
        var plain = ""
        var inEscape = false
        for ch in s {
            if inEscape {
                if ch.isLetter { inEscape = false }
            } else if ch == "\u{1B}" {
                inEscape = true
            } else {
                plain.append(ch)
            }
        }
        return TerminalText.width(plain)
    }

    /// Title line, optional dimmed `note` line below it, then a rule.
    static func header(_ title: String, subtitle: String = "", note: String? = nil) {
        print()
        let sub = subtitle.isEmpty ? "" : "  \(dim("·"))  \(dim(subtitle))"
        print("  \(bold(cyan(title)))\(sub)")
        if let note { print("  \(dim(note))") }
        print("  \(dim(String(repeating: "─", count: 64)))")
    }

    /// Section title with an optional count „(n)“ and an optional dimmed note after „ · “.
    /// `tag` stands in brackets right behind the title („wetterstation (gemeinsam) (3)“), `note` at the end.
    static func section(_ title: String, tag: String? = nil, count: Int? = nil, note: String? = nil) {
        print()
        let t = tag.map { dim(" (\($0))") } ?? ""
        let c = count.map { dim(" (\($0))") } ?? ""
        let n = note.map { dim(" · \($0)") } ?? ""
        print("  \(bold(title))\(t)\(c)\(n)")
    }

    static func ok(_ msg: String) { print("  \(green("✓")) \(msg)") }
    static func info(_ msg: String) { print("  \(cyan("•")) \(msg)") }
    static func warn(_ msg: String) { print("  \(yellow("!")) \(msg)") }
    static func err(_ msg: String) { Console.flush(); Console.writeError("  \(ToErr.red("✗")) \(msg)\n") }
    /// A block on stderr: the first line with `mark` (`!` yellow, `✗` red), every further line as a point (`•`).
    static func errBlock(_ lines: [String], mark: String) {
        guard let head = lines.first else { return }
        Console.flush()
        let marked = mark == "✗" ? ToErr.red(mark) : ToErr.yellow(mark)
        Console.writeError("  \(marked) \(t(head))\n")
        for line in lines.dropFirst() { Console.writeError("  \(ToErr.cyan("•")) \(t(line))\n") }
    }
    /// A hint that belongs to an error (`err`): same look as `info`, but on stderr with it.
    static func errHint(_ msg: String) { Console.flush(); Console.writeError("  \(ToErr.cyan("•")) \(msg)\n") }

    /// Reads the pool with `body`. Takes it longer than two seconds, a line on stderr says why one waits (a sync folder
    /// that still downloads), then every ten seconds that it is still reading – only when stderr is a terminal.
    /// For reading only: nothing that starts git or an AI (they may ask something in the terminal).
    static func whilePoolLoads<T>(_ body: () -> T) -> T {
        guard Console.isTerminal(.stderr) else { return body() }
        Console.flush()  // what stdout already printed (a header) stands above the line
        let said = FirstTime()
        let notice = SlowNotice { seconds in
            let text = said.take() ? PoolLoadNotice.first : PoolLoadNotice.later(seconds: seconds)
            Console.writeError("  \(ToErr.cyan("•")) \(ToErr.dim(text))\n")
        }
        defer { notice.stop() }
        return body()
    }

    /// Asks for one line. An empty answer gives `defaultValue`; end of input (no terminal, closed pipe)
    /// gives `eofValue` when set, otherwise also `defaultValue`.
    static func ask(_ prompt: String, defaultValue: String = "", eofValue: String? = nil) -> String {
        let def = defaultValue.isEmpty ? "" : " \(dim("[\(defaultValue)]"))"
        print("  \(bold(prompt))\(def): ", terminator: "")
        Console.flush()
        guard let raw = Console.readLine() else { return eofValue ?? defaultValue }
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? defaultValue : line
    }

    /// Yes/no question that tells „no answer possible“ (end of input) apart: nil then.
    static func confirmAnswer(_ prompt: String, defaultYes: Bool = false) -> Bool? {
        let hint = defaultYes ? "J/n" : "j/N"
        print("  \(bold("\(prompt) [\(hint)]")): ", terminator: "")
        Console.flush()
        guard let raw = Console.readLine() else { return nil }
        let ans = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ans.isEmpty { return defaultYes }
        return ans == "j" || ans == "ja" || ans == "y" || ans == "yes"
    }

    /// Yes/no question. An empty answer (Enter) gives `defaultYes`; end of input (no terminal, closed pipe)
    /// gives `onEOF` when set, otherwise also `defaultYes`.
    static func confirm(_ prompt: String, defaultYes: Bool = false, onEOF: Bool? = nil) -> Bool {
        let hint = defaultYes ? "J/n" : "j/N"
        print("  \(bold("\(prompt) [\(hint)]")): ", terminator: "")
        Console.flush()
        guard let raw = Console.readLine() else { return onEOF ?? defaultYes }
        let ans = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ans.isEmpty { return defaultYes }
        return ans == "j" || ans == "ja" || ans == "y" || ans == "yes"
    }
}

/// True on the first `take()` only. For `SlowNotice`, whose calls come one after another on one queue.
final class FirstTime: @unchecked Sendable {
    private var done = false
    func take() -> Bool {
        defer { done = true }
        return !done
    }
}

enum ClipboardAttachment {
    enum ClipError: LocalizedError {
        case noImage
        /// Linux: neither `wl-paste` nor `xclip` is installed – rb can't read the clipboard at all.
        case toolMissing
        /// Windows: PowerShell is missing, blocked or failed.
        case unreadable
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .noImage: "Kein Bild/Screenshot in der Zwischenablage gefunden."
            case .toolMissing: "Für Bilder aus der Zwischenablage fehlt wl-paste (wl-clipboard) oder xclip."
            case .unreadable: WindowsClipboard.unreadableMessage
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
        #elseif os(Windows)
        switch WindowsClipboard.readPNG() {
        case .image(let png): data = png
        case .noImage: data = nil
        case .unreadable: return .failure(.unreadable)
        }
        #else
        switch readLinuxClipboardPNG() {
        case .image(let png): data = png
        case .noImage: data = nil
        case .noTool: return .failure(.toolMissing)
        }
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

    #if !os(macOS) && !os(Windows)
    /// What reading the Linux clipboard gave: an image, none, or no tool to ask (so the message can say what's missing).
    private enum LinuxClipboard {
        case image(Data)
        case noImage
        case noTool
    }

    private static func readLinuxClipboardPNG() -> LinuxClipboard {
        var foundTool = false
        for (bin, args) in [("wl-paste", ["--type", "image/png"]), ("xclip", ["-selection", "clipboard", "-t", "image/png", "-o"])] {
            guard let exe = AIRunner.findBinary(bin) else { continue }
            foundTool = true
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let d = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 && !d.isEmpty { return .image(d) }
            }
        }
        return foundTool ? .noImage : .noTool
    }
    #endif
}
