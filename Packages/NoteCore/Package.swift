// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NoteCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NoteCore",
            targets: ["NoteCore"]
        )
    ],
    targets: [
        .target(
            name: "NoteCore",
            dependencies: []
        ),
        .testTarget(
            name: "NoteCoreTests",
            dependencies: ["NoteCore"]
        )
    ]
)
