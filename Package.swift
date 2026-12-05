// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BettercapMac",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "BettercapMac",
            path: "Sources/BettercapMac"
        )
    ]
)
