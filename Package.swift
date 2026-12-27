// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "CoolCharge",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "CoolCharge", targets: ["CoolCharge"]),
        .executable(name: "CoolChargeFan", targets: ["CoolChargeFan"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .target(name: "CoolChargeCore"),
        .executableTarget(
            name: "CoolCharge",
            dependencies: [
                "CoolChargeCore",
                .product(name: "Sparkle", package: "Sparkle")
            ]
        ),
        .executableTarget(name: "CoolChargeFan", dependencies: ["CoolChargeCore"]),
        .testTarget(
            name: "CoolChargeCoreTests",
            dependencies: ["CoolChargeCore"]
        ),
        .testTarget(
            name: "CoolChargeTests",
            dependencies: ["CoolCharge", "CoolChargeCore"]
        )
    ]
)
