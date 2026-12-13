// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "KeyboardCore", targets: ["KeyboardCore"]),
    ],
    targets: [
        .target(
            name: "KeyboardCore",
            resources: [
                .copy("Resources/pinyin.dict"),
                .copy("Resources/KeySounds"),
                .copy("Resources/Emoji"),
                .process("Resources/en.txt"),
                .process("Resources/en-LICENSE.md"),
            ]
        ),
        .executableTarget(name: "LookupBenchmark", dependencies: ["KeyboardCore"]),
        .testTarget(
            name: "KeyboardCoreTests",
            dependencies: ["KeyboardCore"],
            resources: [
                .copy("Resources/NineKeyInitialsCases.json"),
                .copy("Resources/NineKeyRecommendationCases.json"),
                .copy("Resources/PinyinRecommendationCases.json"),
            ]
        ),
    ]
)
