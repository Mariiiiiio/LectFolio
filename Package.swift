// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ListeningDesk",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "ListeningDesk", targets: ["ListeningDesk"])],
    dependencies: [.package(path: "Vendor/SwiftMath")],
    targets: [
        .target(name: "DeskCore", dependencies: [.product(name: "SwiftMath", package: "SwiftMath")]),
        .executableTarget(name: "ListeningDesk", dependencies: ["DeskCore"]),
        .testTarget(name: "DeskCoreTests", dependencies: ["DeskCore"]),
        .testTarget(name: "ListeningDeskTests", dependencies: ["ListeningDesk", "DeskCore"])
    ],
    swiftLanguageModes: [.v5]
)
