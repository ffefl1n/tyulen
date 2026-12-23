// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TyulenCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TyulenCore", targets: ["TyulenCore"]),
    ],
    targets: [
        .target(name: "TyulenCore"),
        .testTarget(
            name: "TyulenCoreTests",
            dependencies: ["TyulenCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
