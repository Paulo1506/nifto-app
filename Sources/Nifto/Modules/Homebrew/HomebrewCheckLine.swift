// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

enum HomebrewCheckLine: Equatable {
    case keptOff
    case off
    case waiting(BrewCheckDecision.Deferral)
    case daily

    init(isBlockedByBrew: Bool, decision: BrewCheckDecision) {
        if isBlockedByBrew {
            self = .keptOff
        } else {
            switch decision {
            case .off: self = .off
            case .deferred(let deferral): self = .waiting(deferral)
            case .wait, .runNow: self = .daily
            }
        }
    }

    var text: LocalizedStringResource {
        switch self {
        case .keptOff: "Kept off by the HOMEBREW_NO_AUTO_UPDATE variable, for example in a brew.env file."
        case .off: "Automatic check is off."
        case .waiting(.lowPower): "Waiting: Low Power Mode is on."
        case .waiting(.lowData): "Waiting: Low Data Mode is on."
        case .waiting(.offline): "Waiting for a connection."
        case .daily: "Checks automatically every day."
        }
    }
}

extension HomebrewModule {
    var checkLine: HomebrewCheckLine {
        HomebrewCheckLine(isBlockedByBrew: isCheckBlockedByBrew, decision: checkDecision)
    }
}

struct HomebrewCheckStatus: View {
    let line: HomebrewCheckLine

    @AppStorage(SettingsView.pageKey) private var settingsPage: SettingsView.Page = .general
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        LineOrStack {
            Text(line.text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if line == .off {
                Button("Turn On…") {
                    settingsPage = .module(HomebrewModule.descriptor.id)
                    AppActivation.open(WindowID.settings, with: openWindow)
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        .font(.callout)
    }
}
