// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GitHubReleaseUpdater",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "GitHubReleaseUpdater", targets: ["GitHubReleaseUpdater"]),
        .library(name: "GitHubReleaseUpdaterUI", targets: ["GitHubReleaseUpdaterUI"]),
        .executable(name: "updater-doctor", targets: ["updater-doctor"]),
    ],
    targets: [
        .target(name: "GitHubReleaseUpdater"),
        .target(name: "GitHubReleaseUpdaterUI", dependencies: ["GitHubReleaseUpdater"]),
        .executableTarget(name: "updater-doctor", dependencies: ["GitHubReleaseUpdater"]),
        .testTarget(name: "GitHubReleaseUpdaterTests", dependencies: ["GitHubReleaseUpdater", "GitHubReleaseUpdaterUI"]),
    ]
)
