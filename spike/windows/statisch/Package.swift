// swift-tools-version: 6.0
// RF-35 (e): a small program with Foundation, built with `swift build -c release --static-swift-stdlib` – does that work
// under Windows, and which DLLs does the result need (`dumpbin /dependents`)? Throwaway (spike/windows).
import PackageDescription

let package = Package(
    name: "statisch",
    targets: [
        .executableTarget(name: "statisch", path: "Sources/statisch")
    ]
)
