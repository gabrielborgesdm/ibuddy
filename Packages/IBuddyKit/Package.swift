// swift-tools-version: 6.4
// Layer rules: see AGENTS.md. Target dependencies here ARE the architecture. Changing them needs an ADR.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "IBuddyKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "IBuddyCore", targets: ["IBuddyCore"]),
        .library(name: "IBuddyDesignSystem", targets: ["IBuddyDesignSystem"]),
        .library(name: "IBuddyPluginSDK", targets: ["IBuddyPluginSDK"]),
        .library(name: "IBuddyProviders", targets: ["IBuddyProviders"]),
        .library(name: "IBuddyServices", targets: ["IBuddyServices"]),
        .library(name: "IBuddyAgent", targets: ["IBuddyAgent"]),
        .library(name: "IBuddyUI", targets: ["IBuddyUI"]),
        .library(name: "IBuddyTestSupport", targets: ["IBuddyTestSupport"]),
    ],
    dependencies: [
        // ADR 0006: approved dependencies, pinned to exact versions.
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", exact: "2.4.1"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", exact: "1.19.7"),
    ],
    targets: [
        // Domain types and ports. No dependencies.
        .target(name: "IBuddyCore", resources: [.process("Resources")], swiftSettings: swiftSettings),

        // Design tokens and shared SwiftUI components. Re-exported to plugins by the SDK.
        .target(
            name: "IBuddyDesignSystem",
            dependencies: [.product(name: "MarkdownUI", package: "swift-markdown-ui")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),

        // The ONLY module plugins may import. Semver-versioned public surface.
        .target(
            name: "IBuddyPluginSDK",
            dependencies: ["IBuddyCore", "IBuddyDesignSystem"],
            swiftSettings: swiftSettings
        ),

        // LLMProvider adapters (Apple Foundation Models, Mock; cloud providers in M1).
        .target(name: "IBuddyProviders", dependencies: ["IBuddyCore"], swiftSettings: swiftSettings),

        // Secrets, storage, permissions, preferences, memory, projects, file access, PluginContext.
        .target(
            name: "IBuddyServices",
            dependencies: ["IBuddyCore", "IBuddyPluginSDK"],
            swiftSettings: swiftSettings
        ),

        // Orchestrator, routers, context budget, confirmations, attachment ingestion.
        .target(
            name: "IBuddyAgent",
            dependencies: ["IBuddyCore", "IBuddyPluginSDK", "IBuddyProviders", "IBuddyServices"],
            swiftSettings: swiftSettings
        ),

        // Screens: chat, quick ask, settings, attachment host.
        .target(
            name: "IBuddyUI",
            dependencies: ["IBuddyAgent", "IBuddyPluginSDK", "IBuddyDesignSystem", "IBuddyServices"],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),

        // Fakes, contract suites and the `.spec(...)` trait. Test-only. Never linked into the app.
        .target(
            name: "IBuddyTestSupport",
            dependencies: ["IBuddyCore", "IBuddyPluginSDK"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),

        .testTarget(
            name: "IBuddyCoreTests",
            dependencies: ["IBuddyCore", "IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyAgentTests",
            dependencies: ["IBuddyAgent", "IBuddyProviders", "IBuddyServices", "IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyUITests",
            dependencies: [
                "IBuddyUI", "IBuddyAgent", "IBuddyServices", "IBuddyTestSupport",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyProvidersTests",
            dependencies: ["IBuddyProviders", "IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyServicesTests",
            dependencies: ["IBuddyServices", "IBuddyProviders", "IBuddyTestSupport"],
            resources: [.copy("Resources/call-ana.wav"), .copy("Resources/tokenizer-fixture.json")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyPluginSDKTests",
            dependencies: ["IBuddyPluginSDK", "IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyDesignSystemTests",
            dependencies: [
                "IBuddyDesignSystem",
                "IBuddyTestSupport",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyTestSupportTests",
            dependencies: ["IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
    ]
)
