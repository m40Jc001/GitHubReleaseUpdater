// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SwiftUIDemo",
    platforms: [.macOS(.v12)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(name: "SwiftUIDemo", dependencies: [
            .product(name: "GitHubReleaseUpdaterUI", package: "GitHubReleaseUpdater"),
        ]),
    ]
)
