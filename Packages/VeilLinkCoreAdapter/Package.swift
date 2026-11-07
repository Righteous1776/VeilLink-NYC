// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VeilLinkCoreAdapter",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [.library(name: "VeilLinkCoreAdapter", targets: ["VeilLinkCoreAdapter"])],
    targets: [
        .target(name: "VeilLinkCoreAdapter"),
        .testTarget(name: "VeilLinkCoreAdapterTests", dependencies: ["VeilLinkCoreAdapter"])
    ]
)
