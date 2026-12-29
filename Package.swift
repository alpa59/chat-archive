// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatArchive",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ArchiveCore"),
        .executableTarget(name: "ChatArchive", dependencies: ["ArchiveCore"]),
        .testTarget(name: "ArchiveCoreTests", dependencies: ["ArchiveCore"]),
        .testTarget(name: "ChatArchiveTests", dependencies: ["ArchiveCore", "ChatArchive"]),
    ]
)
