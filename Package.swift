// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "IAPConnect",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "IAPConnect", targets: ["IAPConnect"])
    ],
    targets: [
        .executableTarget(
            name: "IAPConnect",
            path: "Sources/IAPConnect"
        ),
        .testTarget(
            name: "IAPConnectTests",
            dependencies: ["IAPConnect"],
            path: "Tests/IAPConnectTests"
        ),
    ]
)
