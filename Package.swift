// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BettercapMac",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(
            name: "HelperShared",
            path: "Sources/HelperShared"
        ),
        .executableTarget(
            name: "BettercapMac",
            dependencies: [
                "HelperShared",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/BettercapMac",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .executableTarget(
            name: "BettercapHelper",
            dependencies: ["HelperShared"],
            path: "Sources/BettercapHelper"
        ),
        .testTarget(
            name: "HelperSharedTests",
            dependencies: ["HelperShared"],
            path: "Tests/HelperSharedTests"
        ),
    ]
)
