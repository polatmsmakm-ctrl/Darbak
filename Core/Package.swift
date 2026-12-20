// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DarbakCore",
    products: [.library(name: "DarbakCore", targets: ["DarbakCore"])],
    targets: [
        .target(name: "DarbakCore"),
        .executableTarget(name: "darbak-cli", dependencies: ["DarbakCore"]),
        .testTarget(name: "DarbakCoreTests", dependencies: ["DarbakCore"], resources: [.copy("Fixtures")]),
    ]
)
