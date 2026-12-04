import Foundation
import Testing
@testable import PulseCore

struct ToolchainTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pulsebar-toolchain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func make(_ root: URL, _ path: String, directory: Bool = false, executable: Bool = false) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if directory {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return
        }
        FileManager.default.createFile(atPath: url.path, contents: Data("#!/bin/sh\n".utf8))
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    private func detect(_ home: URL, applications: URL? = nil, searchPath: String = "") -> Toolchain {
        Toolchain.detect(home: home, applications: applications ?? home.appendingPathComponent("Applications"),
                         searchPath: searchPath)
    }

    @Test func aMachineWithNothingInstalledKeepsNoCardAndNoSource() {
        let empty = Toolchain()
        #expect(empty.quotaSourceIDs == [])
        #expect(empty.conversationApps == [])
        #expect(empty.timing == .none)
        #expect(empty.detectedNames == [])
    }

    @Test func eachToolIsRecognisedByWhatItLeavesOnDisk() throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(detect(home) == Toolchain())

        try make(home, ".claude", directory: true)
        try make(home, ".codex", directory: true)
        try make(home, ".dsh", directory: true)
        try make(home, ".cc-switch/cc-switch.db")
        let withoutAntigravity = detect(home)
        #expect(withoutAntigravity == Toolchain(claudeCode: true, codex: true, dsh: true, ccSwitch: true))
        #expect(withoutAntigravity.quotaSourceIDs == ["codex", "deepseek", "gateway"])
        #expect(withoutAntigravity.conversationApps == [.claudeCode, .codex, .dsh])
        #expect(withoutAntigravity.timing == .gateway)

        try make(home, ".gemini/antigravity", directory: true)
        let all = detect(home)
        #expect(all == Toolchain(claudeCode: true, codex: true, antigravity: true, dsh: true, ccSwitch: true))
        #expect(all.quotaSourceIDs == ["antigravity", "codex", "deepseek", "gateway"])
        #expect(all.detectedNames == ["Claude Code", "Codex", "Antigravity", "dsh", "cc-switch"])
    }

    @Test func antigravityIsAlsoFoundByItsApplicationOrItsCommand() throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        try make(home, "Applications/Antigravity.app", directory: true)
        #expect(detect(home).antigravity)

        let other = try scratch()
        defer { try? FileManager.default.removeItem(at: other) }
        try make(other, "bin/agy", executable: true)
        let apps = other.appendingPathComponent("Applications")
        #expect(Toolchain.detect(home: other, applications: apps, searchPath: other.appendingPathComponent("bin").path).antigravity)
        // A copy of agy installed for every user is found wherever the home folder points.
        if Executable.find("agy", home: other, searchPath: "") == nil {
            #expect(!Toolchain.detect(home: other, applications: apps, searchPath: "").antigravity)
        }
    }

    @Test func withoutCcSwitchOnlyTheToolsThatTimeThemselvesFeedThePace() {
        let local = Toolchain(claudeCode: true, antigravity: true, dsh: true)
        #expect(local.timing == .local([.antigravity, .dsh]))
        #expect(local.quotaSourceIDs == ["antigravity"])
        let codexOnly = Toolchain(claudeCode: true, codex: true)
        #expect(codexOnly.timing == .local([.codex]))
        #expect(codexOnly.quotaSourceIDs == ["codex"])
        #expect(Toolchain(claudeCode: true).timing == .none)
    }

    @Test func aCommandIsLookedUpInTheUsualPlacesBeforeTheSearchPath() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        try make(home, ".local/bin/agy", executable: true)
        #expect(Executable.find("agy", home: home) == home.appendingPathComponent(".local/bin/agy").path)
        #expect(Executable.find("missing", home: home, searchPath: root.path) == nil)
        let fakeHome = root.appendingPathComponent("none")
        try make(fakeHome, "bin/tool", executable: true)
        #expect(Executable.find("tool", home: fakeHome, searchPath: fakeHome.appendingPathComponent("bin").path)
            == fakeHome.appendingPathComponent("bin/tool").path)
    }
}
