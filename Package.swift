// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BedrockNativeLauncher",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "BedrockNativeLauncher", targets: ["BedrockNativeLauncher"])
    ],
    targets: [
        .executableTarget(
            name: "BedrockNativeLauncher",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("Security")
            ]
        )
    ]
)
