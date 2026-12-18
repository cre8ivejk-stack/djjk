// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "djjk",
    platforms: [.macOS(.v14)],
    targets: [
        // 소리·파형·곡 목록 같은 핵심 기능 (화면과 분리해 시험할 수 있게)
        .target(name: "DJCore", path: "Sources/DJCore"),
        // 화면(앱)
        .executableTarget(name: "djjk", dependencies: ["DJCore"], path: "Sources/djjk"),
        // 시험
        .testTarget(name: "DJCoreTests", dependencies: ["DJCore"], path: "Tests/DJCoreTests"),
    ]
)
