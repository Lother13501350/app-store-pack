// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "app-store-pack",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "asp", targets: ["asp"]),
        .executable(name: "asp-recorder", targets: ["asp-recorder"]),
        .library(name: "PackKit", targets: ["PackKit"]),
    ],
    targets: [
        .target(name: "PackKit", resources: [.copy("Resources/apple-specs.json")]),
        .executableTarget(name: "asp", dependencies: ["PackKit"]),
        .executableTarget(name: "asp-recorder"),
        .testTarget(name: "PackKitTests", dependencies: ["PackKit"]),
    ]
)
