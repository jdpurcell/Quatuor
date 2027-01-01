// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StemFission",
    platforms: [.macOS(.v15)],
    products: [
        // A song in; vocals, drums, bass and the rest out: Meta's Stem
        // Fission on Core AI. The models are fetched separately.
        .library(name: "StemFission", targets: ["StemFission"]),
        // The same from safetensors, on MLX: for macOS 15 and 26, and for
        // folders made before the Core AI models.
        .library(name: "StemFissionMLX", targets: ["StemFissionMLX"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift.git", .upToNextMajor(from: "0.32.3")),
    ],
    targets: [
        // Minutes of GPU work behind `async` calls: the nonsending default
        // stays off, or the work would run on a main-actor caller's thread.
        .target(name: "StemFission"),
        .target(name: "StemFissionMLX", dependencies: ["StemFission", .product(name: "MLX", package: "mlx-swift")]),
        .testTarget(name: "StemFissionTests", dependencies: ["StemFission"]),
        // Both engines against Meta's own code; needs the models.
        .testTarget(name: "ParityTests",
                    dependencies: ["StemFission", "StemFissionMLX", .product(name: "MLX", package: "mlx-swift")]),
    ]
)

// Swift 7's import rule, today: a file must import every module whose members
// it uses, rather than leaning on another file's imports.
for target in package.targets where target.type != .system && target.type != .binary && target.type != .plugin {
    target.swiftSettings = (target.swiftSettings ?? []) + [.enableUpcomingFeature("MemberImportVisibility")]
}
