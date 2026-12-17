// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Relaybox",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "RelayboxCore", targets: ["RelayboxCore"]),
        .executable(name: "rb", targets: ["rb"])
    ],
    targets: [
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
)
