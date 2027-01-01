// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PrinterKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "G80Core", targets: ["G80Core"]),
        .library(name: "PrinterKit", targets: ["PrinterKit"]),
        .library(name: "PrinterKitUI", targets: ["PrinterKitUI"]),
        .library(name: "POSTestCore", targets: ["POSTestCore"]),
        .library(name: "UtilitiesCore", targets: ["UtilitiesCore"]),
        .library(name: "PrinterUtilitiesModel", targets: ["PrinterUtilitiesModel"]),
    ],
    targets: [
        .target(name: "G80Core", dependencies: ["PrinterKit"]),
        .testTarget(name: "G80CoreTests", dependencies: ["G80Core", "PrinterKit"]),
        .target(name: "POSTestCore", dependencies: ["PrinterKit"], resources: [.copy("Resources/Samples")],
                swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "POSTestCoreTests", dependencies: ["POSTestCore", "PrinterKit"], resources: [.copy("Fixtures")]),
        .target(
            name: "PrinterKit",
            resources: [.process("Resources")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("IOUSBHost"),
                .linkedFramework("Network"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ImageIO"),
                .linkedLibrary("cups"),
            ]
        ),
        .target(name: "UtilitiesCore", dependencies: ["PrinterKit"],
                swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "UtilitiesCoreTests", dependencies: ["UtilitiesCore", "PrinterKit", "POSTestCore"]),
        .target(
            name: "PrinterKitUI",
            dependencies: ["PrinterKit"],
            resources: [.process("Resources")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .target(
            name: "PrinterUtilitiesModel",
            dependencies: ["PrinterKit", "PrinterKitUI", "G80Core", "POSTestCore", "UtilitiesCore"]
        ),
        .testTarget(
            name: "PrinterUtilitiesModelTests",
            dependencies: ["PrinterUtilitiesModel", "PrinterKit", "PrinterKitUI", "G80Core", "POSTestCore", "UtilitiesCore"]
        ),
        .testTarget(
            name: "PrinterKitTests",
            dependencies: ["PrinterKit"]
        ),
    ]
)
