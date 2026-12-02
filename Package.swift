// swift-tools-version:6.0
import Foundation
import PackageDescription

// Обхід помилки Swift Build у Command Line Tools: система збірки час від часу не передає
// компілятору плагін TestingMacros (-load-resolved-plugin), і тести падають з
// «plugin for module 'TestingMacros' not found». Явно підключаємо плагін, якщо він є.
// З повним Xcode цей шлях відсутній, і прапорець не додається.
let cltTestingMacros = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: cltTestingMacros)
    ? [.unsafeFlags(["-load-plugin-library", cltTestingMacros])]
    : []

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
            path: "Tests/IAPConnectTests",
            swiftSettings: testSwiftSettings
        ),
    ]
)
