import Foundation
import RelayboxCore

/// Where `rb-dienst` writes and reads – exchangeable, so tests see every line and answer every question.
public struct DienstIO: @unchecked Sendable {
    public var write: (String) -> Void
    /// A question without a line end after it (the answer follows on the same line).
    public var prompt: (String) -> Void
    public var writeError: (String) -> Void
    public var readLine: () -> String?
    /// Colours on stdout (a terminal, colour allowed – `TerminalColor.usable`).
    public var color: Bool

    public init(write: @escaping (String) -> Void, prompt: ((String) -> Void)? = nil, writeError: @escaping (String) -> Void,
                readLine: @escaping () -> String?, color: Bool = false) {
        self.write = write
        self.prompt = prompt ?? write
        self.writeError = writeError
        self.readLine = readLine
        self.color = color
    }

    /// The terminal of this process.
    public static func terminal(environment: [String: String]) -> DienstIO {
        DienstIO(write: { print($0); Console.flush() },
                 prompt: { print($0, terminator: ""); Console.flush() },
                 writeError: { Console.flush(); Console.writeError($0 + "\n") },
                 readLine: { Console.readLine() },
                 color: TerminalColor.usable(environment: environment, isTerminal: Console.isTerminal(.stdout)))
    }

    private func ansi(_ code: String, _ text: String) -> String { color ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text }

    public func line(_ text: String = "") { write(text) }
    public func ok(_ text: String) { write("  \(ansi("32", "✓")) \(text)") }
    public func fail(_ text: String) { write("  \(ansi("31", "✗")) \(text)") }
    public func warn(_ text: String) { write("  \(ansi("33", "!")) \(text)") }
    public func info(_ text: String) { write("  \(ansi("36", "•")) \(text)") }
    public func dim(_ text: String) { write("  \(ansi("2", text))") }
    public func bold(_ text: String) -> String { ansi("1", text) }
    /// An error line on stderr („✗ …“, never coloured – stderr may be a log).
    public func error(_ text: String) { writeError("  ✗ \(text)") }

    /// Asks `question` (with the default in brackets, when there is one) and returns the answer without blanks around
    /// it; the default for an empty answer; nil at the end of the input.
    public func ask(_ question: String, default value: String? = nil) -> String? {
        let suffix = value.map { $0.isEmpty ? "" : " [\($0)]" } ?? ""
        prompt("\(question)\(suffix) ")
        guard let answer = readLine() else { return nil }
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (value ?? "") : trimmed
    }
}
