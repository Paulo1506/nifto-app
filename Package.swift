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
    targets: [
        // Pure logic, no UI: parsing, command running. Fully unit-tested.
        // No `appSettings` on purpose: without a default isolation and without
        // `NonisolatedNonsendingByDefault`, its async functions run off the main actor
        // (SE-0338), so reading and parsing brew's output never blocks the interface.
        // Adding either setting would run that work on the main actor when the app calls it
        // (SE-0466 for the default isolation, SE-0461 for `nonisolated(nonsending)`).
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
