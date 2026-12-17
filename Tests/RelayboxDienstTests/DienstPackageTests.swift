import Foundation
import XCTest

/// `rb` and the Mac app never depend on the Relaybox-Dienst (AGENTS.md › „Kein Bauen ohne Auslösung“).
final class DienstPackageTests: XCTestCase {
    private var repo: URL { DienstScratch.repo }

    func testTargetRbDependsOnlyOnTheCore() throws {
        let manifest = try String(contentsOf: repo.appendingPathComponent("Package.swift"), encoding: .utf8)
        let start = try XCTUnwrap(manifest.range(of: #"\.executableTarget\(\s*name: "rb","#, options: .regularExpression),
                                  "target rb in Package.swift")
        let block = manifest[start.upperBound...].prefix { $0 != ")" }
        XCTAssertTrue(block.contains("dependencies: [\"RelayboxCore\"]"), String(block))
        XCTAssertFalse(block.contains("RelayboxDienst"))
        XCTAssertTrue(manifest.contains("#if !os(Windows)"), "the dienst isn't built under Windows")
    }

    func testRbAndTheAppNeverImportTheDienst() throws {
        let project = try String(contentsOf: repo.appendingPathComponent("App/project.yml"), encoding: .utf8)
        XCTAssertFalse(project.contains("RelayboxDienst"))
        XCTAssertFalse(project.contains("rb-dienst"))
        for folder in ["Sources/rb", "Sources/RelayboxCore", "App/Mac"] {
            let root = repo.appendingPathComponent(folder)
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
            XCTAssertFalse(files.isEmpty, folder)
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains("import RelayboxDienst"), file.path)
            }
        }
    }
}
