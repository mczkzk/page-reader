// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PageReader",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "PageText", resources: [.copy("Resources/words.txt")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "PageReader", dependencies: ["PageText"]),
        .executableTarget(name: "Probe", dependencies: ["PageText"]),
        .testTarget(name: "PageTextTests", dependencies: ["PageText"]),
    ],
    swiftLanguageModes: [.v5]
)
