// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentIsland",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(
            name: "AgentIsland",
            targets: ["AgentIsland"]
        ),
    ],
    targets: [
        .executableTarget(
            name: "AgentIsland",
            path: "Sources/AgentIsland",
            resources: [
                .copy("Resources/mascots"),
                .copy("Resources/sounds"),
                .copy("Resources/running-agent.gif"),
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "AgentIslandTests",
            dependencies: ["AgentIsland"],
            path: "Tests/AgentIslandTests"
        ),
    ]
)
