// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FanCtrl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FanCtrl", targets: ["FanCtrl"]),
        .executable(name: "FanDaemon", targets: ["FanDaemon"]),
        .executable(name: "SmcProbe", targets: ["SmcProbe"]),
    ],
    targets: [
        .target(name: "SMCCore"),
        .target(name: "FanProtocol"),
        .executableTarget(
            name: "FanDaemon",
            dependencies: ["SMCCore", "FanProtocol"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "FanCtrl",
            dependencies: ["SMCCore", "FanProtocol"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SmcProbe",
            dependencies: ["SMCCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FanPolicyTests",
            dependencies: ["FanProtocol"]
        ),
    ]
)
