// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewParser {

    static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    // MARK: Text outputs

    public static func names(from text: String) -> [String] {
        resultLines(text)
    }

    public static func descriptionSearchNames(from text: String) -> [String] {
        resultLines(text).compactMap { line in
            guard let colon = line.range(of: ": ") else { return nil }
            let name = String(line[..<colon.lowerBound])
            return BrewValidation.isValidPackageName(name) ? name : nil
        }
    }

    private static func resultLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("==>") && !$0.hasPrefix("Warning:") && !$0.hasPrefix("Error:") }
    }

    public static func errorReason(from text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let first = lines.firstIndex(where: { $0.hasPrefix("Error: ") }) else { return nil }
        let reason = lines[first...]
            .map { $0.hasPrefix("Error: ") ? String($0.dropFirst("Error: ".count)) : $0 }
            .joined(separator: "\n")
        return nonEmpty(reason)
    }

    static func unknownPackage(_ kind: BrewPackageKind, from errorOutput: String) -> String? {
        let (start, end) =
            switch kind {
            case .formula: ("No available formula with the name \"", "\"")
            case .cask: ("Cask '", "' is unavailable")
            }
        guard let reason = errorReason(from: errorOutput), reason.hasPrefix(start) else { return nil }
        let rest = reason.dropFirst(start.count)
        guard let nameEnd = rest.range(of: end)?.lowerBound else { return nil }
        let name = String(rest[..<nameEnd])
        return BrewValidation.isValidPackageName(name) ? name : nil
    }

    public static func cleanupPreview(from text: String) -> BrewCleanupPreview {
        var items: [BrewCleanupItem] = []
        var freed: String?
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("Would remove: ") {
                items.append(cleanupItem(line.dropFirst("Would remove: ".count)))
            } else if let range = line.range(of: "would free approximately ") {
                let rest = line[range.upperBound...]
                if let end = rest.range(of: " of disk space") {
                    freed = String(rest[..<end.lowerBound])
                }
            }
        }
        return BrewCleanupPreview(items: items, freedSpace: freed)
    }

    private static func cleanupItem(_ text: Substring) -> BrewCleanupItem {
        // The last " (": the path itself may hold spaces or brackets.
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards) else {
            return BrewCleanupItem(path: String(text), size: nil)
        }
        let details = text[open.upperBound..<text.index(before: text.endIndex)]
        let size = details.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return BrewCleanupItem(path: String(text[..<open.lowerBound]), size: size)
    }

    public static func autoremovePreview(from text: String) -> [String] {
        var names: [String] = []
        var inList = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("==>") {
                inList = line.contains("Would autoremove")
                continue
            }
            if inList, !line.isEmpty {
                names.append(line)
            }
        }
        return names
    }

    // MARK: Analytics

    public static func analytics(state: String, config: String) -> BrewAnalytics? {
        let lines = state.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let state: BrewAnalytics
        if lines.contains(where: { $0.hasSuffix("analytics are enabled.") }) {
            state = .on
        } else if lines.contains(where: { $0.hasSuffix("analytics are disabled.") }) {
            state = .off
        } else {
            return nil
        }
        let keptOff = config.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("HOMEBREW_NO_ANALYTICS:") }
        return keptOff ? .keptOffByVariable : state
    }

}
