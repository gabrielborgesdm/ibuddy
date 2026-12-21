// swift-tools-version: 6.4
// The eval runner: a macOS command-line tool that runs scenario files against a real model.
// Evals are not a CI gate because model output varies between runs. See Evals/README.md.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "IBuddyEvals",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "ibuddy-evals", targets: ["ibuddy-evals"])
    ],
    dependencies: [
        .package(path: "../Packages/IBuddyKit"),
        .package(path: "../Packages/IBuddyPlugins"),
    ],
    targets: [
        .target(
            name: "IBuddyEvalsCore",
            dependencies: [
                .product(name: "IBuddyAgent", package: "IBuddyKit"),
                .product(name: "IBuddyCore", package: "IBuddyKit"),
                .product(name: "IBuddyPluginSDK", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyServices", package: "IBuddyKit"),
                .product(name: "IBuddyPluginReminders", package: "IBuddyPlugins"),
                .product(name: "IBuddyPluginCalendar", package: "IBuddyPlugins"),
                .product(name: "IBuddyPluginObsidian", package: "IBuddyPlugins"),
            ],
            swiftSettings: swiftSettings
        ),
        .executableTarget(
            name: "ibuddy-evals",
            dependencies: [
                "IBuddyEvalsCore",
                .product(name: "IBuddyCore", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyServices", package: "IBuddyKit"),
                .product(name: "IBuddyPluginSDK", package: "IBuddyKit"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IBuddyEvalsCoreTests",
            dependencies: [
                "IBuddyEvalsCore",
                .product(name: "IBuddyCore", package: "IBuddyKit"),
                .product(name: "IBuddyProviders", package: "IBuddyKit"),
                .product(name: "IBuddyPluginSDK", package: "IBuddyKit"),
            ],
            swiftSettings: swiftSettings
        ),
    ]
)
