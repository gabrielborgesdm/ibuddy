// swift-tools-version: 6.4
// Native plugins. Each plugin is one target that imports IBuddyPluginSDK ONLY (see AGENTS.md).

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "IBuddyPlugins",
    defaultLocalization: "en",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "IBuddyPluginReminders", targets: ["IBuddyPluginReminders"]),
        .library(name: "IBuddyPluginCalendar", targets: ["IBuddyPluginCalendar"]),
        .library(name: "IBuddyPluginObsidian", targets: ["IBuddyPluginObsidian"]),
    ],
    dependencies: [
        .package(path: "../IBuddyKit"),
        // ADR 0006: approved dependency, pinned to the same exact version as IBuddyKit.
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", exact: "1.19.7"),
    ],
    targets: [
        .target(
            name: "IBuddyPluginReminders",
            dependencies: [.product(name: "IBuddyPluginSDK", package: "IBuddyKit")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "IBuddyPluginCalendar",
            dependencies: [.product(name: "IBuddyPluginSDK", package: "IBuddyKit")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "IBuddyPluginObsidian",
            dependencies: [.product(name: "IBuddyPluginSDK", package: "IBuddyKit")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyPluginObsidianTests",
            dependencies: [
                "IBuddyPluginObsidian",
                .product(name: "IBuddyAgent", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyServices", package: "IBuddyKit"),
                .product(name: "IBuddyTestSupport", package: "IBuddyKit"),
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyPluginCalendarTests",
            dependencies: [
                "IBuddyPluginCalendar",
                "IBuddyPluginReminders",
                .product(name: "IBuddyAgent", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyServices", package: "IBuddyKit"),
                .product(name: "IBuddyTestSupport", package: "IBuddyKit"),
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyPluginRemindersTests",
            dependencies: [
                "IBuddyPluginReminders",
                .product(name: "IBuddyAgent", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyServices", package: "IBuddyKit"),
                .product(name: "IBuddyTestSupport", package: "IBuddyKit"),
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: swiftSettings
        ),
    ]
)
