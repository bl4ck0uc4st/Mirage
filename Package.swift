// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Mirage",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Mirage",
            path: "Sources/Mirage"
        ),
        .testTarget(name: "MirageTests", dependencies: ["Mirage"])
    ]
)
