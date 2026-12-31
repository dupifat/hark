// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TinyASRKit",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(
            name: "TinyASRKit",
            targets: ["TinyASRKit"]
        )
    ],
    targets: [
        .binaryTarget(
            name: "CTinyASR",
            path: "TinyASR.xcframework"
        ),
        .target(
            name: "TinyASRKit",
            dependencies: ["CTinyASR"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "TinyASRKitTests",
            dependencies: ["TinyASRKit"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
