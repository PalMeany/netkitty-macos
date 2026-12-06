// swift-tools-version: 5.10

import PackageDescription

// The app's logic, as a library with no app around it, so that its tests run with no host:
// no window, no Dock icon, and nothing that can reach the screen. Xcode compiles the same
// NetKittyLogic folder into the app target, so there is one copy of this code.
//
// The views live in NetKitty/ and are not part of this package. Nothing under NetKittyLogic
// may import SwiftUI, AppKit or SwiftTerm.
let package = Package(
    name: "NetKittyLogic",
    platforms: [.macOS(.v14)],
    products: [.library(name: "NetKittyLogic", targets: ["NetKittyLogic"])],
    targets: [
        .binaryTarget(name: "NetKittyCore", path: "Vendor/NetKittyCore.xcframework"),
        .target(
            name: "NetKittyLogic",
            dependencies: ["NetKittyCore"],
            path: ".",
            exclude: [
                "CORE_COMMIT", "Config", "NetKitty", "NetKitty.xcodeproj",
                "NetKittyIntegrationTests", "NetKittyTests", "NetKittyUITests", "README.md",
                "Vendor/NetKittyCore.xcframework", "scripts", "tools", "build", "build-screens",
            ],
            sources: ["NetKittyLogic", "Vendor/swift"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("NETKITTY_DEV_KEYCHAIN", .when(configuration: .debug)),
            ],
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("LocalAuthentication"),
                // The core's serial ports and security keys.
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
            ]
        ),
        .testTarget(
            name: "NetKittyTests",
            dependencies: ["NetKittyLogic"],
            path: "NetKittyTests"
        ),
        .testTarget(
            name: "NetKittyIntegrationTests",
            dependencies: ["NetKittyLogic"],
            path: "NetKittyIntegrationTests"
        ),
    ]
)
