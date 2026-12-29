// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

extension BrewClient {

    public func readBrewfile(_ data: Data, host: BrewfileHost = .current) async throws -> BrewfileDocument {
        try BrewfileParser.check(data)
        let config = try await read(["config"]).standardOutput
        guard let ruby = BrewParser.homebrewRuby(fromConfig: config) else { throw BrewfileReadError.noHomebrewRuby }
        return try await BrewfileReader(ruby: ruby).read(data, host: host)
    }
}

extension BrewParser {

    static func homebrewRuby(fromConfig text: String) -> URL? {
        guard let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("Homebrew Ruby: ") }),
            let arrow = line.firstRange(of: " => ")
        else { return nil }
        return URL(filePath: String(line[arrow.upperBound...]))
    }
}

struct BrewfileReader {
    let ruby: URL

    func read(_ data: Data, host: BrewfileHost) async throws -> BrewfileDocument {
        guard FileManager.default.isExecutableFile(atPath: ruby.path) else { throw BrewfileReadError.noHomebrewRuby }

        // Ruby takes a path: a copy only the user can read, so that it reads these bytes even if the file changes.
        let folder = FileManager.default.temporaryDirectory.appending(path: "nifto-brewfile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appending(path: "Brewfile")
        guard FileManager.default.createFile(atPath: copy.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }

        // No variable at all, or `RUBYOPT` and `RUBYLIB` could load other code.
        let result = try await CommandRunner.run(
            executable: ruby,
            arguments: ["--disable=gems,rubyopt", "-e", BrewfileScript.source, copy.path],
            environment: [:])
        guard result.succeeded,
            let syntax = try? JSONDecoder().decode(BrewfileSyntax.self, from: Data(result.standardOutput.utf8))
        else { throw BrewfileReadError.noHomebrewRuby }
        return try BrewfileParser.document(from: syntax, of: data, host: host)
    }
}
