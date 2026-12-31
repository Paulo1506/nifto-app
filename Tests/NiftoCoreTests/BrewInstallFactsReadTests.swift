// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoTestSupport
import Testing

@testable import NiftoCore

extension BrewInstallFactsTests {

    // MARK: Groups

    @Test func namesAreAskedByGroupsOfFifty() async throws {
        let brew = try catalogue()
        let names = (1...120).map { "p\($0)" }

        let result = try await BrewClient(executable: brew.url).installFacts(of: formulae(names), on: Self.arm)

        #expect(brew.calls == [call(names[0..<50]), call(names[50..<100]), call(names[100..<120])])
        #expect(Set(result.facts.keys) == Set(formulae(names)))
        #expect(result.facts.allSatisfy { $0.key.name == $0.value.fullName })
        withExtendedLifetime(brew) {}
    }

    @Test func aPackageWrittenTwiceIsAskedOnce() async throws {
        let brew = try catalogue()
        let asked = formulae(["wget", "jq", "wget", "homebrew/core/wget", "WGET"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(brew.calls == [call(["wget", "jq", "homebrew/core/wget"])])
        #expect(Set(result.facts.keys) == Set(asked))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["Homebrew/Core/wget", "homebrew/core/WGET", "linuxbrew/core/wget", "homebrew/homebrew-core/wget"])
    func aFormulaWrittenWithItsSourceIsFoundInAnyCase(_ name: String) async throws {
        let brew = try catalogue()
        let asked = formulae([name, "wget", "jq"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(brew.calls == [call(["homebrew/core/wget", "wget", "jq"])])
        #expect(Set(result.facts.keys) == Set(asked))
        #expect(result.notFound.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func eachKindHasItsOwnCallsAndFacts() async throws {
        let brew = try FakeBrew(
            #"""
            if [ "$3" = --formula ]
            then echo '{"formulae": [{"name": "docker", "full_name": "docker", "disabled": true}], "casks": []}'
            else echo '{"formulae": [], "casks": [{"token": "docker", "full_token": "docker"}]}'
            fi
            """#)
        let formula = BrewPackageRef(name: "docker", kind: .formula)
        let cask = BrewPackageRef(name: "docker", kind: .cask)

        let result = try await BrewClient(executable: brew.url).installFacts(of: [cask, formula], on: Self.arm)

        #expect(Set(brew.calls) == ["info --json=v2 --formula docker", "info --json=v2 --cask docker"])
        #expect(brew.calls.count == 2)
        #expect(result.facts[formula]?.isDisabled == true)
        #expect(result.facts[cask]?.isDisabled == false)
        withExtendedLifetime(brew) {}
    }

    @Test func nothingToAskMakesNoCall() async throws {
        let brew = try catalogue()

        let result = try await BrewClient(executable: brew.url).installFacts(of: [], on: Self.arm)

        #expect(result.facts.isEmpty)
        #expect(result.notFound.isEmpty)
        #expect(brew.calls.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func aNameThatIsNotValidMakesNoCall() async throws {
        let brew = try catalogue()

        await #expect {
            try await BrewClient(executable: brew.url)
                .installFacts(of: formulae(["wget"]) + casks(["-x"]), on: Self.arm)
        } throws: { error in
            if case BrewError.invalidInput = error { true } else { false }
        }

        #expect(brew.calls.isEmpty)
        withExtendedLifetime(brew) {}
    }

    // MARK: Names brew does not know

    @Test(arguments: ["nosuchname", "NoSuchName", "homebrew/core/nosuchname", "nosuch-suggested"])
    func anUnknownNameDoesNotHideTheOthers(_ unknown: String) async throws {
        let brew = try catalogue()
        let asked = formulae(["wget", unknown, "jq"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        let sentName = unknown.lowercased()
        #expect(brew.calls == [call(["wget", sentName, "jq"]), call(["wget", "jq"])])
        #expect(result.notFound == Set(formulae([unknown])))
        #expect(Set(result.facts.keys) == Set(formulae(["wget", "jq"])))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["nosuchcask", "NoSuchCask", "homebrew/cask/nosuchcask"])
    func anUnknownCaskDoesNotHideTheOthers(_ unknown: String) async throws {
        let brew = try catalogue()
        let asked = casks(["firefox", unknown])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(
            brew.calls == ["info --json=v2 --cask firefox \(unknown.lowercased())", "info --json=v2 --cask firefox"])
        #expect(result.notFound == Set(casks([unknown])))
        #expect(Set(result.facts.keys) == Set(casks(["firefox"])))
        withExtendedLifetime(brew) {}
    }

    @Test func eachUnknownNameIsOneMoreCall() async throws {
        let brew = try catalogue()
        let asked = formulae(["nosuch1", "wget", "nosuch2"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(brew.calls == [call(["nosuch1", "wget", "nosuch2"]), call(["wget", "nosuch2"]), call(["wget"])])
        #expect(result.notFound == Set(formulae(["nosuch1", "nosuch2"])))
        #expect(Set(result.facts.keys) == Set(formulae(["wget"])))
        withExtendedLifetime(brew) {}
    }

    @Test func noCallIsMadeWithoutAName() async throws {
        let brew = try catalogue()
        let asked = formulae(["nosuch1", "nosuch2"])

        let result = try await BrewClient(executable: brew.url).installFacts(of: asked, on: Self.arm)

        #expect(brew.calls == [call(["nosuch1", "nosuch2"]), call(["nosuch2"])])
        #expect(result.notFound == Set(asked))
        #expect(result.facts.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func anErrorAboutANameThatWasNotSentCutsTheGroupInTwo() async throws {
        let brew = try FakeBrew(
            #"""
            case "$*" in
            *" wget") echo '{"formulae": [{"name": "wget", "full_name": "wget"}], "casks": []}' ;;
            *) echo 'Error: No available formula with the name "acme/tap/renamed".' >&2; exit 1 ;;
            esac
            """#)
        let asked = formulae(["renamed", "wget"])

        let result = try await BrewClient(executable: brew.url).installFacts(
            of: asked + formulae(["moved"]), on: Self.arm)

        #expect(
            brew.calls == [
                call(["renamed", "wget", "moved"]), call(["renamed"]), call(["wget", "moved"]), call(["wget"]),
                call(["moved"]),
            ])
        #expect(result.notFound == Set(formulae(["renamed", "moved"])))
        #expect(Set(result.facts.keys) == Set(formulae(["wget"])))
        withExtendedLifetime(brew) {}
    }

    // MARK: Other failures

    @Test(arguments: [["wget", "jq"], ["wget"]])
    func anotherFailureIsThrown(_ names: [String]) async throws {
        let brew = try FakeBrew(
            #"""
            echo 'Error: Failure while executing; `/usr/bin/env curl --fail` exited with 6.' >&2
            echo 'curl: (6) No available formula with the name "wget"' >&2; exit 1
            """#)

        await #expect {
            try await BrewClient(executable: brew.url).installFacts(of: formulae(names), on: Self.arm)
        } throws: { error in
            if case BrewError.commandFailed(1, _, _) = error { true } else { false }
        }

        #expect(brew.calls.count == 1)
        withExtendedLifetime(brew) {}
    }

    @Test func aGroupThatNeverAnswersIsNotAskedAgain() async throws {
        let brew = try FakeBrew("exec sleep 20")
        let client = BrewClient(executable: brew.url, readTimeLimit: .milliseconds(300))

        await #expect {
            try await client.installFacts(of: formulae((1...60).map { "p\($0)" }), on: Self.arm)
        } throws: { error in
            if case BrewError.timedOut = error { true } else { false }
        }

        #expect(brew.calls.count <= 1)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [1, 2])
    func aCancelledReadStartsNoOtherCall(callToCancel: Int) async throws {
        let brew = try FakeBrew(
            #"""
            case "$*" in
            *nosuchname*) echo 'Error: No available formula with the name "nosuchname".' >&2; exit 1 ;;
            esac
            exec sleep 20
            """#)
        let client = BrewClient(executable: brew.url)
        let names = (callToCancel == 2 ? ["nosuchname"] : []) + (1...60).map { "p\($0)" }
        let asked = formulae(names)
        let start = ContinuousClock.now

        let read = Task { try await client.installFacts(of: asked, on: Self.arm) }
        #expect(try await waitUntil { brew.calls.count == callToCancel })
        read.cancel()

        await #expect(throws: CancellationError.self) { try await read.value }
        #expect(brew.calls.count == callToCancel)
        #expect(start.duration(to: .now) < .seconds(15))
        withExtendedLifetime(brew) {}
    }

    // MARK: Helpers

    func call(_ names: some Sequence<String>, _ kind: BrewPackageKind = .formula) -> String {
        "info --json=v2 \(kind.flag) " + names.joined(separator: " ")
    }

    /// Answers as Homebrew 7.0.22 does. "nosuch…" is unknown, "added…" is in an added source, "refused…" in one that
    /// is not trusted; every other name is official.
    func catalogue() throws -> FakeBrew {
        try FakeBrew(
            #"""
            echo 'Warning: something else' >&2
            kind="$3"; shift 3; list=
            unknown() {
              if [ "$kind" = --formula ]
              then echo "Error: No available formula with the name \"$1\".$2" >&2
              else echo "Error: Cask '$1' is unavailable: No Cask with this name exists." >&2
              fi
              exit 1
            }
            for name in "$@"; do
              full="$name"
              case "$name" in
              nosuch-suggested) unknown "$name" " Did you mean such or much?" ;;
              nosuch*|homebrew/*/nosuch*|homebrew/*/added*|homebrew/*/refused*) unknown "$name" ;;
              homebrew/*/*[[:upper:]]*) unknown "$name" ;;
              refused*)
                echo "Error: Refusing to load ${kind#--} acme/shut/$name from untrusted tap acme/shut." >&2; exit 1 ;;
              added*) full="acme/open/$name" ;;
              homebrew/*/*) full="${name##*/}" ;;
              esac
              if [ "$kind" = --formula ]
              then list="$list${list:+,}{\"name\": \"${full##*/}\", \"full_name\": \"$full\"}"
              else list="$list${list:+,}{\"token\": \"${full##*/}\", \"full_token\": \"$full\"}"
              fi
            done
            if [ "$kind" = --formula ]
            then echo "{\"formulae\": [$list], \"casks\": []}"
            else echo "{\"formulae\": [], \"casks\": [$list]}"
            fi
            """#)
    }
}
