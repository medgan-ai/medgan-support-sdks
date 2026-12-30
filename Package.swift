// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MedGANSupport",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "MedGANSupport", targets: ["MedGANSupport"]),
    ],
    targets: [
        .target(name: "MedGANSupport"),
        .testTarget(
            name: "MedGANSupportTests",
            dependencies: ["MedGANSupport"]
        ),
    ]
)
