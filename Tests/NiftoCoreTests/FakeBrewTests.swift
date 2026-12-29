// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("BrewClient with a fake brew", .timeLimit(.minutes(1)))
struct FakeBrewTests {

    @Test func searchWithNoMatchReturnsEmptyResults() async throws {
        let brew = try FakeBrew(
            #"""
            if [ "$2" = --desc ]; then echo '==> Formulae'; exit 0; fi
            echo 'Error: No formulae or casks found for "zzz".' >&2; exit 1
            """#)
        let results = try await BrewClient(executable: brew.url).search("zzz")
        #expect(results.all(.formula).isEmpty)
        #expect(results.all(.cask).isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func searchRunsBothSearchesForEachKind() async throws {
        let brew = try FakeBrew("exit 0")
        _ = try await BrewClient(executable: brew.url).search("pdf")
        let expected = [
            "search --formula pdf", "search --cask pdf", "search --desc --formula pdf", "search --desc --cask pdf",
        ]
        #expect(Set(brew.calls) == Set(expected))
        #expect(brew.calls.count == expected.count)
        withExtendedLifetime(brew) {}
    }

    @Test func nameMatchesComeFirstWithoutRepeats() async throws {
        let brew = try FakeBrew(
            #"""
            case "$2 $3" in
            "--formula pdf") printf 'diff-pdf\nqpdf\n' ;;
            "--desc --formula") printf '==> Formulae\nbriss: Crop PDF files\nqpdf: Tools for PDF\n' ;;
            "--desc --cask") printf '==> Casks\nskim: (Skim) PDF reader\n' ;;
            esac
            """#)
        let results = try await BrewClient(executable: brew.url).search("pdf")
        #expect(results.all(.formula) == ["diff-pdf", "qpdf", "briss"])
        #expect(results.all(.cask) == ["skim"])
        withExtendedLifetime(brew) {}
    }

    @Test func otherFailuresAreThrownWithAHint() async throws {
        let brew = try FakeBrew("echo 'sudo: a terminal is required to read the password' >&2; exit 1")
        do {
            try await BrewClient(executable: brew.url).run(["upgrade", "--cask", "x"])
            Issue.record("expected a failure")
        } catch BrewError.commandFailed(let code, _, let hint) {
            #expect(code == 1)
            #expect(hint == .needsAdministratorPassword)
        }
        withExtendedLifetime(brew) {}
    }

    @Test func acceptedExitCodesAreNotFailures() async throws {
        let brew = try FakeBrew("echo 'Warning: something to look at'; exit 1")
        let result = try await BrewClient(executable: brew.url).run(["doctor"], acceptedExitCodes: [0, 1])
        #expect(result.exitCode == 1)
        #expect(result.standardOutput.contains("Warning"))
        withExtendedLifetime(brew) {}
    }

    @Test func aReadHasATimeLimit() async throws {
        let brew = try FakeBrew("exec sleep 20")
        let client = BrewClient(executable: brew.url, readTimeLimit: .milliseconds(300))
        let start = ContinuousClock.now

        await #expect {
            try await client.outdatedPackages()
        } throws: { error in
            if case BrewError.timedOut = error { true } else { false }
        }

        #expect(start.duration(to: .now) < .seconds(10))
        withExtendedLifetime(brew) {}
    }

    @Test func aCommandThatChangesSomethingHasNone() async throws {
        let brew = try FakeBrew("sleep 1; echo done")
        let client = BrewClient(executable: brew.url, readTimeLimit: .milliseconds(300))

        #expect(try await client.run(["upgrade"]).standardOutput == "done\n")
        withExtendedLifetime(brew) {}
    }

    @Test func aHiddenPackageThatNeverAnswersKeepsTheOthers() async throws {
        let brew = try FakeBrew(
            "if [ \"$4\" = bar ]; then exec sleep 20; fi; echo 'Error: Refusing to load foo.' >&2; exit 1")
        let client = BrewClient(executable: brew.url, readTimeLimit: .seconds(4))

        let hidden = try await client.hiddenPackages(listed: [.formula: ["foo", "bar", "baz"]], loaded: [])

        #expect(hidden.map(\.ref.name) == ["foo", "bar", "baz"])
        #expect(hidden.map(\.reason) == ["Refusing to load foo.", nil, nil])
        // Not one limit for each package left.
        #expect(brew.calls.count == 2)
        withExtendedLifetime(brew) {}
    }
}
