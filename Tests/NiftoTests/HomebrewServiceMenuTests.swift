// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

@testable import Nifto

@MainActor
@Suite("Homebrew service menu")
struct HomebrewServiceMenuTests {
    private static func row(_ name: String, _ service: BrewService?) -> HomebrewRow {
        let package = BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
        return HomebrewRow(
            package: package, state: .installed, version: "1", newVersion: nil, skippedVersion: nil,
            service: service)
    }

    @Test func theContextMenuNamesTheServiceOrCountsThem() throws {
        let logFile = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString)")
        try "".write(to: logFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: logFile) }
        let stopped = BrewService(name: "colima", status: .stopped, isLoaded: false, isRegistered: false)
        let running = BrewService(
            name: "redis", status: .running(pid: 1), isLoaded: true, isRegistered: false, logPath: logFile.path)
        let root = BrewService(name: "nginx", status: .administrator, isLoaded: true, isRegistered: true)

        let one = ServiceMenuChoices(rows: [Self.row("colima", stopped)])
        #expect(one.startTitle == "Start Service")
        #expect(one.toStart.map(\.name) == ["colima"] && one.toStop.isEmpty && one.toRestart == nil)
        #expect(!one.isEmpty)
        let alone = ServiceMenuChoices(rows: [Self.row("redis", running)])
        #expect(alone.stopTitle == "Stop Service" && alone.toRestart?.name == "redis" && alone.log?.name == "redis")
        let withOthers = ServiceMenuChoices(rows: [Self.row("wget", nil), Self.row("redis", running)])
        #expect(withOthers.stopTitle == "Stop 1 Service")
        #expect(withOthers.toRestart == nil && withOthers.log == nil)

        let other = BrewService(name: "deno", status: .stopped, isLoaded: false, isRegistered: false)
        let several = ServiceMenuChoices(rows: [
            Self.row("redis", running), Self.row("colima", stopped), Self.row("deno", other), Self.row("wget", nil),
        ])
        #expect(several.startTitle == "Start 2 Services")
        #expect(several.stopTitle == "Stop 1 Service")
        #expect(several.toRestart == nil)

        #expect(ServiceMenuChoices(rows: [Self.row("wget", nil)]).isEmpty)
        #expect(ServiceMenuChoices(rows: [Self.row("nginx", root)]).isEmpty)
    }
}
