import XCTest
@testable import RelayboxCore

final class ItemAmbiguityTests: XCTestCase {
    private let inbox = WorkItem(id: "1fe18929-aaaa-bbbb", number: 1, project: nil, title: "Idee unterwegs: Backup der Fotos")
    private let wetter = WorkItem(id: "aaaaaaaa-1111", number: 1, project: "wetterstation", title: "Regenmenge pro Stunde anzeigen")
    private let rezepte = WorkItem(id: "bbbbbbbb-2222", number: 1, project: "rezeptbuch", title: "Einkaufsliste aus Rezepten")

    /// Hits in several places: projects first (in hit order), the inbox last; projects get `-p`, the inbox its id.
    func testHitsInSeveralPlaces() {
        let a = ItemAmbiguity(ref: "V-1", hits: [inbox, wetter, rezepte], command: "show")
        XCTAssertEqual(a.rows.map(\.place), ["wetterstation", "rezeptbuch", "Eingang"])
        XCTAssertEqual(a.rows.map(\.addition), ["-p wetterstation", "-p rezeptbuch", "id 1fe18929"])
        XCTAssertEqual(a.rows.map(\.tag), ["V-1", "V-1", "V-1"])
        XCTAssertEqual(a.hint, "Eindeutig wird es mit dem Projekt (rb -p wetterstation show V-1) oder mit der id (rb show 1fe18929).")
    }

    /// Without an inbox hit the id of the first hit is offered.
    func testProjectsOnlyOfferFirstHitsID() {
        let a = ItemAmbiguity(ref: "V-1", hits: [rezepte, wetter], command: "fertig")
        XCTAssertEqual(a.hint, "Eindeutig wird es mit dem Projekt (rb -p rezeptbuch fertig V-1) oder mit der id (rb fertig bbbbbbbb).")
    }

    /// All hits in one place: `-p` would not help, only the id does.
    func testHitsInOnePlaceOfferOnlyTheID() {
        var twin = wetter
        twin.id = "cccccccc-3333"
        let a = ItemAmbiguity(ref: "1", hits: [wetter, twin], command: "pruefen")
        XCTAssertEqual(a.rows.map(\.addition), ["id aaaaaaaa", "id cccccccc"])
        XCTAssertEqual(a.hint, "Mit der id angeben, z. B. rb pruefen aaaaaaaa.")

        var otherInbox = inbox
        otherInbox.id = "dddddddd-4444"
        let z = ItemAmbiguity(ref: "V-1", hits: [inbox, otherInbox], command: "zuordnen", trailing: ["mein projekt"])
        XCTAssertEqual(z.rows.map(\.place), ["Eingang", "Eingang"])
        XCTAssertEqual(z.hint, "Mit der id angeben, z. B. rb zuordnen 1fe18929 'mein projekt'.")
    }

    /// A project that is called „Eingang“ is still told apart from the inbox; odd names are quoted for the shell.
    func testProjectNamedLikeTheInboxAndQuoting() {
        var named = wetter
        named.project = "Eingang"
        let a = ItemAmbiguity(ref: "V-1", hits: [inbox, named], command: "show")
        XCTAssertEqual(a.rows.map(\.addition), ["-p Eingang", "id 1fe18929"])

        var odd = wetter
        odd.project = "Mein Projekt's"
        let q = ItemAmbiguity(ref: "V-1", hits: [odd, rezepte], command: "show")
        XCTAssertEqual(q.rows.first?.addition, "-p 'Mein Projekt'\\''s'")
        XCTAssertTrue(q.hint.hasPrefix("Eindeutig wird es mit dem Projekt (rb -p 'Mein Projekt'\\''s' show V-1)"), q.hint)
    }

    /// The 8 characters shown are enough for the lookup (id prefixes count from 8 characters on).
    func testShownIDFindsTheItem() throws {
        let pool = TaskPool(poolPath: NSTemporaryDirectory(), machineName: "test")
        let a = ItemAmbiguity(ref: "V-1", hits: [wetter, inbox], command: "show")
        let id = try XCTUnwrap(a.rows.last?.addition.split(separator: " ").last.map(String.init))
        XCTAssertEqual(pool.findItem(id, in: [wetter, rezepte, inbox])?.id, inbox.id)
    }
}
