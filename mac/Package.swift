// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Parity",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(name: "Parity", path: "Sources/Parity"),
        .testTarget(name: "ParityTests", dependencies: ["Parity"], path: "Tests/ParityTests")
    ]
)
