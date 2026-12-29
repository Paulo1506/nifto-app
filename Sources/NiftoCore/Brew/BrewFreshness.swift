// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewFreshness {

    public static func lastSuccessfulUpdate(cacheFolder: URL?, repositories: [URL]) -> Date? {
        let apiFiles = cacheFolder.map { files(in: $0.appending(path: "api")) } ?? []
        // In this order: `brew update` touches the catalogue only once it is downloaded or known unchanged, even if a
        // source fails (`cmd/update.sh:522-524`, Homebrew 7.0.22). brew also writes the payload when it only reads
        // a catalogue touched since (`api/fetch.rb:127-132`), and moves FETCH_HEAD even when the update fails
        // (`cmd/update.sh:938`).
        return newestDate(of: apiFiles, endingWith: ".jws.json")
            ?? newestDate(of: apiFiles, endingWith: ".jws.json.payload")
            ?? repositories.lazy.compactMap { date(of: $0.appending(path: ".git/FETCH_HEAD")) }.first
    }

    /// A date in the future counts as none: the Mac's clock was moved back.
    public static func hasMoved(from before: Date?, to after: Date?, now: Date) -> Bool {
        guard let after, after <= now else { return false }
        guard let before, before <= now else { return true }
        return after > before
    }

    private static func files(in folder: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        return enumerator?.compactMap { $0 as? URL } ?? []
    }

    private static func newestDate(of files: [URL], endingWith suffix: String) -> Date? {
        files.filter { $0.lastPathComponent.hasSuffix(suffix) }.compactMap(date).max()
    }

    private static func date(of file: URL) -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

extension BrewClient {
    public func cacheFolder() async -> URL? {
        guard let output = try? await read(["--cache"]).standardOutput else { return nil }
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(filePath: path) : nil
    }

    public func lastSuccessfulUpdate(settings: BrewEnvSettings?) async -> Date? {
        await lastSuccessfulUpdate(settings: settings, cacheFolder: cacheFolder())
    }

    /// nil without the folder: git's date moves even when the update fails, and must not pass for the catalogue's.
    /// `async` to leave the main thread: it goes through the folder.
    public func lastSuccessfulUpdate(settings: BrewEnvSettings?, cacheFolder: URL?) async -> Date? {
        // Without the API, `brew update` leaves the catalogue alone: its date no longer says when Homebrew was updated
        // (`cmd/update.sh:1086-1124`, Homebrew 7.0.22).
        let usesAPI = settings?.noInstallFromAPI != true
        guard !usesAPI || cacheFolder != nil else { return nil }
        return BrewFreshness.lastSuccessfulUpdate(cacheFolder: usesAPI ? cacheFolder : nil, repositories: repositories)
    }

    /// The second one is for Intel Macs.
    public var repositories: [URL] { [prefix, prefix.appending(path: "Homebrew")] }
}
