// swift-tools-version: 6.0
// Ghost OS: Taki's own iPhone app that drives the Even G2 directly over Bluetooth
// (no Even app). Built on Windows with xtool. The G2 connection comes from Mentra's
// open-source Bluetooth SDK (Apache 2.0).
import PackageDescription

let package = Package(
    name: "GhostOS",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "GhostOS", targets: ["GhostOS"]),
    ],
    dependencies: [
        // Pinned on purpose: these are dev builds, a newer one may change the API.
        .package(url: "https://github.com/Mentra-Community/mentra-bluetooth-sdk-ios.git", exact: "3.5.0-dev.1545"),
    ],
    targets: [
        .target(
            name: "GhostOS",
            dependencies: [.product(name: "MentraBluetoothSDK", package: "mentra-bluetooth-sdk-ios")]
        ),
    ]
)
