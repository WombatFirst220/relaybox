import Foundation
import XCTest
@testable import RelayboxCore

/// The suffix at session and review notes (RF-79): `(Modell: opus)`, forward compatible with more pairs.
final class NoteSuffixTests: XCTestCase {
    private func note(_ text: String) -> ItemNote { ItemNote(machine: "buero-mac", text: text) }

    func testSuffixIsBuiltAtOnePlace() {
        XCTAssertEqual(ItemNote.suffix([]), "")
        XCTAssertEqual(ItemNote.suffix([(key: "Modell", value: "opus")]), "(Modell: opus)")
        XCTAssertEqual(ItemNote.suffix([(key: "Modell", value: "opus"), (key: "ab", value: "1a2b3c4d")]),
                       "(Modell: opus · ab: 1a2b3c4d)")
        let opus = ModelName("opus")
        // without a model the texts are byte-equal to before
        XCTAssertEqual(WorkItem.sessionNote(drive: .claude, machine: "m").text, "[entwickelt-mit:claude] Sitzung gestartet")
        XCTAssertEqual(WorkItem.sessionNote(drive: .claude, machine: "m", model: opus).text,
                       "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .codex, machine: "m").text,
                       "[entwickelt-mit:codex] Design-Sitzung gestartet")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .claudeDesign, machine: "m", model: opus).text,
                       "[entwickelt-mit:claude] Design-Sitzung gestartet (Modell: opus)")
        XCTAssertEqual(WorkItem.reviewNote(passed: true, reviewer: .codex, summary: "Tests grün", machine: "m").text,
                       "[pruefung:ok:codex] Tests grün")
        XCTAssertEqual(WorkItem.reviewNote(passed: true, reviewer: .codex, summary: "Tests grün", model: ModelName("gpt-x"),
                                           machine: "m").text,
                       "[pruefung:ok:codex] (Modell: gpt-x) Tests grün")
        XCTAssertEqual(WorkItem.reviewNote(passed: false, reviewer: .agy, summary: "Test fehlt", model: ModelName("gemini-x"),
                                           machine: "m").text,
                       "[pruefung:zurueck:agy] (Modell: gemini-x) Test fehlt")
    }

    func testNotesWithAndWithoutModelInEverydayWords() {
        let session = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)")
        XCTAssertEqual(session.kind, .sessionStarted(.claude))
        XCTAssertEqual(session.model, "opus")
        XCTAssertEqual(session.displayText, "Sitzung mit Claude Code gestartet (Modell opus)")
        let plainSession = note("[entwickelt-mit:claude] Sitzung gestartet")
        XCTAssertNil(plainSession.model)
        XCTAssertEqual(plainSession.displayText, "Sitzung mit Claude Code gestartet")
        let design = note("[entwickelt-mit:codex] Design-Sitzung gestartet (Modell: gpt-x)")
        XCTAssertEqual(design.model, "gpt-x")
        XCTAssertEqual(design.displayText, "Design-Sitzung mit ChatGPT (Codex) gestartet (Modell gpt-x)")

        let passed = note("[pruefung:ok:codex] (Modell: gpt-x) Tests laufen")
        XCTAssertEqual(passed.kind, .reviewPassed(reviewer: "codex"))
        XCTAssertEqual(passed.model, "gpt-x")
        XCTAssertEqual(passed.displayText, "Prüfung bestanden (ChatGPT (Codex), Modell gpt-x): Tests laufen")
        let rejected = note("[pruefung:zurueck:codex] (Modell: gpt-x) Test fehlt")
        XCTAssertEqual(rejected.displayText, "Prüfung: zurückgegeben (ChatGPT (Codex), Modell gpt-x): Test fehlt")
        XCTAssertEqual(note("[pruefung:ok:agy] (Modell: gemini-x)").displayText,
                       "Prüfung bestanden (Antigravity (Gemini), Modell gemini-x)")
        XCTAssertEqual(note("[pruefung:ok:codex] Tests laufen").displayText, "Prüfung bestanden (ChatGPT (Codex)): Tests laufen")

        // free text and the „not yet reviewed“ note carry no suffix
        XCTAssertNil(note("Erst die Achsen prüfen (Modell: opus)").model)
        XCTAssertNil(note("[ungeprueft] Fertig gebaut (Modell: opus)").model)
        XCTAssertEqual(ReviewBadge.reviewerWords("codex", model: "gpt-x"), "ChatGPT (Codex), Modell gpt-x")
        XCTAssertEqual(ReviewBadge.reviewerWords("codex", model: nil), "ChatGPT (Codex)")
    }

    func testSuffixWithInvalidNameIsOrdinaryText() {
        let session = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: a b)")
        XCTAssertNil(session.model)
        XCTAssertEqual(session.displayText, "Sitzung mit Claude Code gestartet")
        let review = note("[pruefung:ok:codex] (Modell: -x) Tests laufen")
        XCTAssertNil(review.model)
        XCTAssertEqual(review.displayText, "Prüfung bestanden (ChatGPT (Codex)): (Modell: -x) Tests laufen")
        // a summary starting with a bracket of its own stays as it is
        let own = note("[pruefung:ok:codex] (Tests nicht ausgeführt) Sieht gut aus")
        XCTAssertNil(own.model)
        XCTAssertEqual(own.displayText, "Prüfung bestanden (ChatGPT (Codex)): (Tests nicht ausgeführt) Sieht gut aus")
        let otherKey = note("[pruefung:ok:codex] (Hinweis: kurz) Sieht gut aus")
        XCTAssertNil(otherKey.model)
        XCTAssertEqual(otherKey.displayText, "Prüfung bestanden (ChatGPT (Codex)): (Hinweis: kurz) Sieht gut aus")
    }

    func testSuffixIsForwardCompatible() {
        let later = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4d)")
        XCTAssertEqual(later.model, "opus")
        XCTAssertEqual(later.suffixValues, ["Modell": "opus", "ab": "1a2b3c4d"])
        let reordered = note("[entwickelt-mit:claude] Sitzung gestartet (ab: 1a2b3c4d · Modell: opus · neu: x)")
        XCTAssertEqual(reordered.model, "opus")
        XCTAssertEqual(reordered.displayText, "Sitzung mit Claude Code gestartet (Modell opus)")
        let invalidModel = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: a b · ab: 1a2b3c4d)")
        XCTAssertNil(invalidModel.model)
        XCTAssertEqual(invalidModel.suffixValues, ["ab": "1a2b3c4d"])
        // a pair without „: “ is skipped on its own
        let broken = note("[entwickelt-mit:claude] Sitzung gestartet (kaputt · Modell: opus)")
        XCTAssertEqual(broken.model, "opus")
        let onlyStart = note("[entwickelt-mit:claude] Sitzung gestartet (ab: 1a2b3c4d)")
        XCTAssertNil(onlyStart.model)
        XCTAssertEqual(onlyStart.displayText, "Sitzung mit Claude Code gestartet")
        let review = note("[pruefung:ok:codex] (neu: x · Modell: gpt-x) Gut")
        XCTAssertEqual(review.model, "gpt-x")
        XCTAssertEqual(review.displayText, "Prüfung bestanden (ChatGPT (Codex), Modell gpt-x): Gut")
    }

    func testBadgeAndBuildersAreTheSameWithSuffix() {
        func item(_ texts: [String]) -> WorkItem {
            var item = WorkItem(project: "wetterstation", title: "Regenmenge")
            item.notes = texts.map { note($0) }
            return item
        }
        let plain = item(["[entwickelt-mit:claude] Sitzung gestartet", "[entwickelt-mit:codex] Design-Sitzung gestartet",
                          "[pruefung:ok:agy] Gut"])
        let withModel = item(["[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)",
                              "[entwickelt-mit:codex] Design-Sitzung gestartet (Modell: gpt-x)",
                              "[pruefung:ok:agy] (Modell: gemini-x) Gut"])
        XCTAssertEqual(plain.developerDrives, withModel.developerDrives)
        XCTAssertEqual(withModel.developerDrives, [.claude, .codex])
        XCTAssertEqual(plain.reviewBadge, .passed(reviewer: "agy", summary: "Gut"))
        XCTAssertEqual(withModel.reviewBadge, .passed(reviewer: "agy", summary: "Gut", model: "gemini-x"))
        XCTAssertEqual(item(["[pruefung:zurueck:codex] (Modell: gpt-x) Test fehlt"]).reviewBadge,
                       .rejected(reviewer: "codex", summary: "Test fehlt", model: "gpt-x"))
        // a session after the verdict still voids it
        XCTAssertEqual(item(["[pruefung:ok:agy] (Modell: gemini-x) Gut",
                             "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)"]).reviewBadge, .unreviewed)
    }

    // MARK: Older versions

    /// A copy of the note and its reading in Relaybox 1.0.1: only `id`, `date`, `machine`, `text`; markers by prefix.
    private struct OldNote: Codable {
        var id: String
        var date: Date
        var machine: String
        var text: String
    }

    private struct OldItem: Codable {
        var id: String
        var title: String
        var notes: [OldNote]
    }

    private enum OldBadge: Equatable {
        case passed(reviewer: String, summary: String)
        case rejected(reviewer: String, summary: String)
        case unreviewed
        case none
    }

    /// `ItemNote.marker` and `WorkItem.reviewBadge` / `developerDrives` of 1.0.1, reduced to what is compared.
    private static func oldMarker(_ text: String) -> (kind: String, value: String, rest: String) {
        for prefix in ["[entwickelt-mit:", "[pruefung:ok:", "[pruefung:zurueck:"] where text.hasPrefix(prefix) {
            let start = text.index(text.startIndex, offsetBy: prefix.count)
            guard let end = text[start...].firstIndex(of: "]") else { break }
            return (prefix, String(text[start..<end]),
                    String(text[text.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if text.hasPrefix("[ungeprueft]") { return ("[ungeprueft]", "", "") }
        return ("", "", text)
    }

    private static func oldBadge(_ notes: [OldNote]) -> OldBadge {
        var sawNewerSession = false
        for n in notes.reversed() {
            let m = oldMarker(n.text)
            switch m.kind {
            case "[entwickelt-mit:": sawNewerSession = true
            case "": continue
            case _ where sawNewerSession: return .unreviewed
            case "[pruefung:ok:": return .passed(reviewer: m.value, summary: m.rest)
            case "[pruefung:zurueck:": return .rejected(reviewer: m.value, summary: m.rest)
            default: return .unreviewed
            }
        }
        return .none
    }

    private static func oldDevelopers(_ notes: [OldNote]) -> [DriveKind] {
        var rounds: [[DriveKind]] = [[]]
        for n in notes {
            let m = oldMarker(n.text)
            if m.kind == "[pruefung:ok:" { rounds.append([]) }
            if m.kind == "[entwickelt-mit:", let kind = DriveKind.fromCLI(m.value) {
                rounds[rounds.count - 1].removeAll { $0 == kind }
                rounds[rounds.count - 1].append(kind)
            }
        }
        return rounds.last { !$0.isEmpty } ?? []
    }

    func testOlderVersionReadsNotesWithSuffix() throws {
        var item = WorkItem(project: "wetterstation", title: "Regenmenge")
        item.notes = [
            WorkItem.sessionNote(drive: .claude, machine: "buero-mac", model: ModelName("opus")),
            WorkItem.designSessionNote(drive: .agy, machine: "buero-mac", model: ModelName("gemini-x")),
            WorkItem.reviewNote(passed: true, reviewer: .codex, summary: "Tests grün", model: ModelName("gpt-x"),
                                machine: "buero-mac"),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(item)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(OldItem.self, from: data)
        XCTAssertEqual(old.notes.map(\.text), item.notes.map(\.text))
        // 1.0.1 keeps the markers and the reviewer; it shows the suffix as part of the summary
        XCTAssertEqual(Self.oldBadge(old.notes), .passed(reviewer: "codex", summary: "(Modell: gpt-x) Tests grün"))
        XCTAssertEqual(Self.oldDevelopers(old.notes), [.claude, .agy])
        // a session after the verdict voids it there as well
        let later = old.notes + [OldNote(id: "x", date: Date(), machine: "m",
                                         text: "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)")]
        XCTAssertEqual(Self.oldBadge(later), .unreviewed)
        // and this version reads back what it wrote
        let back = try decoder.decode(WorkItem.self, from: data)
        XCTAssertEqual(back.reviewBadge, .passed(reviewer: "codex", summary: "Tests grün", model: "gpt-x"))
        XCTAssertEqual(back.developerDrives, item.developerDrives)
    }
}
