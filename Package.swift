// swift-tools-version: 6.2
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

/// Compiler guardrails shared by every target: the compiler is the first linter.
let strictSettings: [SwiftSetting] = [
    // A warning today is a bug tomorrow: none are tolerated.
    .treatAllWarnings(as: .error),
    // `any Protocol` must be written out: makes the cost of an existential visible.
    .enableUpcomingFeature("ExistentialAny"),
    // A file only sees the modules it imports itself, not those imported elsewhere.
    .enableUpcomingFeature("MemberImportVisibility"),
]

/// "Approachable Concurrency", as Xcode enables it for new app projects.
let appSettings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Nifto",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Nifto", targets: ["Nifto"])
    ],
    dependencies: [
        // SwiftLint only, for scripts/swiftlint.sh: no target uses it, nothing ships in the app.
        // Pinned exactly so every run lints with the same rules; Dependabot proposes updates.
        .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", exact: "0.65.1")
    ],
    targets: [
        // Pure logic, no UI: parsing, command running. Fully unit-tested.
        .target(name: "NiftoCore", swiftSettings: strictSettings),
        // The menu bar app itself (SwiftUI + AppKit).
        .executableTarget(
            name: "Nifto",
            dependencies: ["NiftoCore"],
            swiftSettings: strictSettings + appSettings
        ),
        // Helpers shared by the test targets (fake brew). Never shipped in the app.
        .target(name: "NiftoTestSupport", path: "Tests/NiftoTestSupport", swiftSettings: strictSettings),
        .testTarget(
            name: "NiftoCoreTests",
            dependencies: ["NiftoCore", "NiftoTestSupport"],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "NiftoTests",
            dependencies: ["Nifto", "NiftoCore", "NiftoTestSupport"],
            swiftSettings: strictSettings + [.defaultIsolation(MainActor.self)]
        ),
    ]
)
