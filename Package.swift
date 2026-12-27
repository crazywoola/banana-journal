// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BananaJournal",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "JournalCore", targets: ["JournalCore"])],
    targets: [
        .target(name: "JournalCore"),
        .testTarget(name: "JournalCoreTests", dependencies: ["JournalCore"])
    ]
)
