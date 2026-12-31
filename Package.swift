// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "manifest-resolver",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "Manifest Resolver", targets: ["Manifest Resolver"])
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/manifest", branch: "main", traits: ["Parser"]),
        .package(url: "https://github.com/rule-codes/manifest-loader", branch: "main"),
        .package(url: "https://github.com/rule-codes/file-system", branch: "main"),
        .package(url: "https://github.com/rule-codes/process", branch: "main"),
        .package(url: "https://github.com/rule-codes/uri", branch: "main"),
        .package(url: "https://github.com/rule-codes/path", branch: "main"),
        .package(url: "https://github.com/rule-codes/json", branch: "main"),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "Manifest Resolver",
            dependencies: [
                .product(name: "Manifest", package: "manifest"),
                .product(name: "Manifest Loader", package: "manifest-loader"),
                .product(name: "File System", package: "file-system"),
                .product(name: "Process", package: "process"),
                .product(name: "URI", package: "uri"),
                .product(name: "JSON", package: "json"),
            ]
        ),
        .testTarget(
            name: "Manifest Resolver Tests",
            dependencies: [
                .target(name: "Manifest Resolver"),
                .product(name: "Manifest Loader", package: "manifest-loader"),
                .product(name: "File System", package: "file-system"),
                .product(name: "Path", package: "path"),
                .product(name: "Process", package: "process"),
                .product(name: "URI", package: "uri"),
                .product(name: "JSON", package: "json"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
