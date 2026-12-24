// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// When brew last had a fresh catalogue of packages.
public enum BrewFreshness {

    /// The date of brew's catalogue, `<cacheFolder>/api/**/*.jws.json`: `brew update` touches it only once it is
    /// downloaded, or the server says it has not changed (`cmd/update.sh:522-524`, Homebrew 7.0.22).
    ///
    /// Without a catalogue, the date of its `.payload`, which stays when brew deletes a catalogue it cannot read. Only
    /// then: brew also writes the payload when it reads a catalogue touched since (`api/fetch.rb:127-132`).
    ///
    /// Without either, the date of the first `.git/FETCH_HEAD` found in `repositories`, which moves even when the
    /// update fails (`cmd/update.sh:938`). `nil` when there is none.
    public static func lastSuccessfulUpdate(cacheFolder: URL?, repositories: [URL]) -> Date? {
        let apiFiles = cacheFolder.map { files(in: $0.appending(path: "api")) } ?? []
        return newestDate(of: apiFiles, endingWith: ".jws.json")
            ?? newestDate(of: apiFiles, endingWith: ".jws.json.payload")
            ?? repositories.lazy.compactMap { date(of: $0.appending(path: ".git/FETCH_HEAD")) }.first
    }

    /// Every file in this folder and its subfolders; empty when it does not exist.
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
    /// Where brew keeps its downloads (`brew --cache`, 0.01 s). `nil` when brew does not give an absolute path.
    public func cacheFolder() async -> URL? {
        guard let output = try? await run(["--cache"]).standardOutput else { return nil }
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(filePath: path) : nil
    }

    /// Where Homebrew's git repository may be: the prefix on Apple Silicon, `<prefix>/Homebrew` on Intel.
    public var repositories: [URL] { [prefix, prefix.appending(path: "Homebrew")] }
}
