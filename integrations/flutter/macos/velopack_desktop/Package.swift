// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "velopack_desktop",
    platforms: [
        .macOS("12.0")
    ],
    products: [
        .library(name: "velopack-desktop", targets: ["velopack_desktop"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "velopack_desktop_startup",
            path: "Sources/velopack_desktop_startup",
            publicHeadersPath: "include"
        ),
        .target(
            name: "velopack_desktop",
            dependencies: [
                .target(name: "velopack_desktop_startup"),
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ],
            path: "Sources/velopack_desktop"
        ),
    ]
)

