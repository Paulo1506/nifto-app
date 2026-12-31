// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

extension BrewParser {

    enum InstallFactsFailure {
        case unknown(String)
        case refused(BrewTrustTarget)
    }

    static func installFactsFailure(_ kind: BrewPackageKind, from errorOutput: String) -> InstallFactsFailure? {
        if let name = unknownPackage(kind, from: errorOutput) { return .unknown(name) }
        guard let target = errorReason(from: errorOutput).flatMap(BrewTrustTarget.init(refusal:)),
            target.flag == kind.flag
        else { return nil }
        return .refused(target)
    }

    static func installFacts(from data: Data, mac: BrewfileHost) throws -> InstallFactsAnswer {
        let answer = try decode(InstallFactsDTO.self, from: data)
        return InstallFactsAnswer(
            packages: answer.formulae.map { $0.described(on: mac) } + answer.casks.map { $0.described(on: mac) })
    }

    struct InstallFactsAnswer {
        fileprivate let packages: [DescribedPackage]

        var isFromAnotherSource: Bool { !packages.isEmpty && packages.allSatisfy { $0.source != nil } }

        /// `nil` when no package has this name, or when several could be the one brew takes for it.
        func facts(for asked: BrewPackageRef) -> BrewInstallFacts? {
            let name = BrewfileImportNames.package(fromBrew: asked)
            if let package = packages.first(where: { $0.realName == name }) { return package.facts }

            let hasSource = BrewTapName.tap(ofPackage: asked.name) != nil
            let source = BrewTapName.tap(ofPackage: name.name)
            let others = packages.filter { package in
                (!hasSource || package.source == source) && package.otherNames.contains(name.withoutSource.name)
            }
            return others.count == 1 ? others[0].facts : nil
        }
    }

    // MARK: JSON shapes

    fileprivate struct DescribedPackage {
        let realName: BrewPackageRef
        let otherNames: Set<String>
        let facts: BrewInstallFacts

        init(kind: BrewPackageKind, otherNames: [String], facts: BrewInstallFacts) {
            realName = BrewfileImportNames.package(fromBrew: BrewPackageRef(name: facts.fullName, kind: kind))
            self.otherNames = Set(otherNames.map { $0.lowercased() })
            self.facts = facts
        }

        var source: String? { BrewTapName.tap(ofPackage: realName.name) }
    }

    private struct InstallFactsDTO: Decodable {
        let formulae: [FormulaFactsDTO]
        let casks: [CaskFactsDTO]
    }

    private struct FormulaFactsDTO: Decodable {
        let fullName: String
        let name: Lenient<String>?
        let aliases: Lenient<[String]>?
        let oldnames: Lenient<[String]>?
        let conflictsWith: Lenient<[String]>?
        let disabled: Lenient<Bool>?
        let requirements: Lenient<[Lenient<RequirementDTO>]>?

        func described(on mac: BrewfileHost) -> DescribedPackage {
            DescribedPackage(
                kind: .formula,
                otherNames: [name?.value].compactMap(\.self) + (aliases?.value ?? []) + (oldnames?.value ?? []),
                facts: BrewInstallFacts(
                    fullName: fullName, isDisabled: disabled?.value ?? false,
                    isForThisMac: !(requirements?.value ?? []).contains { $0.value?.refuses(mac) ?? false },
                    conflictsWith: conflictsWith?.value ?? []))
        }
    }

    private struct RequirementDTO: Decodable {
        let name: String
        let version: Lenient<String>?

        func refuses(_ mac: BrewfileHost) -> Bool {
            switch name {
            case "linux": true
            case "arch": version?.value.flatMap(architecture(named:)).map { $0 != mac.architecture } ?? false
            default: false
            }
        }
    }

    private struct CaskFactsDTO: Decodable {
        let fullToken: String
        let token: Lenient<String>?
        let oldTokens: Lenient<[String]>?
        let disabled: Lenient<Bool>?
        let dependsOn: Lenient<CaskRequirementsDTO>?
        let artifacts: Lenient<[ArtifactDTO]>?

        func described(on mac: BrewfileHost) -> DescribedPackage {
            let artifacts = artifacts?.value ?? []
            let folder = "/Applications/"
            return DescribedPackage(
                kind: .cask, otherNames: [token?.value].compactMap(\.self) + (oldTokens?.value ?? []),
                facts: BrewInstallFacts(
                    fullName: fullToken, isDisabled: disabled?.value ?? false,
                    isForThisMac: !(dependsOn?.value?.refuses(mac) ?? false),
                    mayAskForPassword: artifacts.contains(where: \.mayAskForPassword),
                    appNames: artifacts.flatMap(\.appPaths).filter { $0.hasPrefix(folder) }
                        .map { String($0.dropFirst(folder.count)) }))
        }
    }

    private struct CaskRequirementsDTO: Decodable {
        struct Processor: Decodable { let type: String }
        let arch: Lenient<[Processor]>?
        let macos: Lenient<[String: [String]]>?

        func refuses(_ mac: BrewfileHost) -> Bool {
            if let architectures = arch?.value?.map({ architecture(named: $0.type) }), !architectures.isEmpty,
                architectures.allSatisfy({ $0 != nil && $0 != mac.architecture })
            {
                return true
            }
            guard let minimum = macos?.value?[">="]?.first?.split(separator: ".").first.flatMap({ Int($0) }) else {
                return false
            }
            return minimum > mac.macOSMajorVersion
        }
    }

    private static func architecture(named name: String) -> BrewfileHost.Architecture? {
        switch name {
        case "arm", "arm64": .arm
        case "intel", "x86_64": .intel
        default: nil
        }
    }
}
