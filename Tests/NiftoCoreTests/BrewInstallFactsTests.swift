// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("Facts about packages that are not installed", .timeLimit(.minutes(1)))
struct BrewInstallFactsTests {
    static let arm = BrewfileHost(architecture: .arm, macOSMajorVersion: 26)
    static let intel = BrewfileHost(architecture: .intel, macOSMajorVersion: 26)

    // MARK: Formulae

    @Test(arguments: ["wget2", "gnu-wget2", "wget-two", "WGET2", "homebrew/core/wget2", "Homebrew/Core/GNU-wget2"])
    func aFormulaIsFoundByAnyOfItsNames(_ name: String) async throws {
        let brew = try answering(
            formula: #"""
                {"name": "wget2", "full_name": "wget2", "oldnames": ["wget-two"], "aliases": ["GNU-wget2"],
                 "conflicts_with": ["jq"], "disabled": true, "requirements": []}
                """#)

        let result = try await BrewClient(executable: brew.url).installFacts(of: formulae([name]), on: Self.arm)

        let facts = try #require(result.facts[BrewPackageRef(name: name, kind: .formula)])
        #expect(facts.fullName == "wget2")
        #expect(facts.isDisabled)
        #expect(facts.conflictsWith == ["jq"])
        #expect(facts.isForThisMac)
        #expect(!facts.mayAskForPassword)
        #expect(result.notFound.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func twoNamesOfOnePackageBothGetItsFacts() async throws {
        let brew = try answering(formula: #"{"name": "wget2", "full_name": "wget2", "aliases": ["gnu-wget2"]}"#)

        let asked = formulae(["wget2", "gnu-wget2"])
        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(Set(result.facts.keys) == Set(asked))
        #expect(result.facts.values.allSatisfy { $0.fullName == "wget2" })
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [true, false])
    func aRealNameWinsOverAFormerName(_ realNameFirst: Bool) async throws {
        let real = #"{"name": "tool", "full_name": "tool", "disabled": true}"#
        let renamed = #"{"name": "other", "full_name": "acme/tap/other", "oldnames": ["tool"], "aliases": ["third"]}"#
        let brew = try answering(formula: (realNameFirst ? [real, renamed] : [renamed, real]).joined(separator: ","))

        let asked = formulae(["tool", "third"])
        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(asked.map { result.facts[$0]?.fullName } == ["tool", "acme/tap/other"])
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [true, false])
    func anOfficialNameWinsOverTheShortNameOfAnotherSource(_ officialFirst: Bool) async throws {
        let official = #"{"name": "tool", "full_name": "tool"}"#
        let other = #"{"name": "tool", "full_name": "acme/tap/tool", "oldnames": ["former"]}"#
        let brew = try answering(
            formula: (officialFirst ? [official, other] : [other, official]).joined(separator: ","))

        let asked = formulae(["tool", "former"])
        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(asked.map { result.facts[$0]?.fullName } == ["tool", "acme/tap/tool"])
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (#"{"name": "linux", "version": null}"#, false, false),
        (#"{"name": "arch", "version": "arm64"}"#, true, false),
        (#"{"name": "arch", "version": "arm"}"#, true, false),
        (#"{"name": "arch", "version": "x86_64"}"#, false, true),
        (#"{"name": "arch", "version": "intel"}"#, false, true),
        (#"{"name": "arch", "version": "ppc"}"#, true, true),
        (#"{"name": "xcode", "version": "16.0"}"#, true, true),
    ])
    func aFormulaMayRefuseThisMac(requirement: String, onArm: Bool, onIntel: Bool) async throws {
        let brew = try answering(
            formula: #"{"name": "x", "full_name": "x", "requirements": [\#(requirement)]}"#)
        let client = BrewClient(executable: brew.url)
        let package = BrewPackageRef(name: "x", kind: .formula)

        #expect(try await client.installFacts(of: [package], on: Self.arm).facts[package]?.isForThisMac == onArm)
        #expect(try await client.installFacts(of: [package], on: Self.intel).facts[package]?.isForThisMac == onIntel)
        withExtendedLifetime(brew) {}
    }

    @Test func anotherSourceStaysInTheFullName() async throws {
        let brew = try answering(
            formula: #"""
                {"name": "sentry", "full_name": "getsentry/tools/sentry", "oldnames": ["sentry-cli"], "aliases": [],
                 "conflicts_with": [], "disabled": false, "requirements": []}
                """#)

        let package = BrewPackageRef(name: "sentry-cli", kind: .formula)
        let result = try await BrewClient(executable: brew.url).installFacts(of: [package], on: Self.arm)

        #expect(result.facts[package]?.fullName == "getsentry/tools/sentry")
        let entry = BrewfileEntry(
            kind: .formula, name: "sentry-cli", line: 1, remote: nil, pin: false, optionsLeftOut: [])
        let plan = BrewfileImportPlan(
            document: BrewfileDocument(entries: [entry], skipped: []), installed: [], addedSources: [],
            facts: result.facts, notFound: result.notFound, refused: result.refused,
            appExists: { _ in false })
        #expect(plan.sources == [BrewfileImportPlan.Source(name: "getsentry/tools", packageCount: 1)])
        #expect(plan.selectedSources.isEmpty)
        #expect(plan.formulae.isEmpty)
        withExtendedLifetime(brew) {}
    }

    // MARK: Casks

    @Test(arguments: ["firefox", "mozilla-firefox", "homebrew/cask/Firefox"])
    func aCaskIsFoundByAnyOfItsNames(_ name: String) async throws {
        let brew = try answering(
            cask: #"""
                {"token": "firefox", "full_token": "firefox", "old_tokens": ["mozilla-firefox"], "disabled": true,
                 "depends_on": {"macos": {}}, "artifacts": [{"uninstall": [{"quit": "org.mozilla.firefox"}]},
                   {"app": ["Firefox.app"], "target": "/Applications/Firefox.app"}, {"pkg": ["Extra.pkg"]}]}
                """#)

        let result = try await BrewClient(executable: brew.url).installFacts(of: casks([name]), on: Self.arm)

        let facts = try #require(result.facts[BrewPackageRef(name: name, kind: .cask)])
        #expect(facts.fullName == "firefox")
        #expect(facts.appNames == ["Firefox.app"])
        #expect(facts.mayAskForPassword)
        #expect(facts.isDisabled)
        #expect(facts.isForThisMac)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (#"{"macos": {">=": ["27"]}}"#, 26, false, false),
        (#"{"macos": {">=": ["27"]}}"#, 27, true, true),
        (#"{"macos": {">=": ["10.15"]}}"#, 26, true, true),
        (#"{"macos": {}}"#, 26, true, true),
        (#"{"macos": {"==": ["27"]}}"#, 26, true, true),
        (#"{"macos": {">=": ["next"]}}"#, 26, true, true),
        (#"{"arch": [{"type": "intel", "bits": 64}]}"#, 26, false, true),
        (#"{"arch": [{"type": "arm", "bits": 64}], "macos": {">=": ["14"]}}"#, 26, true, false),
        (#"{"arch": [{"type": "intel", "bits": 64}, {"type": "arm", "bits": 64}]}"#, 26, true, true),
        (#"{"arch": [{"type": "riscv", "bits": 64}]}"#, 26, true, true),
        (#"{"arch": []}"#, 26, true, true),
        (#"{"arch": [{"type": "intel", "bits": 64}], "macos": "27"}"#, 26, false, true),
        (#"{"arch": "intel", "macos": {">=": ["27"]}}"#, 26, false, false),
    ])
    func aCaskMayRefuseThisMac(dependsOn: String, macOSVersion: Int, onArm: Bool, onIntel: Bool) async throws {
        let brew = try answering(cask: #"{"token": "x", "full_token": "x", "depends_on": \#(dependsOn)}"#)
        let client = BrewClient(executable: brew.url)
        let package = BrewPackageRef(name: "x", kind: .cask)
        let arm = BrewfileHost(architecture: .arm, macOSMajorVersion: macOSVersion)
        let intel = BrewfileHost(architecture: .intel, macOSMajorVersion: macOSVersion)

        #expect(try await client.installFacts(of: [package], on: arm).facts[package]?.isForThisMac == onArm)
        #expect(try await client.installFacts(of: [package], on: intel).facts[package]?.isForThisMac == onIntel)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (
            #"""
            {"app": ["Thorium.app", {"target": "Thorium Browser.app"}],
             "target": "/Applications/Thorium Browser.app"}
            """#,
            ["Thorium Browser.app"]
        ),
        (#"{"app": ["Airfoil/Airfoil.app"], "target": "/Applications/Airfoil.app"}"#, ["Airfoil.app"]),
        (
            #"{"app": ["MAX.app", {"target": "MAX/MAX.app"}], "target": "/Applications/MAX/MAX.app"}"#, ["MAX/MAX.app"]
        ),
        (#"{"app": ["Box Edit.app"], "target": "/Users/me/Library/Application Support/Box/Box Edit.app"}"#, []),
        (#"{"app": ["Tool.app"], "target": "/Users/me/Applications/Tool.app"}"#, []),
    ])
    func anAppHasItsNameInApplications(artifact: String, names: [String]) async throws {
        let brew = try answering(cask: #"{"token": "x", "full_token": "x", "artifacts": [\#(artifact)]}"#)

        let package = BrewPackageRef(name: "x", kind: .cask)
        let result = try await BrewClient(executable: brew.url).installFacts(of: [package], on: Self.arm)

        #expect(result.facts[package]?.appNames == names)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (#"{"pkg": ["BoxDrive.pkg"]}"#, true),
        (#"{"keyboard_layout": ["bepo.bundle"], "target": "/Library/Keyboard Layouts/bepo.bundle"}"#, true),
        (#"{"installer": [{"script": {"executable": "install.sh", "args": ["-b"], "sudo": true}}]}"#, true),
        (#"{"installer": [6, {"script": {"executable": "install.sh", "sudo": true}}]}"#, true),
        (#"{"installer": [{"script": {"executable": "install.sh", "sudo": false}}]}"#, false),
        (#"{"installer": [{"script": {"executable": "install.sh"}}]}"#, false),
        (#"{"installer": [{"manual": "Installer.app"}]}"#, false),
        (#"{"uninstall": [{"script": {"executable": "uninstall.sh", "sudo": true}}]}"#, false),
    ])
    func aCaskMayAskForAPassword(artifact: String, asks: Bool) async throws {
        let brew = try answering(cask: #"{"token": "x", "full_token": "x", "artifacts": [\#(artifact)]}"#)

        let package = BrewPackageRef(name: "x", kind: .cask)
        let result = try await BrewClient(executable: brew.url).installFacts(of: [package], on: Self.arm)

        #expect(result.facts[package]?.mayAskForPassword == asks)
        withExtendedLifetime(brew) {}
    }

    // MARK: Unexpected answers

    @Test func anUnexpectedValueIsNotARefusal() async throws {
        let brew = try FakeBrew(
            #"""
            if [ "$3" = --formula ]; then cat <<'JSON'
            {"formulae": [
              {"name": 1, "full_name": "a", "new_key": {}, "requirements": [4, {"name": ["linux"]}, {"version": "arm"}],
               "disabled": "yes", "conflicts_with": "jq", "oldnames": 3, "aliases": [2]},
              {"name": "b", "full_name": "b", "requirements": "linux"}], "casks": [], "other": 1}
            JSON
            else cat <<'JSON'
            {"formulae": [], "casks": [
              {"token": 1, "full_token": "a", "new_key": [], "disabled": "yes", "old_tokens": {}, "artifacts": null,
               "depends_on": ["macos"]},
              {"token": "b", "full_token": "b", "depends_on": {"arch": [3], "macos": "27"},
               "artifacts": [5, {"installer": "x"}, {"installer": [6, {"script": "x"}, {"script": {"sudo": "true"}}]}]}
            ]}
            JSON
            fi
            """#)

        let asked = formulae(["a", "b"]) + casks(["a", "b"])
        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(Set(result.facts.keys) == Set(asked))
        for facts in result.facts.values {
            #expect(facts.isForThisMac)
            #expect(!facts.isDisabled)
            #expect(facts.conflictsWith.isEmpty)
            #expect(facts.appNames.isEmpty)
            #expect(!facts.mayAskForPassword)
        }
        withExtendedLifetime(brew) {}
    }

    @Test func aRequirementOfAnUnknownShapeDoesNotHideTheOthers() async throws {
        let brew = try answering(
            formula: #"{"name": "x", "full_name": "x", "requirements": [4, {"name": "linux", "version": 5}]}"#)

        let package = BrewPackageRef(name: "x", kind: .formula)
        let result = try await BrewClient(executable: brew.url).installFacts(of: [package], on: Self.arm)

        #expect(result.facts[package]?.isForThisMac == false)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (BrewPackageKind.formula, #"{"formulae": [{"name": "x"}], "casks": []}"#),
        (.cask, #"{"formulae": [], "casks": [{"token": "x"}]}"#),
        (.formula, #"{"formulae": [], "casks": []}"#),
        (.formula, #"{"formulae": [{"name": "y", "full_name": "acme/tap/y"}], "casks": []}"#),
        (.cask, #"{"formulae": [], "casks": [{"token": "y", "full_token": "y"}]}"#),
        (.formula, "not JSON"),
    ])
    func anAnswerWithoutThePackageIsThrown(kind: BrewPackageKind, json: String) async throws {
        let brew = try FakeBrew("cat <<'JSON'\n\(json)\nJSON")

        await #expect(throws: BrewParser.ParseError.self) {
            try await BrewClient(executable: brew.url)
                .installFacts(of: [BrewPackageRef(name: "x", kind: kind)], on: Self.arm)
        }
        withExtendedLifetime(brew) {}
    }
}

// MARK: Helpers

extension BrewInstallFactsTests {
    func formulae(_ names: [String]) -> [BrewPackageRef] { names.map { BrewPackageRef(name: $0, kind: .formula) } }

    func casks(_ names: [String]) -> [BrewPackageRef] { names.map { BrewPackageRef(name: $0, kind: .cask) } }

    func answering(formula: String = "", cask: String = "") throws -> FakeBrew {
        try FakeBrew("cat <<'JSON'\n{\"formulae\": [\(formula)], \"casks\": [\(cask)]}\nJSON")
    }
}
