// swift-tools-version: 6.2
// Layer rules: see AGENTS.md. Target dependencies here ARE the architecture. Changing them needs an ADR.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "IBuddyKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26)],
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
    targets: [
        // Domain types and ports. No dependencies.
        .target(name: "IBuddyCore", swiftSettings: swiftSettings),

        // Design tokens and shared SwiftUI components. Re-exported to plugins by the SDK.
        .target(name: "IBuddyDesignSystem", swiftSettings: swiftSettings),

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
            swiftSettings: swiftSettings
        ),

        // Fakes, contract suites and the `.spec(...)` trait. Test-only. Never linked into the app.
        .target(
            name: "IBuddyTestSupport",
            dependencies: ["IBuddyCore", "IBuddyPluginSDK"],
            swiftSettings: swiftSettings
        ),

        .testTarget(
            name: "IBuddyCoreTests",
            dependencies: ["IBuddyCore", "IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyTestSupportTests",
            dependencies: ["IBuddyTestSupport"],
            swiftSettings: swiftSettings
        ),
    ]
)
