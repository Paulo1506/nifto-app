// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import SwiftUI

enum HomebrewUpdateDate: Equatable {
    case notRead
    case never
    case known(Date)

    var date: Date? {
        if case .known(let date) = self { date } else { nil }
    }
}

enum HomebrewLine: Equatable {
    case stoppingCheck
    case command(String)
    case updating
    case checking
    case notRead
    case failed(BrewCheckFailure, lastSuccess: Date?)
    case upToDate(Date)
    case neverUpdated

    init(
        background: BrewSession.BackgroundState, command: String?, isUpdating: Bool, updateDate: HomebrewUpdateDate,
        failure: BrewCheckFailure?, now: Date
    ) {
        if background == .stopping {
            self = .stoppingCheck
        } else if let command {
            self = .command(command)
        } else if isUpdating {
            self = .updating
        } else if background == .checking {
            self = .checking
        } else if updateDate == .notRead {
            self = .notRead
        } else if let failure, !failure.isRepaired(by: updateDate.date, now: now) {
            self = .failed(failure, lastSuccess: updateDate.date)
        } else if let date = updateDate.date {
            self = .upToDate(date)
        } else {
            self = .neverUpdated
        }
    }
}

extension HomebrewModule {
    var line: HomebrewLine {
        HomebrewLine(
            background: session.backgroundState, command: session.runningCommand, isUpdating: isUpdatingHomebrew,
            updateDate: updateDate, failure: checkRecord.lastFailure, now: .now)
    }
}

struct HomebrewActivity: View {
    let model: HomebrewModule
    var showsDetails = false

    var body: some View {
        switch model.line {
        case .stoppingCheck:
            progress(Text("Stopping the check…"))
        case .command(let command):
            progress(Text(verbatim: command).monospaced().lineLimit(1).truncationMode(.middle))
        case .updating:
            progress(Text("Updating Homebrew…"))
        case .checking:
            progress(Text("Checking for updates…"))
        case .notRead:
            // Keeps the height of the line.
            Text(verbatim: " ").accessibilityHidden(true)
        case .failed(let failure, let lastSuccess):
            VStack(alignment: .leading, spacing: 1) {
                freshness(lastSuccess)
                if showsDetails {
                    UpdateFailedLine(failure: failure)
                } else {
                    UpdateFailedText(failure: failure)
                }
            }
        case .upToDate(let date):
            freshness(date)
        case .neverUpdated:
            freshness(nil)
        }
    }

    private func progress(_ text: some View) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            text
        }
    }

    @ViewBuilder private func freshness(_ date: Date?) -> some View {
        if let date {
            Text("Up to date as of \(date, style: .relative) ago")
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Never updated")
        }
    }
}

private struct UpdateFailedText: View {
    let failure: BrewCheckFailure

    var body: some View {
        Text("Update failed \(failure.date, style: .relative) ago")
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct UpdateFailedLine: View {
    let failure: BrewCheckFailure

    @State private var showsDetails = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
        .popover(isPresented: $showsDetails, arrowEdge: .bottom) { UpdateFailureDetails(failure: failure) }
    }

    @ViewBuilder private var content: some View {
        UpdateFailedText(failure: failure)
        Button("Details…") { showsDetails = true }
            .controlSize(.small)
            .fixedSize()
    }
}

private struct UpdateFailureDetails: View {
    let failure: BrewCheckFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                UpdateFailedText(failure: failure).fontWeight(.semibold)
                Text(reason)
            }
            if !failure.lastLines.isEmpty {
                ScrollView {
                    Text(verbatim: failure.lastLines.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: 220)
                // brew speaks English, from left to right.
                .environment(\.layoutDirection, .leftToRight)
            }
            if failure.reason == .offline {
                Text("Works in Terminal? Add https_proxy to ~/.homebrew/brew.env.")
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
        // Not the gray and the size of the line it opens from.
        .font(.body)
        .foregroundStyle(Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 280, idealWidth: 420, maxWidth: 420, alignment: .leading)
        .padding(16)
    }

    private var reason: LocalizedStringResource {
        switch failure.reason {
        case .offline: "No connection"
        case .busyElsewhere: "Homebrew is busy"
        case .notWritable: "Homebrew's folder is not writable"
        case .shallowClone: "Homebrew's copy is incomplete (shallow clone)"
        case .timedOut: "Took too long"
        case .other: "Other error"
        }
    }
}
