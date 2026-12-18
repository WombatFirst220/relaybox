import Foundation
import XCTest
@testable import RelayboxCore

/// `HostInfo`: the machine's name and the running program's path – on every system (Windows: ab RF-36d in der CI).
final class HostInfoTests: XCTestCase {
    func testMachineNameIsNotEmptyAndFitForRefs() {
        let name = HostInfo.machineName
        XCTAssertFalse(name.isEmpty)
        XCTAssertEqual(RelayboxConfig.sanitizedMachineName(name), name)
        XCTAssertEqual(RelayboxConfig.defaultMachineName(), name)
    }

    func testHostNameIsTheSystemsAnswer() throws {
        let host = try XCTUnwrap(HostInfo.hostName())
        XCTAssertFalse(host.isEmpty)
        XCTAssertEqual(HostInfo.machineName, HostInfo.machineName(fromHostName: host))
    }

    /// The rules from a host name to a machine name stay as they always were (parked refs keep their name).
    func testMachineNameFromHostName() {
        XCTAssertEqual(HostInfo.machineName(fromHostName: "buero-mac.local"), "buero-mac")
        XCTAssertEqual(HostInfo.machineName(fromHostName: "bauserver.example.ts.net"), "bauserver-example-ts-net")
        XCTAssertEqual(HostInfo.machineName(fromHostName: "Mac von Anna"), "Mac-von-Anna")
        XCTAssertEqual(HostInfo.machineName(fromHostName: "BAUSERVER"), "BAUSERVER")
        XCTAssertEqual(HostInfo.machineName(fromHostName: ""), "machine")
        XCTAssertEqual(HostInfo.machineName(fromHostName: " \n"), "machine")
    }

    func testExecutablePathIsAnExistingFile() throws {
        let path = try XCTUnwrap(HostInfo.executablePath())
        XCTAssertTrue(PathRules.isAbsolute(path), path)
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), path)
        XCTAssertFalse(isFolder.boolValue, path)
    }
}
