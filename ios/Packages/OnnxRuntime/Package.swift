// swift-tools-version: 6.0
// Microsoft's ONNX Runtime for iOS (from the official NuGet package, see ios/scripts/fetch-onnxruntime.sh) and a small
// Swift layer over its C API, for BirdNET+ V3.0 (DECISIONS.md #151).
import PackageDescription

let package = Package(
    name: "OnnxRuntime",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "ONNXSession", targets: ["ONNXSession"]),
    ],
    targets: [
        // Not in git: run ios/scripts/fetch-onnxruntime.sh first.
        .binaryTarget(name: "onnxruntime", path: "onnxruntime.xcframework"),
        .target(
            // Not "OnnxRuntime": on a case-insensitive disk that clashes with Microsoft's "onnxruntime" module.
            name: "ONNXSession",
            dependencies: ["onnxruntime"],
            linkerSettings: [
                // The framework is a static C++ library that can use Core ML, and uses the system's zlib and SQLite.
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreML"),
                .linkedFramework("Foundation"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
