// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Makilin",
    defaultLocalization: "tr",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Makilin", targets: ["Makilin"])
    ],
    targets: [
        // Tarama ve silme motoru. Arayüzden bağımsız, testlerle korunur.
        .target(name: "MakilinCore"),
        .executableTarget(name: "Makilin", dependencies: ["MakilinCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MakilinCoreTests", dependencies: ["MakilinCore"]),
    ]
)
