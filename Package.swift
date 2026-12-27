// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Potok",
    defaultLocalization: "ru",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(name: "Potok", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "PotokTests", dependencies: ["Potok"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
