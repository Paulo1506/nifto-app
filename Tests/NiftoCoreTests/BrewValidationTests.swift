// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("BrewValidation")
struct BrewValidationTests {

    @Test(arguments: ["wget", "python@3.12", "homebrew/cask/firefox", "c++-tools", "node_exporter"])
    func acceptsPackageNames(_ name: String) {
        #expect(BrewValidation.isValidPackageName(name))
    }

    @Test(arguments: [
        "", "--force", "-v", "rm -rf", "a;b", "name$(x)", "ü", "./local", "../up", "a/../b", "formula.rb",
        // Refused only by the leading-dot rule.
        ".x", "./a/b",
        "cask.json", "/opt/x", "user/tap", "a/b/c/d", "user//name", "name/", String(repeating: "a", count: 201),
    ])
    func refusesUnsafePackageNames(_ name: String) {
        #expect(!BrewValidation.isValidPackageName(name))
    }

    @Test func validatesSearchQueries() {
        #expect(BrewValidation.isValidSearchQuery("visual studio"))
        #expect(BrewValidation.isValidSearchQuery(" wget "))
        #expect(!BrewValidation.isValidSearchQuery("a"))
        #expect(!BrewValidation.isValidSearchQuery("--desc"))
        #expect(!BrewValidation.isValidSearchQuery("a|b"))
    }

    @Test func detectsFailureHints() {
        #expect(
            BrewFailureHint.detect(in: "sudo: a terminal is required to read the password")
                == .needsAdministratorPassword)
        #expect(
            BrewFailureHint.detect(in: "Error: Refusing to uninstall openssl because it is required by curl")
                == .requiredByOtherPackages)
        #expect(BrewFailureHint.detect(in: "Error: No available formula with the name \"nope\".") == .notFound)
        #expect(BrewFailureHint.detect(in: "Error: something else") == nil)
    }
}
