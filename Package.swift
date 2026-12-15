// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Relaybox",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(name: "RelayboxCore", targets: ["RelayboxCore"]),
        .executable(name: "rb", targets: ["rb"])
    ],
    targets: [
        .target(
            name: "RelayboxCore",
            path: "Sources/RelayboxCore"
        ),
        .executableTarget(
            name: "rb",
            dependencies: ["RelayboxCore"],
            path: "Sources/rb"
        ),
        .testTarget(
            name: "RelayboxCoreTests",
            dependencies: ["RelayboxCore"],
            path: "Tests/RelayboxCoreTests"
        )
    ]
)
