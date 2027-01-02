// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension BrewfileImportPlan.Note {
    var text: String {
        switch self {
        case .from(let source): String(localized: "From \(source)")
        case .takesOver(let apps):
            String(
                localized:
                    "Homebrew will take over \(ListFormatter.localizedString(byJoining: apps)), already on this Mac")
        case .unlinks(let names) where names.count > 1:
            String(localized: "Unlinks \(ListFormatter.localizedString(byJoining: names)), which conflict with it")
        case .unlinks(let names): String(localized: "Unlinks \(names.joined()), which conflicts with it")
        case .mayAskForPassword: String(localized: "May ask for your password")
        case .pinnedAfterInstall: String(localized: "Pinned after install")
        }
    }
}

extension BrewfileImportPlan.Reason {
    var text: String {
        switch self {
        case .needsAnotherTool(let tool): String(localized: "needs another tool (\(tool))")
        case .rubyCode: String(localized: "depends on Ruby code Nifto doesn't run")
        case .notForThisMac: String(localized: "not for this Mac")
        case .invalidName: String(localized: "not a name Homebrew uses")
        case .optionsOnly: String(localized: "an option, not a package")
        case .noLongerNeeded: String(localized: "no longer needed")
        case .customAddress: String(localized: "custom address: add it from Sources")
        case .addedWithAnotherAddress: String(localized: "source added with another address")
        case .fileNotFullyRead:
            String(localized: "the file has lines Nifto can't read: add this source from Sources")
        case .installedFrom(let source): String(localized: "installed from \(source)")
        case .notFound: String(localized: "not found in Homebrew")
        case .sourceNotTrusted(let source): String(localized: "its source \(source) is not in Homebrew's trust list")
        case .disabled: String(localized: "disabled by Homebrew")
        case .sameName: String(localized: "same name as another package in the file")
        case .sourceNotIncluded: String(localized: "source not included")
        case .appNotConfirmed(let app):
            String(localized: "Nifto can't confirm that \(app), already on this Mac, is the same app")
        case .appAtAnotherVersion(let app):
            String(localized: "Nifto can't confirm that \(app), already on this Mac, is at Homebrew's version")
        case .sourceToAddFirst:
            String(localized: "add its source from Sources and trust it, then import again")
        }
    }
}

extension BrewfileEntry.Kind {
    var label: LocalizedStringResource {
        switch self {
        case .tap: "Source"
        case .formula: BrewPackageKind.formula.label
        case .cask: BrewPackageKind.cask.label
        }
    }
}
