// swift-tools-version: 6.0
import Foundation
import PackageDescription

var testSwiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v5)
]
let cltTestingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
if FileManager.default.fileExists(atPath: cltTestingPlugins) {
    testSwiftSettings.append(.unsafeFlags(["-plugin-path", cltTestingPlugins]))
}

let package = Package(
    name: "PixelPals",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PixelPalsCore", targets: ["PixelPalsCore"]),
        .executable(name: "PixelPals", targets: ["PixelPalsApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/rive-app/rive-ios.git", exact: "6.31.0")
    ],
    targets: [
        .target(
            name: "PixelPalsCore",
            path: "Sources/PixelPalsCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "PixelPalsApp",
            dependencies: [
                "PixelPalsCore",
                .product(name: "RiveRuntime", package: "rive-ios")
            ],
            path: "Sources/PixelPalsApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

if FileManager.default.fileExists(atPath: "Tests/PixelPalsTests") {
    package.targets.append(.testTarget(
        name: "PixelPalsTests",
        dependencies: ["PixelPalsCore"],
        path: "Tests/PixelPalsTests",
        swiftSettings: testSwiftSettings
    ))
}
