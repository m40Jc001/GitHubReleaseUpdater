// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MenuBarDemo",
    platforms: [.macOS(.v12)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(name: "MenuBarDemo", dependencies: [
            .product(name: "GitHubReleaseUpdaterUI", package: "GitHubReleaseUpdater"),
        ]),
    ]
)
