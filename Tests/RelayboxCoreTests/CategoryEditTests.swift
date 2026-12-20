import XCTest
@testable import RelayboxCore

final class CategoryEditTests: XCTestCase {
    private func org() -> Organization {
        Organization(categories: [ProjectCategory(name: "fun", projects: ["Spiel"]), ProjectCategory(name: "Arbeit")])
    }

    func testParse() {
        XCTAssertEqual(try CategoryEdit.parse([]).get(), .list)
        XCTAssertEqual(try CategoryEdit.parse(["liste"]).get(), .list)
        XCTAssertEqual(try CategoryEdit.parse(["neu", "Home", "Lab"]).get(), .create("Home Lab"))
        XCTAssertEqual(try CategoryEdit.parse(["entfernen", "fun"]).get(), .remove("fun"))
        XCTAssertEqual(try CategoryEdit.parse(["Spiel", "Arbeit"]).get(), .assign(project: "Spiel", category: "Arbeit"))
        XCTAssertEqual(try CategoryEdit.parse(["Spiel"]).get(), .assign(project: "Spiel", category: nil))
        XCTAssertThrowsError(try CategoryEdit.parse(["neu"]).get())
        XCTAssertThrowsError(try CategoryEdit.parse(["entfernen"]).get())
        XCTAssertThrowsError(try CategoryEdit.parse(["liste", "x"]).get())
    }

    func testCreate() throws {
        var o = org()
        XCTAssertTrue(try CategoryEdit.apply(.create(" Home Lab "), to: &o).contains("\"Home Lab\""))
        XCTAssertEqual(o.categories.map(\.name), ["fun", "Arbeit", "Home Lab"])
        // the same name, case ignored: nothing new
        XCTAssertTrue(try CategoryEdit.apply(.create("FUN"), to: &o).contains("gibt es schon"))
        XCTAssertEqual(o.categories.count, 3)
        XCTAssertThrowsError(try CategoryEdit.apply(.create("  "), to: &o))
        XCTAssertThrowsError(try CategoryEdit.apply(.create("a\nb"), to: &o))
    }

    func testAssignMovesAndTakesOut() throws {
        var o = org()
        XCTAssertEqual(try CategoryEdit.apply(.assign(project: "spiel", category: "arbeit"), project: "Spiel", to: &o),
                       "„Spiel“ von „fun“ nach „Arbeit“ gelegt.")
        XCTAssertEqual(o.categories.map(\.projects), [[], ["Spiel"]], "in exactly one category")
        XCTAssertTrue(try CategoryEdit.apply(.assign(project: "Spiel", category: "Arbeit"), project: "Spiel", to: &o).contains("schon"))
        XCTAssertEqual(o.categories[1].projects, ["Spiel"])
        XCTAssertEqual(try CategoryEdit.apply(.assign(project: "Neu", category: "fun"), project: "Neu", to: &o), "„Neu“ in „fun“ gelegt.")

        XCTAssertEqual(try CategoryEdit.apply(.assign(project: "Spiel", category: nil), project: "Spiel", to: &o),
                       "„Spiel“ aus der Kategorie „Arbeit“ genommen.")
        XCTAssertNil(o.category(of: "Spiel"))
        XCTAssertTrue(try CategoryEdit.apply(.assign(project: "Spiel", category: nil), project: "Spiel", to: &o).contains("keiner"))
    }

    func testUnknownCategoryChangesNothing() {
        var o = org()
        XCTAssertThrowsError(try CategoryEdit.apply(.assign(project: "Spiel", category: "Garten"), project: "Spiel", to: &o)) { error in
            let text = (error as? CategoryEdit.Failure)?.message ?? ""
            XCTAssertTrue(text.contains("vorhanden: fun, Arbeit"), text)
            XCTAssertTrue(text.contains("rb kategorie neu Garten"), text)
        }
        XCTAssertThrowsError(try CategoryEdit.apply(.remove("Garten"), to: &o))
        XCTAssertEqual(o, org())
    }

    func testRemoveKeepsTheProjects() throws {
        var o = org()
        XCTAssertEqual(try CategoryEdit.apply(.remove("FUN"), to: &o), "Kategorie „fun“ entfernt – ihr Projekt steht jetzt ohne Kategorie.")
        XCTAssertEqual(o.categories.map(\.name), ["Arbeit"])
        XCTAssertEqual(try CategoryEdit.apply(.remove("Arbeit"), to: &o), "Kategorie „Arbeit“ entfernt.")
    }

    func testOverviewShowsOnlyListedProjectsAndThoseWithout() {
        var o = org()
        o.categories[0].projects.append("Archiviert")  // no longer in the project list
        let rows = CategoryEdit.overview(o, projects: ["Spiel", "Solo"])
        XCTAssertEqual(rows.map(\.title), ["fun", "Arbeit", "Ohne Kategorie"])
        XCTAssertEqual(rows.map(\.projects), [["Spiel"], [], ["Solo"]])
    }

    func testThroughThePool() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-kategorie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pool = TaskPool(poolPath: dir.path, machineName: "m")
        try pool.updateOrganization { try CategoryEdit.apply(.create("fun"), to: &$0) }
        try pool.updateOrganization { try CategoryEdit.apply(.assign(project: "A", category: "fun"), project: "A", to: &$0) }
        XCTAssertEqual(pool.loadOrganization().categories, [ProjectCategory(name: "fun", projects: ["A"])])
    }
}
