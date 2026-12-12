// swift-tools-version: 6.2
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

/// Development tools, kept out of the app's package so building Nifto downloads none of them.
/// scripts/swiftlint.sh runs the SwiftLint binary this package pins.
let package = Package(
    name: "BuildTools",
    dependencies: [
        // Exact version: the pre-commit hook, manual runs and CI lint with the same rules.
        // Dependabot proposes updates.
        .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", exact: "0.65.1")
    ],
    targets: []
)
