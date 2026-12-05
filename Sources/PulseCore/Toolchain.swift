import Foundation

/// The tools installed on this Mac whose records PulseBar can read. Each one is recognised by what
/// it leaves on disk, so nothing has to be configured by hand.
public struct Toolchain: Sendable, Equatable, Codable {
    public var claudeCode: Bool
    public var codex: Bool
    public var antigravity: Bool
    public var dsh: Bool
    public var ccSwitch: Bool

    public init(claudeCode: Bool = false, codex: Bool = false, antigravity: Bool = false,
                dsh: Bool = false, ccSwitch: Bool = false) {
        self.claudeCode = claudeCode
        self.codex = codex
        self.antigravity = antigravity
        self.dsh = dsh
        self.ccSwitch = ccSwitch
    }

    public static let complete = Toolchain(claudeCode: true, codex: true, antigravity: true, dsh: true, ccSwitch: true)

    /// Where the timing of recent requests can be read.
    public enum Timing: Sendable, Equatable, Codable {
        /// cc-switch timed every request it forwarded.
        case gateway
        /// Only these applications keep a timing of their own requests.
        case local([ConversationApp])
        case none
    }

    /// The quota cards worth showing, in display order. A card needs the tool that provides it, and
    /// the two cc-switch cards have no other source.
    public var quotaSourceIDs: [String] {
        var ids: [String] = []
        if antigravity { ids.append("antigravity") }
        if codex { ids.append("codex") }
        if ccSwitch { ids += ["deepseek", "gateway"] }
        return ids
    }

    /// The applications whose own conversation records can be counted.
    public var conversationApps: [ConversationApp] {
        var apps: [ConversationApp] = []
        if claudeCode { apps.append(.claudeCode) }
        if codex { apps.append(.codex) }
        if antigravity { apps.append(.antigravity) }
        if dsh { apps.append(.dsh) }
        return apps
    }

    public var timing: Timing {
        if ccSwitch { return .gateway }
        var apps: [ConversationApp] = []
        if antigravity { apps.append(.antigravity) }
        if dsh { apps.append(.dsh) }
        // Codex times each turn up to its first token, but not the decoding that follows.
        if codex { apps.append(.codex) }
        return apps.isEmpty ? .none : .local(apps)
    }

    /// Every tool in the order the page names them.
    public static let names = ["Claude Code", "Codex", "Antigravity", "dsh", "cc-switch"]

    /// The names to show for what was found, in a fixed order.
    public var detectedNames: [String] {
        var names: [String] = []
        if claudeCode { names.append("Claude Code") }
        if codex { names.append("Codex") }
        if antigravity { names.append("Antigravity") }
        if dsh { names.append("dsh") }
        if ccSwitch { names.append("cc-switch") }
        return names
    }

    public var missingNames: [String] { Self.names.filter { !detectedNames.contains($0) } }

    /// One line that says where the response speed will be read from.
    public var timingNote: String {
        switch timing {
        case .gateway: return "cc-switch 转发的请求计时"
        case .local(let apps): return apps.map(\.title).joined(separator: "、") + " 的本地记录"
        case .none: return "没有请求计时，只统计输出速度"
        }
    }

    /// The same choice in the form the pace figures carry.
    public var timingSource: ConversationTimingSource {
        switch timing {
        case .gateway: return .gateway
        case .local(let apps): return .local(apps)
        case .none: return .local([])
        }
    }
}

public extension Toolchain {
    /// `ignoringGateway` stands for a Mac without cc-switch even where it is installed, which is
    /// how a run reads the other tools' own records.
    static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                       applications: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
                       searchPath: String = ProcessInfo.processInfo.environment["PATH"] ?? "",
                       ignoringGateway: Bool = false) -> Toolchain {
        let manager = FileManager.default
        func directory(_ path: String) -> Bool {
            var isDirectory: ObjCBool = false
            return manager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        let antigravityApp = (try? manager.contentsOfDirectory(atPath: applications.path))?
            .contains { $0 == "Antigravity.app" } ?? false
        return Toolchain(
            claudeCode: directory(home.appendingPathComponent(".claude").path),
            codex: directory(home.appendingPathComponent(".codex").path),
            antigravity: directory(home.appendingPathComponent(".gemini/antigravity").path)
                || antigravityApp || Executable.find("agy", home: home, searchPath: searchPath) != nil,
            dsh: directory(home.appendingPathComponent(".dsh").path),
            ccSwitch: !ignoringGateway
                && manager.fileExists(atPath: home.appendingPathComponent(".cc-switch/cc-switch.db").path))
    }
}

/// Locates a command-line tool the way a shell would, without running a shell.
public enum Executable {
    public static func find(_ name: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            searchPath: String = ProcessInfo.processInfo.environment["PATH"] ?? "") -> String? {
        let manager = FileManager.default
        let candidates = [home.appendingPathComponent(".local/bin/\(name)").path,
                          "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
        for path in candidates where manager.isExecutableFile(atPath: path) { return path }
        for directory in searchPath.split(separator: ":") {
            let path = String(directory) + "/" + name
            if manager.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }
}
