import Foundation
import XCTest
@testable import RelayboxCore

/// „in Arbeit bei <Name>“ (RF-29): who last started building on an item of a shared backlog.
final class WorkingAuthorTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// 15.12.2026, 09:30 UTC.
    private let day = Date(timeIntervalSince1970: 1_797_327_000)

    private func session(_ author: String?, at date: Date, machine: String = "buero-mac") -> ItemNote {
        var note = WorkItem.sessionNote(drive: .claude, machine: machine)
        note.date = date
        note.author = author
        return note
    }

    private func item(_ notes: [ItemNote], stage: Stage = .build) -> WorkItem {
        WorkItem(number: 12, project: "wetterstation", title: "Messwerte glätten", stage: stage, notes: notes)
    }

    func testWithoutAuthorNobodyIsShown() {
        // a private item: its notes carry no name
        let it = item([session(nil, at: day)])
        XCTAssertNil(it.workingAuthor)
        XCTAssertNil(it.workingBadge(me: "Ben"))
        XCTAssertNil(it.workingLine(me: "Ben"))
        XCTAssertNil(it.startAnywayQuestion(me: "Ben"))
        // no session at all, only an ordinary note with a name
        let plain = item([ItemNote(date: day, machine: "buero-mac", text: "Idee notiert", author: "Anna")])
        XCTAssertNil(plain.workingAuthor)
    }

    func testOwnNameIsNoBadge() {
        let it = item([session("Ben", at: day)])
        XCTAssertEqual(it.workingAuthor?.name, "Ben")
        XCTAssertNil(it.workingBadge(me: "Ben"))
        XCTAssertNil(it.workingBadge(me: " Ben "))
        XCTAssertNil(it.startAnywayQuestion(me: "Ben"))
        XCTAssertNil(it.startAnywayAppText(me: "Ben"))
    }

    func testForeignNameGivesBadgeLineAndQuestion() {
        let it = item([session("Ben", at: day.addingTimeInterval(-86_400)), session("Anna", at: day)])
        XCTAssertEqual(it.workingAuthor?.name, "Anna")
        XCTAssertEqual(it.workingAuthor?.since, day)
        XCTAssertEqual(it.workingBadge(me: "Ben"), "bei Anna")
        XCTAssertEqual(it.workingLine(me: "Ben", timeZone: utc), "In Arbeit bei Anna (buero-mac) seit 15.12.")
        XCTAssertEqual(it.workingHelp(me: "Ben", timeZone: utc), "In Arbeit bei Anna seit 15.12.")
        XCTAssertEqual(it.workingAccessibilityLabel(me: "Ben"), "in Arbeit bei Anna")
        XCTAssertEqual(it.startAnywayQuestion(me: "Ben", timeZone: utc),
                       "V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten?")
        let app = it.startAnywayAppText(me: "Ben", timeZone: utc)
        XCTAssertEqual(app?.title, "V-12 ist bei Anna in Arbeit")
        XCTAssertEqual(app?.message, "Anna hat am 15.12. daran gebaut. Trotzdem starten?")
    }

    func testNewestSessionWithoutNameHidesOlderOne() {
        // an older version (or a private moment) started last: nobody is claimed
        let it = item([session("Anna", at: day.addingTimeInterval(-3_600)), session(nil, at: day)])
        XCTAssertNil(it.workingAuthor)
        XCTAssertNil(it.workingBadge(me: "Ben"))
    }

    func testOnlyWhileBuilding() {
        let notes = [session("Anna", at: day)]
        XCTAssertNil(item(notes, stage: .done).workingAuthor)
        XCTAssertNil(item(notes, stage: .done).workingBadge(me: "Ben"))
        XCTAssertNil(item(notes, stage: .ideas).workingAuthor)
        var discarded = item(notes)
        discarded.isDiscarded = true
        XCTAssertNil(discarded.workingAuthor)
    }

    func testLongNameIsShortened() {
        let it = item([session("Annabell-Josefine Mustermann", at: day)])
        XCTAssertEqual(it.workingBadge(me: "Ben"), "bei Annabell-Jose…")
        XCTAssertEqual(WorkItem.shortWorkingName("Anna"), "Anna")
        XCTAssertEqual(WorkItem.shortWorkingName("Vierzehn Zeich"), "Vierzehn Zeich")  // 14: stays
        XCTAssertEqual(WorkItem.shortWorkingName("Fünfzehn Zeiche"), "Fünfzehn Zeic…")  // 15: 13 + „…“
        // the line and the question keep the whole name
        XCTAssertEqual(it.startAnywayQuestion(me: "Ben", timeZone: utc),
                       "V-12 ist bei Annabell-Josefine Mustermann in Arbeit (seit 15.12.). Trotzdem starten?")
    }
}
