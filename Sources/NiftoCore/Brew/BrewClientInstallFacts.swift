// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct BrewInstallFactsAnswer: Sendable {
    public let facts: [BrewPackageRef: BrewInstallFacts]
    public let notFound: Set<BrewPackageRef>
    public let refused: [BrewPackageRef: BrewTrustTarget]
}

extension BrewClient {
    private static let namesPerCall = 50

    /// `packages` are named as in the file, and so are those of the answer.
    public func installFacts(
        of packages: [BrewPackageRef], on mac: BrewfileHost = .current
    ) async throws -> BrewInstallFactsAnswer {
        guard packages.allSatisfy({ BrewValidation.isValidPackageName($0.name) }) else {
            throw BrewError.invalidInput("names")
        }
        let questions = packages.map(BrewfileImportNames.question(inFile:))
        var reading = InstallFactsReading(client: self, mac: mac)
        for (kind, names) in questions.uniqued().byKind() {
            for start in stride(from: 0, to: names.count, by: Self.namesPerCall) {
                try await reading.ask(Array(names[start...].prefix(Self.namesPerCall)), kind: kind)
            }
        }
        let asked = Array(zip(packages, questions))
        return BrewInstallFactsAnswer(
            facts: asked.reduce(into: [:]) { $0[$1.0] = reading.facts[$1.1] },
            notFound: Set(asked.filter { reading.notFound.contains($0.1) }.map(\.0)),
            refused: asked.reduce(into: [:]) { $0[$1.0] = reading.refused[$1.1] })
    }
}

private struct InstallFactsReading {
    let client: BrewClient
    let mac: BrewfileHost
    var facts: [BrewPackageRef: BrewInstallFacts] = [:]
    var notFound: Set<BrewPackageRef> = []
    var refused: [BrewPackageRef: BrewTrustTarget] = [:]

    mutating func ask(_ names: [String], kind: BrewPackageKind) async throws {
        guard !names.isEmpty else { return }
        let output: String
        do {
            output = try await client.read(["info", "--json=v2", kind.flag] + names).standardOutput
        } catch {
            guard case BrewError.commandFailed(_, let errorOutput, _) = error,
                let failure = BrewParser.installFactsFailure(kind, from: errorOutput)
            else { throw error }
            return try await ask(names, kind: kind, after: failure)
        }

        let answer = try BrewParser.installFacts(from: Data(output.utf8), mac: mac)
        for name in names {
            let package = BrewPackageRef(name: name, kind: kind)
            if let found = answer.facts(for: package) {
                facts[package] = found
            } else if names.count > 1 {
                try await ask([name], kind: kind)
            } else if package.isFromOfficialSource, answer.isFromAnotherSource {
                notFound.insert(package)
            } else {
                throw BrewParser.ParseError.invalidJSON(details: "no answer for \(name)")
            }
        }
    }

    /// One name is enough for brew to answer nothing. Its error gives only the first one, and sometimes under another
    /// name: "homebrew/core/gimp" becomes "homebrew/cask/gimp" (Homebrew 7.0.22).
    private mutating func ask(
        _ names: [String], kind: BrewPackageKind, after failure: BrewParser.InstallFactsFailure
    ) async throws {
        if names.count == 1 {
            let package = BrewPackageRef(name: names[0], kind: kind)
            switch failure {
            case .unknown: notFound.insert(package)
            case .refused where package.isFromOfficialSource: notFound.insert(package)
            case .refused(let target): refused[package] = target
            }
        } else if case .unknown(let name) = failure, names.contains(name) {
            notFound.insert(BrewPackageRef(name: name, kind: kind))
            try await ask(names.filter { $0 != name }, kind: kind)
        } else {
            let half = names.count / 2
            try await ask(Array(names[..<half]), kind: kind)
            try await ask(Array(names[half...]), kind: kind)
        }
    }
}
