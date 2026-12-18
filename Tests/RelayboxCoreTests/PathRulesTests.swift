import XCTest
@testable import RelayboxCore

/// Path rules for two worlds (POSIX and Windows) – every function runs in both styles on any system.
final class PathRulesTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-pfade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: absolute, foreign, parts

    // MARK: network paths (Windows) – Spike RF-35 (a)

    func testNetworkPathKeepsItsHeadWhenStandardized() {
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\srv\frei\p"#), "//srv/frei/p")
        XCTAssertEqual(PathRules.standardizedNetworkPath("//srv/frei/a/../b/./c//d/"), "//srv/frei/b/c/d")
        // `..` never climbs above the share
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\srv\frei\..\..\x"#), "//srv/frei/x")
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\?\UNC\srv\frei\a\..\p"#), "//?/UNC/srv/frei/p")
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\?\UNC\srv\frei\..\..\p"#), "//?/UNC/srv/frei/p")
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\?\C:\a\..\..\b"#), "//?/C:/b")
        XCTAssertEqual(PathRules.standardizedNetworkPath(#"\\srv"#), "//srv")
        XCTAssertNil(PathRules.standardizedNetworkPath(#"C:\x"#))
        XCTAssertNil(PathRules.standardizedNetworkPath("/srv/frei/p"))
        XCTAssertNil(PathRules.standardizedNetworkPath("relativ/p"))
    }

    func testStandardizedPathOnlyDiffersForNetworkPathsUnderWindows() {
        let share = URL(fileURLWithPath: "//srv/frei/p/../q")
        XCTAssertEqual(PathRules.standardizedPath(share, style: .windows), "//srv/frei/q")
        XCTAssertEqual(PathRules.standardizedFileURL(share, style: .windows).path, "//srv/frei/q")
        // every other path – and POSIX always – exactly as Foundation
        let plain = tmp.appendingPathComponent("a/../b")
        XCTAssertEqual(PathRules.standardizedPath(plain, style: .windows), plain.standardizedFileURL.path)
        XCTAssertEqual(PathRules.standardizedPath(share, style: .posix), share.standardizedFileURL.path)
        XCTAssertEqual(PathRules.standardizedFileURL(plain, style: .posix), plain.standardizedFileURL)
    }

    func testWindowsFinalPathBecomesAUsablePath() {
        XCTAssertEqual(PathRules.pathFromWindowsFinalPath(#"\\?\UNC\srv\frei\p"#), "//srv/frei/p")
        XCTAssertEqual(PathRules.pathFromWindowsFinalPath(#"\\?\C:\Users\a"#), "C:/Users/a")
        XCTAssertEqual(PathRules.pathFromWindowsFinalPath(#"C:\Users\a"#), "C:/Users/a")
        XCTAssertEqual(PathRules.pathFromWindowsFinalPath(#"\\srv\frei"#), "//srv/frei")
    }

    func testLongFormsAreTheSamePlaceAsTheShortOnes() {
        XCTAssertTrue(PathRules.equal(#"\\?\UNC\srv\frei\p"#, #"\\srv\frei\P"#, style: .windows))
        XCTAssertTrue(PathRules.equal("//?/UNC/srv/frei/p", #"\\srv\frei\p"#, style: .windows))
        XCTAssertTrue(PathRules.equal(#"\\?\C:\x"#, #"C:\X"#, style: .windows))
        XCTAssertTrue(PathRules.isInside(#"\\?\UNC\srv\frei\pool\a"#, folder: #"\\srv\frei\pool"#, style: .windows))
        XCTAssertFalse(PathRules.equal(#"\\srv\frei\p"#, #"\\srv\andere\p"#, style: .windows))
        XCTAssertTrue(PathRules.isAbsolute(#"\\?\UNC\srv\frei"#, style: .windows))
        XCTAssertEqual(PathRules.windowsVolumeRoot(#"\\?\UNC\srv\frei\x"#), #"\\srv\frei\"#)
        XCTAssertEqual(PathRules.windowsVolumeRoot(#"\\?\C:\x"#), #"C:\"#)
        XCTAssertEqual(PathRules.windowsVolumeRoot("//?/C:/x"), #"C:\"#)
        XCTAssertEqual(PathRules.windowsVolumeRoot("//srv/frei/x"), #"\\srv\frei\"#)
    }


    func testAbsoluteInBothStyles() {
        XCTAssertTrue(PathRules.isAbsolute("/x", style: .posix))
        XCTAssertTrue(PathRules.isAbsolute("//srv/x", style: .posix))
        XCTAssertFalse(PathRules.isAbsolute("x/y", style: .posix))
        XCTAssertFalse(PathRules.isAbsolute("C:\\x", style: .posix))
        XCTAssertFalse(PathRules.isAbsolute("~/x", style: .posix))

        for p in ["C:\\x", "C:/x", "c:\\", "\\\\srv\\frei", "//srv/frei", "\\\\srv\\frei\\p"] {
            XCTAssertTrue(PathRules.isAbsolute(p, style: .windows), p)
        }
        // depend on the current drive or folder
        for p in ["/x", "\\x", "C:x", "C:", "x\\y", "", "\\\\", "1:\\x"] {
            XCTAssertFalse(PathRules.isAbsolute(p, style: .windows), p)
        }
    }

    func testForeignAbsoluteIsTheOtherSystemsPath() {
        for p in ["C:\\Projekte\\x", "c:/users/A/developer/p", "\\\\srv\\frei\\p"] {
            XCTAssertTrue(PathRules.isForeignAbsolute(p, style: .posix), p)
            XCTAssertFalse(PathRules.isForeignAbsolute(p, style: .windows), p)
        }
        XCTAssertTrue(PathRules.isForeignAbsolute("/Users/a/p", style: .windows))
        XCTAssertFalse(PathRules.isForeignAbsolute("/Users/a/p", style: .posix))
        // `//srv/x` is absolute in both: never foreign
        XCTAssertFalse(PathRules.isForeignAbsolute("//srv/x", style: .posix))
        XCTAssertFalse(PathRules.isForeignAbsolute("//srv/x", style: .windows))
        for p in ["kunden/p", "~/p", "p"] {
            XCTAssertFalse(PathRules.isForeignAbsolute(p, style: .posix), p)
            XCTAssertFalse(PathRules.isForeignAbsolute(p, style: .windows), p)
        }
    }

    func testComponentsSplitAndResolveDots() {
        XCTAssertEqual(PathRules.components("/a//b/./c/", style: .posix), ["a", "b", "c"])
        XCTAssertEqual(PathRules.components("/a/b/../c", style: .posix), ["a", "c"])
        // POSIX: a backslash is part of the name
        XCTAssertEqual(PathRules.components("/a\\b", style: .posix), ["a\\b"])
        XCTAssertEqual(PathRules.components("C:\\Users\\a/./Developer\\..\\p", style: .windows), ["C:", "Users", "a", "p"])
        XCTAssertEqual(PathRules.components("\\\\srv\\frei\\p", style: .windows), ["srv", "frei", "p"])
    }

    func testEqualIgnoresCaseOnlyUnderWindows() {
        XCTAssertTrue(PathRules.equal("C:\\Users\\a\\Developer\\p", "c:/users/A/developer/p/", style: .windows))
        XCTAssertFalse(PathRules.equal("C:\\Users\\a\\p", "D:\\Users\\a\\p", style: .windows))
        XCTAssertTrue(PathRules.equal("/Users/a/p/", "/Users/a/./p", style: .posix))
        XCTAssertFalse(PathRules.equal("/Users/a/p", "/users/a/p", style: .posix))
        // absolute and relative are never the same
        XCTAssertFalse(PathRules.equal("/a/b", "a/b", style: .posix))
        XCTAssertFalse(PathRules.equal("C:\\a", "a", style: .windows))
    }

    func testInsideIsStrictAndPartwise() {
        XCTAssertTrue(PathRules.isInside("/Users/a/Developer/p", folder: "/Users/a/Developer", style: .posix))
        XCTAssertFalse(PathRules.isInside("/Users/a/Developer", folder: "/Users/a/Developer", style: .posix))
        XCTAssertFalse(PathRules.isInside("/Users/a/Developer2/p", folder: "/Users/a/Developer", style: .posix))
        XCTAssertTrue(PathRules.isInside("c:/users/A/developer/p", folder: "C:\\Users\\a\\Developer", style: .windows))
        XCTAssertFalse(PathRules.isInside("c:/users/A/developer/p", folder: "C:\\Users\\a\\Developer", style: .posix))
    }

    func testSearchPathEntries() {
        XCTAssertEqual(PathRules.searchPathEntries("/usr/bin::/opt/x/bin:", style: .posix), ["/usr/bin", "/opt/x/bin"])
        XCTAssertEqual(PathRules.searchPathEntries("C:\\Windows;;\"C:\\Program Files\\Git\\cmd\";C:\\x;", style: .windows),
                       ["C:\\Windows", "C:\\Program Files\\Git\\cmd", "C:\\x"])
        // a drive letter has a colon: under Windows it doesn't split
        XCTAssertEqual(PathRules.searchPathEntries("C:\\a;D:\\b", style: .windows), ["C:\\a", "D:\\b"])
    }

    func testPortableNames() {
        for ok in ["wetterstation", "Bau Server", "a.b", "CONSOLE", "Konto", "COM10", "LPT0", "nul-test", ".versteckt", "Über"] {
            XCTAssertTrue(PathRules.isPortableName(ok), ok)
        }
        for bad in ["", ".", "..", "CON", "con", "NUL.txt", "nul.tar.gz", "COM1", "lpt9.log", "COM¹", "AUX ", "Name.", "Name ",
                    "A:B", "a<b", "a>b", "a\"b", "a|b", "a?b", "a*b", "a/b", "a\\b", "a\u{1}b", "a\u{7F}b"] {
            XCTAssertFalse(PathRules.isPortableName(bad), bad)
        }
        XCTAssertTrue(PoolPath.isValidNewName("wetterstation"))
        XCTAssertFalse(PoolPath.isValidNewName("A:B"))
        // reading stays as it was
        XCTAssertTrue(PoolPath.isSafeComponent("A:B"))
        XCTAssertTrue(PoolPath.isSafeComponent("CON"))
    }

    func testTildeExpandAndShortenPerStyle() {
        XCTAssertEqual(PathRules.expandTilde("~/x", home: "/h", style: .posix), "/h/x")
        XCTAssertEqual(PathRules.expandTilde("~", home: "/h", style: .posix), "/h")
        // POSIX: `~\x` is a name, not the home folder
        XCTAssertEqual(PathRules.expandTilde("~\\x", home: "/h", style: .posix), "~\\x")
        XCTAssertEqual(PathRules.expandTilde("~x", home: "/h", style: .posix), "~x")
        XCTAssertEqual(PathRules.expandTilde("~\\x", home: "C:\\Users\\a", style: .windows), "C:\\Users\\a\\x")
        XCTAssertEqual(PathRules.expandTilde("~/x", home: "C:\\Users\\a", style: .windows), "C:\\Users\\a/x")

        XCTAssertEqual(RelayboxPaths.tildePath("C:\\Users\\a\\Developer", home: "C:\\Users\\a", style: .windows), "~\\Developer")
        XCTAssertEqual(RelayboxPaths.tildePath("c:\\users\\A", home: "C:\\Users\\a\\", style: .windows), "~")
        XCTAssertEqual(RelayboxPaths.tildePath("C:\\Users\\anna\\x", home: "C:\\Users\\a", style: .windows), "C:\\Users\\anna\\x")
        XCTAssertEqual(RelayboxPaths.tildePath("/C:/Users/a/Developer", home: "C:\\Users\\a", style: .windows), "~\\Developer")
        XCTAssertEqual(RelayboxPaths.tildePath("C:\\Users\\a\\Developer", home: "/C:/Users/a/", style: .windows), "~\\Developer")
        XCTAssertEqual(RelayboxPaths.tildePath("C:/Users/anna/x", home: "C:\\Users\\a", style: .windows), "C:/Users/anna/x")
        XCTAssertEqual(RelayboxPaths.tildePath("/h/x", home: "/h", style: .posix), "~/x")
    }

    func testPathCheckPerStyle() {
        XCTAssertTrue(PathCheck.contains(dir: "/h/.local/bin/", in: "/usr/bin:/h/.local/bin", style: .posix))
        XCTAssertFalse(PathCheck.contains(dir: "/h/.local/bin", in: "/usr/bin;/h/.local/bin", style: .posix))
        XCTAssertTrue(PathCheck.contains(dir: "C:\\Users\\a\\bin", in: "C:\\Windows;c:/users/A/bin\\", style: .windows))
        XCTAssertFalse(PathCheck.contains(dir: "C:\\Users\\a\\bin", in: "C:\\Windows", style: .windows))
    }

    func testJoinWritesTheSeparatorOfTheStyle() {
        XCTAssertEqual(PathRules.join("/h/Developer", "kunden/p", style: .posix), "/h/Developer/kunden/p")
        XCTAssertEqual(PathRules.join("C:\\Users\\a\\Developer", "kunden/p", style: .windows), "C:\\Users\\a\\Developer\\kunden\\p")
        XCTAssertEqual(PathRules.join("C:\\Users\\a\\Developer\\", "p", style: .windows), "C:\\Users\\a\\Developer\\p")
        XCTAssertEqual(PathRules.join("C:\\", "p", style: .windows), "C:\\p")
    }

    // MARK: project folders from the pool

    private let winProjects = "C:\\Users\\a\\Developer", winHome = "C:\\Users\\a"

    func testProjectEntryWithAWindowsPathOnAMac() {
        for p in ["C:\\Users\\a\\Developer\\p", "c:/users/A/developer/p", "\\\\srv\\frei\\p"] {
            let entry = ProjectEntry(name: "p", remote: "", relativePath: p)
            XCTAssertTrue(entry.pathIsForeign(style: .posix), p)
            XCTAssertTrue(entry.pathIsUnsafe(style: .posix), p)
            // never joined to the projects folder
            XCTAssertEqual(entry.localPath(projectsDir: "/Users/a/Developer", home: "/Users/a", style: .posix), p)
            XCTAssertFalse(entry.isInsideProjectsDir("/Users/a/Developer", home: "/Users/a", style: .posix), p)
        }
        let posix = ProjectEntry(name: "p", remote: "", relativePath: "/Users/a/p")
        XCTAssertFalse(posix.pathIsForeign(style: .posix))
        XCTAssertFalse(posix.pathIsUnsafe(style: .posix))
        XCTAssertEqual(posix.localPath(projectsDir: "/Users/a/Developer", home: "/Users/a", style: .posix), "/Users/a/p")
    }

    func testProjectEntryUnderWindows() {
        let posix = ProjectEntry(name: "p", remote: "", relativePath: "/Users/a/p")
        XCTAssertTrue(posix.pathIsForeign(style: .windows))
        XCTAssertTrue(posix.pathIsUnsafe(style: .windows))
        XCTAssertEqual(posix.localPath(projectsDir: winProjects, home: winHome, style: .windows), "/Users/a/p")
        XCTAssertFalse(posix.isInsideProjectsDir(winProjects, home: winHome, style: .windows))

        for p in ["C:\\Users\\a\\Developer\\p", "c:/users/A/developer/p"] {
            let entry = ProjectEntry(name: "p", remote: "", relativePath: p)
            XCTAssertFalse(entry.pathIsForeign(style: .windows), p)
            XCTAssertFalse(entry.pathIsUnsafe(style: .windows), p)
            XCTAssertEqual(entry.localPath(projectsDir: winProjects, home: winHome, style: .windows), p)
            // case doesn't matter under Windows
            XCTAssertTrue(entry.isInsideProjectsDir(winProjects, home: winHome, style: .windows), p)
        }
        let share = ProjectEntry(name: "p", remote: "", relativePath: "\\\\srv\\frei\\p")
        XCTAssertFalse(share.pathIsForeign(style: .windows))
        XCTAssertFalse(share.isInsideProjectsDir(winProjects, home: winHome, style: .windows))

        // relative paths from the pool always use `/`; they are joined with `\`
        let rel = ProjectEntry(name: "p", remote: "", relativePath: "kunden/p")
        XCTAssertEqual(rel.localPath(projectsDir: winProjects, home: winHome, style: .windows), "C:\\Users\\a\\Developer\\kunden\\p")
        XCTAssertTrue(rel.isInsideProjectsDir(winProjects, home: winHome, style: .windows))
        let tilde = ProjectEntry(name: "p", remote: "", relativePath: "~/Code/p")
        XCTAssertEqual(tilde.localPath(projectsDir: winProjects, home: winHome, style: .windows), "C:\\Users\\a\\Code\\p")
        XCTAssertFalse(tilde.isInsideProjectsDir(winProjects, home: winHome, style: .windows))
        let plain = ProjectEntry(name: "p")
        XCTAssertEqual(plain.localPath(projectsDir: winProjects, home: winHome, style: .windows), "C:\\Users\\a\\Developer\\p")
    }

    func testDotDotIsUnsafeWithEitherSeparator() {
        for p in ["../raus", "kunden/../../raus", "..\\raus", "kunden\\..\\..\\raus"] {
            let entry = ProjectEntry(name: "p", remote: "", relativePath: p)
            XCTAssertTrue(entry.pathIsUnsafe(style: .posix), p)
            XCTAssertTrue(entry.pathIsUnsafe(style: .windows), p)
            XCTAssertFalse(entry.pathIsForeign(style: .posix), p)
        }
        XCTAssertFalse(ProjectEntry(name: "p", remote: "", relativePath: "kunden/p..x").pathIsUnsafe(style: .posix))
    }

    func testPortablePathUnderWindowsUsesSlashes() {
        XCTAssertNil(ProjectEntry.portablePath(for: "C:\\Users\\a\\Developer\\p", name: "p", projectsDir: winProjects,
                                               home: winHome, style: .windows))
        XCTAssertEqual(ProjectEntry.portablePath(for: "c:\\users\\A\\developer\\kunden\\p", name: "p", projectsDir: winProjects,
                                                 home: winHome, style: .windows), "kunden/p")
        XCTAssertEqual(ProjectEntry.portablePath(for: "C:\\Users\\a\\Code\\p", name: "p", projectsDir: winProjects,
                                                 home: winHome, style: .windows), "~/Code/p")
        XCTAssertEqual(ProjectEntry.portablePath(for: "D:\\Arbeit\\p", name: "p", projectsDir: winProjects,
                                                 home: winHome, style: .windows), "D:\\Arbeit\\p")
        // Foundation's form of the same folder is stored as a Windows path – this machine must not take it for foreign
        for written in ["/D:/Arbeit/p", "D:/Arbeit/p"] {
            let stored = ProjectEntry.portablePath(for: written, name: "p", projectsDir: winProjects, home: winHome,
                                                   style: .windows)
            XCTAssertEqual(stored, "D:\\Arbeit\\p", written)
            XCTAssertFalse(ProjectEntry(name: "p", remote: "", relativePath: stored).pathIsForeign(style: .windows), written)
        }
        XCTAssertEqual(ProjectEntry.portablePath(for: "/C:/Users/a/Developer/kunden/p", name: "p", projectsDir: winProjects,
                                                 home: winHome, style: .windows), "kunden/p")
        // POSIX as always
        XCTAssertEqual(ProjectEntry.portablePath(for: "/h/Developer/kunden/p", name: "p", projectsDir: "/h/Developer",
                                                 home: "/h", style: .posix), "kunden/p")
        XCTAssertEqual(ProjectEntry.portablePath(for: "/h/Code/p", name: "p", projectsDir: "/h/Developer",
                                                 home: "/h", style: .posix), "~/Code/p")
    }

    // MARK: reviewer folders

    func testSameFolderUnderWindowsKnowsGitBashAndWSL() {
        let expected = "C:\\Users\\Anna\\Developer\\p"
        for reported in ["C:\\Users\\Anna\\Developer\\p", "c:/users/anna/developer/p/", "/c/Users/Anna/Developer/p",
                         "/mnt/c/Users/anna/Developer/p", "C:\\Users\\Anna\\Developer\\x\\..\\p"] {
            XCTAssertTrue(ReviewVerdict.sameFolder(reported, expected, style: .windows), reported)
        }
        for reported in ["D:\\Users\\Anna\\Developer\\p", "/d/Users/Anna/Developer/p", "Developer\\p", "/Users/Anna/Developer/p",
                         "\\\\srv\\Users\\Anna\\Developer\\p"] {
            XCTAssertFalse(ReviewVerdict.sameFolder(reported, expected, style: .windows), reported)
        }
        XCTAssertTrue(ReviewVerdict.sameFolder("\\\\srv\\frei\\p", "//SRV/frei/p/", style: .windows))
        XCTAssertEqual(ReviewVerdict.windowsForm("C:\\..\\x"), "c:/x")
        // POSIX: a Windows path never matches, `/c/…` is just a folder
        XCTAssertFalse(ReviewVerdict.sameFolder("C:\\Users\\Anna\\p", "/Users/Anna/p", style: .posix))
        XCTAssertFalse(ReviewVerdict.sameFolder("/mnt/c/x", "/c/x", style: .posix))
    }

    // MARK: configuration file

    func testConfigURLIsNilForAVariableThatIsNoAbsolutePath() {
        let home = tmp.path
        // absolute is what this system calls absolute: under Windows a drive path, elsewhere a path from `/`
        #if os(Windows)
        let (absolute, foreign) = ("C:\\x\\config", "/x/config")
        #else
        let (absolute, foreign) = ("/x/config", "C:\\config")
        #endif
        XCTAssertEqual(RelayboxConfig.configURL(environment: ["HOME": home, "RELAYBOX_CONFIG": absolute])?.path,
                       URL(fileURLWithPath: absolute).path)
        XCTAssertEqual(RelayboxConfig.configURL(environment: ["HOME": home, "RELAYBOX_CONFIG": "~/c"])?.path, home + "/c")
        for value in ["", " ", "relativ/config", foreign] {
            XCTAssertNil(RelayboxConfig.configURL(environment: ["HOME": home, "RELAYBOX_CONFIG": value]), value)
            XCTAssertNotNil(RelayboxConfig.configVariableProblem(environment: ["HOME": home, "RELAYBOX_CONFIG": value]), value)
        }
        XCTAssertNil(RelayboxConfig.configVariableProblem(environment: ["HOME": home]))
        XCTAssertEqual(RelayboxConfig.loadFile(from: nil), [:])
        XCTAssertThrowsError(try RelayboxConfig.saveFile(pool: "/p", projects: nil, machine: nil, to: nil)) {
            XCTAssertEqual($0 as? RelayboxConfig.ConfigError, .unusableLocation)
        }
    }

    // MARK: names in the pool

    /// What the Windows API gets (RF-36a): `\`, no `/` in front of a drive, network paths stay network paths.
    func testWindowsNativePath() {
        XCTAssertEqual(PathRules.windowsNativePath("/C:/Users/a/pool/projects.conf"), "C:\\Users\\a\\pool\\projects.conf")
        XCTAssertEqual(PathRules.windowsNativePath("C:/Users/a"), "C:\\Users\\a")
        XCTAssertEqual(PathRules.windowsNativePath("C:\\Users\\a"), "C:\\Users\\a")
        XCTAssertEqual(PathRules.windowsNativePath("//srv/frei/p"), "\\\\srv\\frei\\p")
        XCTAssertEqual(PathRules.windowsNativePath("\\\\srv\\frei\\p"), "\\\\srv\\frei\\p")
        XCTAssertEqual(PathRules.windowsNativePath("/c"), "\\c")
        XCTAssertEqual(PathRules.windowsNativePath("relativ/x"), "relativ\\x")
    }

    func testANewProjectNeedsAPortableNameAnExistingOneStaysUsable() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "A:B"))) { error in
            XCTAssertEqual(error.localizedDescription, PoolPath.invalidNameMessage("A:B"))
        }
        XCTAssertThrowsError(try pool.addProject(ProjectEntry(name: "NUL.txt")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("projects.conf").path))

        // written by an older Relaybox: readable, and its entry can still change
        try "A:B\t-\n".write(to: tmp.appendingPathComponent("projects.conf"), atomically: true, encoding: .utf8)
        XCTAssertEqual(pool.loadProjects().map(\.name), ["A:B"])
        // Windows: einen Ordner „A:B“ kann es dort nicht geben (`:` ist im Namen verboten) – ausgenommen; der Eintrag
        // in der Liste ist oben geprüft.
        #if !os(Windows)
        _ = try pool.createItem(project: "A:B", title: "Alt")
        XCTAssertEqual(pool.loadItems(project: "A:B").map(\.title), ["Alt"])
        #endif
        try pool.addProject(ProjectEntry(name: "A:B", remote: "/srv/ab.git"))
        XCTAssertEqual(pool.loadProjects().first?.remote, "/srv/ab.git")
        // reactivating or importing keeps the name it had
        try pool.addProject(ProjectEntry(name: "C:D"), keepingName: true)
        XCTAssertEqual(pool.loadProjects().map(\.name).sorted(), ["A:B", "C:D"])
    }

    func testANewAttachmentNeedsAPortableName() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        let item = try pool.createItem(project: "demo", title: "Bild")
        XCTAssertThrowsError(try pool.saveAttachment(data: Data([1]), filename: "Bild 10:22.png", to: item)) { error in
            XCTAssertEqual(error.localizedDescription, PoolPath.invalidNameMessage("Bild 10:22.png"))
        }
        XCTAssertThrowsError(try pool.saveAttachment(data: Data([1]), filename: "aux.png", to: item))
        XCTAssertNoThrow(try pool.saveAttachment(data: Data([1]), filename: "screenshot-20261217-102201.png", to: item))
    }

    // MARK: sync with a folder of another system

    func testSyncNeverClonesAWindowsPathOnThisSystem() throws {
        let foreign = PathStyle.current == .posix ? "C:\\x\\y" : "/x/y"
        let projects = tmp.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let remote = tmp.appendingPathComponent("remote.git")
        let r = GitSync.runGit(["init", "-q", "--bare", remote.path], cwd: tmp.path)
        XCTAssertTrue(r.ok, r.stderr)
        let project = ProjectEntry(name: "wetterstation", remote: remote.path, relativePath: foreign)
        XCTAssertTrue(project.isForeignPath)
        XCTAssertTrue(project.hasUnsafePath)

        let res = GitSync.sync(project: project, projectsDir: projects.path, machine: "buero-mac")
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.issue, .foreignFolder)
        XCTAssertEqual(res.message, "wetterstation: Der im Pool gemerkte Ordner (\(foreign)) gehört zu einem anderen Rechner. "
            + "Hier neu zuordnen: rb projekt add <Ordner>")
        XCTAssertEqual(res.appMessage, "wetterstation: Der im Pool gemerkte Ordner (\(foreign)) gehört zu einem anderen Rechner. "
            + "Ordne das Projekt hier neu zu.")
        // nothing cloned, no folder created
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: projects.path), [])

        let park = GitSync.park(project: project, projectsDir: projects.path, machine: "buero-mac")
        XCTAssertFalse(park.ok)
        XCTAssertEqual(park.issue, .foreignFolder)
        XCTAssertFalse(GitSync.status(of: project, projectsDir: projects.path).existsLocally)
    }
}
