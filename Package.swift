// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [
    .library(name: "RelayboxCore", targets: ["RelayboxCore"]),
    .executable(name: "rb", targets: ["rb"])
]

var targets: [Target] = [
    .target(
        name: "RelayboxCore",
        path: "Sources/RelayboxCore",
        // Windows: the recycle bin (`SHFileOperationW`, `SHQueryRecycleBinW`) lives in shell32 – named here in case
        // the WinSDK module doesn't link it by itself.
        linkerSettings: [.linkedLibrary("shell32", .when(platforms: [.windows]))]
    ),
    .executableTarget(
        name: "rb",
        dependencies: ["RelayboxCore"],
        path: "Sources/rb"
    ),
    // Test helper only – no product, never shipped: a small child for the tests of `Shell` on every system
    // (instead of /bin/sh). Built before the tests because the test target depends on it.
    .executableTarget(
        name: "rbtestkind",
        path: "Sources/rbtestkind"
    ),
    .testTarget(
        name: "RelayboxCoreTests",
        dependencies: ["RelayboxCore", "rbtestkind"],
        path: "Tests/RelayboxCoreTests"
    )
]

// The Relaybox-Dienst (`rb-dienst`, docs/dienst.md): a separate, optional program for a server – never part of `rb` or
// the Mac app (neither depends on `RelayboxDienst`). Not built under Windows.
#if !os(Windows)
products.append(.executable(name: "rb-dienst", targets: ["rb-dienst"]))
targets += [
    .target(name: "RelayboxDienst", dependencies: ["RelayboxCore"], path: "Sources/RelayboxDienst"),
    .executableTarget(name: "rb-dienst", dependencies: ["RelayboxDienst"], path: "Sources/rb-dienst"),
    // `rb-dienst` itself: built before the tests, one of them ends a real `rb-dienst start` with SIGTERM
    .testTarget(name: "RelayboxDienstTests", dependencies: ["RelayboxDienst", "rb-dienst"], path: "Tests/RelayboxDienstTests"),
]
#endif

let package = Package(
    name: "Relaybox",
    platforms: [
        .macOS(.v15)
    ],
    products: products,
    targets: targets
)
