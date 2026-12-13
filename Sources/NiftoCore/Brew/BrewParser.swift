// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Turns brew command output into models. Pure functions, no process calls. The JSON outputs
/// are read in `BrewJSON.swift`.
public enum BrewParser {

    /// The text trimmed, or `nil` when nothing is left.
    static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    // MARK: Text outputs

    /// Parses a list of names, one per line (`brew search`, `brew list -1`, `brew uses`).
    public static func names(from text: String) -> [String] {
        resultLines(text)
    }

    /// Parses `brew search --desc`: "name: description" per line, a cask's app names in
    /// parentheses before its description. Keeps the names only; a line that does not start with
    /// a valid package name is left out.
    public static func descriptionSearchNames(from text: String) -> [String] {
        resultLines(text).compactMap { line in
            guard let colon = line.range(of: ": ") else { return nil }
            let name = String(line[..<colon.lowerBound])
            return BrewValidation.isValidPackageName(name) ? name : nil
        }
    }

    /// The lines of a list brew prints, without blank lines, "==>" headers and messages.
    private static func resultLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("==>") && !$0.hasPrefix("Warning:") && !$0.hasPrefix("Error:") }
    }

    /// brew's reason for refusing a command, from its error output: the "Error: " lines and
    /// what follows them (brew often adds the command that fixes it), without the prefix.
    /// `nil` when there is no "Error:" line.
    public static func errorReason(from text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let first = lines.firstIndex(where: { $0.hasPrefix("Error: ") }) else { return nil }
        let reason = lines[first...]
            .map { $0.hasPrefix("Error: ") ? String($0.dropFirst("Error: ".count)) : $0 }
            .joined(separator: "\n")
        return nonEmpty(reason)
    }

    /// Parses `brew cleanup --dry-run`: one "Would remove: <path> (<files>, <size>)" line per
    /// item, then "would free approximately <size> of disk space".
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

    /// "<path> (12 files, 96MB)" or "<path> (96MB)": the size is the last part in brackets.
    /// The path itself may hold spaces or brackets, so the last " (" splits them.
    private static func cleanupItem(_ text: Substring) -> BrewCleanupItem {
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards) else {
            return BrewCleanupItem(path: String(text), size: nil)
        }
        let details = text[open.upperBound..<text.index(before: text.endIndex)]
        let size = details.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return BrewCleanupItem(path: String(text[..<open.lowerBound]), size: size)
    }

    /// Parses `brew autoremove --dry-run`: the names listed after the
    /// "Would autoremove N unneeded formulae:" header.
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

    /// Reads `brew analytics state` ("InfluxDB analytics are enabled.") and `brew config`, which
    /// lists `HOMEBREW_NO_ANALYTICS: set` when the variable is set (brew.env files included).
    /// Plain text, no JSON: `nil` when the state is not one of the two sentences brew prints.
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
        // With the variable set, brew always says "disabled" (`Utils::Analytics.disabled?`).
        let keptOff = config.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("HOMEBREW_NO_ANALYTICS:") }
        return keptOff ? .keptOffByVariable : state
    }

}
