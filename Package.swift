// swift-tools-version: 6.2
import PackageDescription

// The build is Swift Package Manager only; there is no Xcode project. The
// SwiftPM product binary is named LeaderKey and bundle assembly renames it
// to "Leader Key" in Contents/MacOS.
let package = Package(
    name: "LeaderKey",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "LeaderKey", targets: ["LeaderKey"])
    ],
    dependencies: [
        .package(url: "https://github.com/xnth97/SymbolPicker", from: "1.6.2"),
        .package(url: "https://github.com/sindresorhus/LaunchAtLogin-Modern", from: "1.1.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
        .package(url: "https://github.com/sindresorhus/Defaults", from: "9.0.1"),
        .package(url: "https://github.com/sindresorhus/Settings", from: "3.1.0"),
        .package(url: "https://github.com/onevcat/Kingfisher.git", from: "8.3.0"),
    ],
    targets: [
        .executableTarget(
            name: "LeaderKey",
            dependencies: [
                .product(name: "SymbolPicker", package: "SymbolPicker"),
                .product(name: "LaunchAtLogin", package: "LaunchAtLogin-Modern"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "Defaults", package: "Defaults"),
                .product(name: "Settings", package: "Settings"),
                .product(name: "Kingfisher", package: "Kingfisher"),
            ],
            path: "Leader Key",
            exclude: ["Assets.xcassets", "Leader_Key.entitlements", "Support"]
        ),
        .testTarget(
            name: "LeaderKeyTests",
            dependencies: [
                .target(name: "LeaderKey"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "Defaults", package: "Defaults"),
            ],
            path: "Leader KeyTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)