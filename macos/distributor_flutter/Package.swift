// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "distributor_flutter",
    platforms: [
        .macOS("12.0")
    ],
    products: [
        .library(name: "distributor-flutter", targets: ["distributor_flutter"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "distributor_flutter_startup",
            path: "Sources/distributor_flutter_startup",
            publicHeadersPath: "include"
        ),
        .target(
            name: "distributor_flutter",
            dependencies: [
                .target(name: "distributor_flutter_startup"),
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ],
            path: "Sources/distributor_flutter"
        ),
    ]
)
