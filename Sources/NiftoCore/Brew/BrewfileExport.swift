// SPDX-License-Identifier: GPL-3.0-or-later

/// Prepares the text of `BrewClient.dumpBrewfile()` for a file the user may share.
public enum BrewfileExport {

    /// The text without what may be secret in the addresses of its sources (`BrewTapName.withoutCredentials(_:)`), and
    /// the names of the sources it changed, in the order of the text, each once. The rest is kept as it is.
    ///
    /// Reads the `tap` lines as brew writes them, not every form Ruby accepts.
    public static func withoutCredentials(_ text: String) -> (text: String, sources: [String]) {
        // The address ends at the quote before an option or the end of the line, not at the first quote: brew writes
        // `#{ENV.fetch("HOMEBREW_GITHUB_API_TOKEN")}` in place of that token (`bundle/tap.rb`, Homebrew 7.0.22).
        let tapLine = /^tap "(?<name>[^"]*)", "(?<address>.*?)"(?=, \w+: |$)/
            .anchorsMatchLineEndings()
        var sources: [String] = []
        let cleaned = text.replacing(tapLine) { match in
            let name = String(match.name)
            let address = String(match.address)
            let shareable = BrewTapName.withoutCredentials(address)
            if shareable != address, !sources.contains(name) { sources.append(name) }
            return "tap \"\(name)\", \"\(shareable)\""
        }
        return (cleaned, sources)
    }
}
