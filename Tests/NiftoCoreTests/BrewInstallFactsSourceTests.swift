// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoTestSupport
import Testing

@testable import NiftoCore

extension BrewInstallFactsTests {

    // MARK: Official source or any source

    @Test(arguments: [["added", "homebrew/core/added"], ["homebrew/core/added", "added"]])
    func anOfficialNameDoesNotGetThePackageOfAnotherSource(_ names: [String]) async throws {
        let brew = try catalogue()

        let result = try await BrewClient(executable: brew.url).installFacts(of: formulae(names), on: Self.arm)

        #expect(result.facts.mapValues(\.fullName) == [formulae(["added"])[0]: "acme/open/added"])
        #expect(result.notFound == Set(formulae(["homebrew/core/added"])))
        #expect(result.refused.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [["homebrew/core/moved"], ["homebrew/core/moved", "wget"]])
    func anOfficialNameThatMovedToAnotherSourceIsNotFound(_ names: [String]) async throws {
        let brew = try FakeBrew(
            #"""
            moved='{"name": "moved", "full_name": "acme/open/moved"}'
            wget='{"name": "wget", "full_name": "wget"}'
            case "$*" in
            *moved*wget) echo "{\"formulae\": [$moved, $wget], \"casks\": []}" ;;
            *) echo "{\"formulae\": [$moved], \"casks\": []}" ;;
            esac
            """#)

        let result = try await BrewClient(executable: brew.url).installFacts(of: formulae(names), on: Self.arm)

        #expect(result.notFound == Set(formulae(["homebrew/core/moved"])))
        #expect(Set(result.facts.keys) == Set(formulae(names)).subtracting(result.notFound))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["", #"{"name": "y", "full_name": "y"}"#])
    func anOfficialNameWithoutAnAnswerIsThrown(_ answer: String) async throws {
        let brew = try answering(formula: answer)

        await #expect(throws: BrewParser.ParseError.self) {
            try await BrewClient(executable: brew.url)
                .installFacts(of: formulae(["homebrew/core/x"]), on: Self.arm)
        }
        withExtendedLifetime(brew) {}
    }

    @Test func aNameTwoPackagesCouldHaveIsAskedAlone() async throws {
        let brew = try FakeBrew(
            #"""
            first='{"name": "tool", "full_name": "acme/open/tool"}'
            second='{"name": "other", "full_name": "acme/more/other", "oldnames": ["tool"]}'
            case "$*" in
            *" tool") echo "{\"formulae\": [$second], \"casks\": []}" ;;
            *) echo "{\"formulae\": [$first, $second], \"casks\": []}" ;;
            esac
            """#)
        let asked = formulae(["tool", "acme/open/tool"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(brew.calls == [call(["tool", "acme/open/tool"]), call(["tool"])])
        #expect(asked.map { result.facts[$0]?.fullName } == ["acme/more/other", "acme/open/tool"])
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["acme/open/former", "acme/homebrew-open/former", "Acme/Open/Former"])
    func aFormerNameIsFoundInTheSourceWrittenWithIt(_ name: String) async throws {
        let brew = try answering(
            formula: #"""
                {"name": "former", "full_name": "former"},
                {"name": "new", "full_name": "acme/open/new", "oldnames": ["former"]}
                """#)
        let asked = formulae([name])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(result.facts[asked[0]]?.fullName == "acme/open/new")
        withExtendedLifetime(brew) {}
    }

    // MARK: Refused, its source is not trusted

    @Test(arguments: [BrewPackageKind.formula, .cask])
    func aRefusedNameDoesNotHideTheOthers(_ kind: BrewPackageKind) async throws {
        let brew = try catalogue()
        let asked = ["wget", "Refused", "jq", "nosuchname"].map { BrewPackageRef(name: $0, kind: kind) }

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        let target = try #require(BrewTrustTarget(kind: kind == .formula ? .formula : .cask, name: "acme/shut/refused"))
        #expect(result.refused == [asked[1]: target])
        #expect(Set(result.facts.keys) == [asked[0], asked[2]])
        #expect(result.notFound == [asked[3]])
        withExtendedLifetime(brew) {}
    }

    @Test func aRefusedNameAmongFiftyCostsFewCalls() async throws {
        let brew = try catalogue()
        let names = (1...49).map { "p\($0)" } + ["refused"]

        let result = try await BrewClient(executable: brew.url).installFacts(of: formulae(names), on: Self.arm)

        #expect(result.facts.count == 49)
        #expect(result.refused.count == 1)
        #expect(brew.calls.count <= 13)
        withExtendedLifetime(brew) {}
    }

    @Test func aRefusalUnderAnotherNameIsForTheNameAsked() async throws {
        let brew = try FakeBrew(
            #"""
            case "$*" in
            *old*) echo 'Error: Refusing to load formula acme/shut/new from untrusted tap acme/shut.' >&2; exit 1 ;;
            *) echo '{"formulae": [{"name": "new", "full_name": "new"}], "casks": []}' ;;
            esac
            """#)
        let asked = formulae(["old", "new"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(result.refused.mapValues(\.name) == [asked[0]: "acme/shut/new"])
        #expect(result.facts.mapValues(\.fullName) == [asked[1]: "new"])
        withExtendedLifetime(brew) {}
    }

    @Test func anOfficialNameThatMovedToARefusedSourceIsNotFound() async throws {
        let brew = try FakeBrew(
            "echo 'Error: Refusing to load formula acme/shut/moved from untrusted tap acme/shut.' >&2; exit 1")
        let asked = formulae(["homebrew/core/moved"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(result.notFound == Set(asked))
        #expect(result.refused.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func aRefusalOfTheOtherKindIsThrown() async throws {
        let brew = try FakeBrew(
            "echo 'Error: Refusing to load formula acme/shut/x from untrusted tap acme/shut.' >&2; exit 1")

        await #expect {
            try await BrewClient(executable: brew.url).installFacts(of: casks(["x"]), on: Self.arm)
        } throws: { error in
            if case BrewError.commandFailed(1, _, _) = error { true } else { false }
        }
        withExtendedLifetime(brew) {}
    }
}
