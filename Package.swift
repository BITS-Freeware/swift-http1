// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "swift-http1",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(name: "HTTP1", targets: ["HTTP1"]),
    ],
    targets: [
        .target(name: "HTTP1"),
        .executableTarget(name: "bench", dependencies: ["HTTP1"], path: "benchmarks"),
        .testTarget(
            name: "HTTP1Tests",
            dependencies: ["HTTP1"],
            path: "Tests",
            resources: [
                .copy("Conformance/llhttp"),
                .copy("Conformance/expected-failures.txt"),
            ]
        ),
    ]
)
