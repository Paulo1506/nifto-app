// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import NiftoCore
import Testing

@Suite("RestoreMemory")
struct RestoreMemoryTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private static let user = CGRect(x: 100, y: 100, width: 300, height: 200)
    private static let left = CGRect(x: 0, y: 0, width: 500, height: 800)
    private static let right = CGRect(x: 500, y: 0, width: 500, height: 800)
    private static let moved = CGRect(x: 40, y: 60, width: 300, height: 200)

    private static func kept(_ frame: CGRect, on screen: CGRect = screen) -> RestoreMemory.Kept {
        RestoreMemory.Kept(frame: frame, screen: screen)
    }

    @Test func keepsFrameBeforeFirstMove() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.left)
        memory.placed(1, from: Self.left, keeping: Self.kept(Self.left), to: Self.right)
        #expect(memory.kept(for: 1)?.frame == Self.user)
    }

    @Test func userMoveReplacesKeptFrame() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.left)
        memory.placed(1, from: Self.moved, keeping: Self.kept(Self.moved), to: Self.right)
        #expect(memory.kept(for: 1)?.frame == Self.moved)
    }

    @Test func nothingMovedNothingKept() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.left, keeping: Self.kept(Self.left), to: Self.left)
        #expect(memory.kept(for: 1) == nil)
    }

    @Test func halfwayKeepsTheUsersFrame() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: nil)
        memory.placed(1, from: Self.moved, keeping: Self.kept(Self.moved), to: Self.right)
        #expect(memory.kept(for: 1)?.frame == Self.user)
    }

    @Test func theScreenIsKeptWithItsFrame() {
        let other = CGRect(x: 1000, y: 0, width: 2000, height: 1600)
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.left)
        memory.placed(1, from: Self.left, keeping: Self.kept(Self.left, on: other), to: Self.right)
        #expect(memory.kept(for: 1)?.screen == Self.screen)
        memory.placed(1, from: Self.moved, keeping: Self.kept(Self.moved, on: other), to: Self.left)
        #expect(memory.kept(for: 1)?.screen == other)
    }

    @Test(arguments: [left, nil])
    func aFailedRestoreKeepsTheUsersFrame(_ end: CGRect?) {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.right)
        memory.restoreFailed(1, from: Self.right, to: end)
        memory.placed(1, from: Self.left, keeping: Self.kept(Self.left), to: Self.right)
        #expect(memory.kept(for: 1)?.frame == Self.user)
    }

    @Test func aRestoreThatMovesNothingKeepsTheMoveByHand() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.right)
        memory.restoreFailed(1, from: Self.moved, to: Self.moved)
        memory.placed(1, from: Self.moved, keeping: Self.kept(Self.moved), to: Self.left)
        #expect(memory.kept(for: 1)?.frame == Self.moved)
    }

    @Test func perWindow() {
        var memory = RestoreMemory()
        memory.placed(1, from: Self.user, keeping: Self.kept(Self.user), to: Self.left)
        memory.placed(2, from: Self.moved, keeping: Self.kept(Self.moved), to: Self.left)
        memory.forget(1)
        #expect(memory.kept(for: 1) == nil)
        #expect(memory.kept(for: 2)?.frame == Self.moved)
    }
}
