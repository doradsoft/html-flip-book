// swift-tools-version: 5.9
// Adapted from bible-on-site/bible-on-site@b7432c4527e44636cfe5670a460fe30ab90bc92e.
// app-ios/Packages/TanahFoundation/Sources/TanahFlipBook and app-ios/TanahDaily929Tests/FlipBookTests.swift.
// The original MIT notice is preserved in swift/license.
import PackageDescription

let package = Package(
    name: "FlipBook",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "FlipBook", targets: ["FlipBook"])
    ],
    targets: [
        .target(name: "FlipBook", path: "swift/Sources/FlipBook"),
        .testTarget(name: "FlipBookTests", dependencies: ["FlipBook"], path: "swift/Tests/FlipBookTests")
    ]
)
