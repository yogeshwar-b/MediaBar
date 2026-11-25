// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MediaBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MediaBarLib", targets: ["MediaBarLib"]),
        .executable(name: "MediaBar", targets: ["MediaBar"])
    ],
    targets: [
        .target(
            name: "MediaBarLib",
            path: "Sources/MediaBarLib",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreAudio")
            ]
        ),
        .executableTarget(
            name: "MediaBar",
            dependencies: ["MediaBarLib"],
            path: "Sources/MediaBar"
        ),
        .executableTarget(
            name: "MediaBarTestRunner",
            dependencies: ["MediaBarLib"],
            path: "Tests/MediaBarTests"
        )
    ]
)
