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

    // MARK: packaging/dienst (RF-65)

    private func packagingFile(_ name: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent("packaging/dienst").appendingPathComponent(name), encoding: .utf8)
    }

    func testTheImageRunsAsItsOwnUserAndBuildsBothPrograms() throws {
        let docker = try packagingFile("Dockerfile")
        XCTAssertTrue(docker.contains("FROM swift:6.0-jammy AS bau"))
        XCTAssertTrue(docker.contains("FROM ubuntu:22.04"))
        XCTAssertTrue(docker.contains("--static-swift-stdlib --product rb-dienst"))
        XCTAssertTrue(docker.contains("--static-swift-stdlib --product rb "))
        XCTAssertTrue(docker.contains("\nUSER relaybox\n"), "the dienst never runs as root")
        for argument in ["MIT_CLAUDE=0", "MIT_CODEX=0", "MIT_AGY=0"] {
            XCTAssertTrue(docker.contains("ARG \(argument)"), "no AI CLI without asking: \(argument)")
        }
        XCTAssertTrue(docker.contains(#"VOLUME ["/pool", "/daten", "/home/relaybox"]"#))
        XCTAssertTrue(docker.contains("RELAYBOX_DIENST_IM_CONTAINER=ja"), "einrichten asks for the address of the web page")
        XCTAssertFalse(docker.contains("docker.sock"))
    }

    func testComposePublishesThePortOnlyOnTheVPNAddress() throws {
        let compose = try packagingFile("compose.yml")
        let ports = compose.components(separatedBy: "\n").filter { $0.contains(":8787") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        XCTAssertEqual(ports.count, 1, ports.joined(separator: "\n"))
        XCTAssertTrue(ports.first?.contains("${VPN_ADRESSE:?") == true, "never on every address of the server")
        XCTAssertTrue(compose.contains("RELAYBOX_DIENST_VPN_ADRESSE: \"${VPN_ADRESSE:?"), "the suggestion for ADRESSE")
        XCTAssertFalse(compose.contains("docker.sock"))
        XCTAssertFalse(compose.contains("privileged"))
        for volume in [":/pool", "daten:/daten", "zuhause:/home/relaybox"] {
            XCTAssertTrue(compose.contains(volume), volume)
        }
    }

    func testTheSystemdUnit() throws {
        let unit = try packagingFile("rb-dienst.service")
        for line in ["User=relaybox", "Restart=on-failure", "KillMode=control-group", "TimeoutStopSec=30",
                     "EnvironmentFile=-/etc/relaybox/dienst.env", "ExecStart=/home/relaybox/.local/bin/rb-dienst start"] {
            XCTAssertTrue(unit.contains("\n\(line)\n"), line)
        }
    }

    /// The public repository: no host names, tailnet names, IP addresses or e-mail addresses in the packaging and the
    /// guide – except the documented examples and ranges.
    func testPackagingAndGuideHoldNoPersonalValues() throws {
        let folder = repo.appendingPathComponent("packaging/dienst")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["Dockerfile", "Dockerfile.dockerignore", "compose.yml", "rb-dienst.service"])
        var texts = try names.map { ($0, try packagingFile($0)) }
        texts.append(("docs/dienst.md", try String(contentsOf: repo.appendingPathComponent("docs/dienst.md"), encoding: .utf8)))
        let allowedAddresses: Set<String> = ["0.0.0.0", "127.0.0.1", "127.0.0.0", "100.64.0.0", "172.16.0.0", "172.18.0.1"]
        let ip = try NSRegularExpression(pattern: #"\b[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\b"#)
        let mail = try NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        let host = try NSRegularExpression(pattern: #"[A-Za-z0-9-]+\.(?:[A-Za-z0-9-]+\.)?(?:ts\.net|local|lan|fritz\.box|home\.arpa)\b"#)
        for (name, text) in texts {
            let range = NSRange(text.startIndex..., in: text)
            for match in ip.matches(in: text, range: range) {
                let found = String(text[Range(match.range, in: text)!])
                XCTAssertTrue(allowedAddresses.contains(found), "\(name): \(found)")
            }
            for match in mail.matches(in: text, range: range) {
                let found = String(text[Range(match.range, in: text)!])
                XCTAssertTrue(found.hasSuffix(".example") || found.hasSuffix(".invalid") || found == "security@anthropic.com",
                              "\(name): \(found)")
            }
            for match in host.matches(in: text, range: range) {
                let found = String(text[Range(match.range, in: text)!])
                XCTAssertTrue(found.hasPrefix("bauserver.example.") || found.hasPrefix("example."), "\(name): \(found)")
            }
            XCTAssertFalse(text.contains("/Users/"), name)
        }
    }
}
