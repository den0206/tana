import TanaCore
import Darwin
import Foundation

nonisolated enum RealHome {
    /// The user's home directory. In the Sandbox, `NSHomeDirectory()` returns the app container,
    /// so this is used only for guidance and the open panel's initial location (design §22).
    static var url: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL.homeDirectory
    }

    /// "~/.codex" style path for display. Paths outside home are returned unchanged.
    static func abbreviate(_ url: URL) -> String {
        let path = trimmed(url)
        let home = trimmed(Self.url)
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private static func trimmed(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

nonisolated enum AgentFolders {
    static func standard(for agent: AgentID) -> URL? {
        AgentProviders.all[agent]?.defaultRootCandidates(homeDirectory: RealHome.url).first
    }

    /// Further standard folders the agent can use without them, such as Cursor's Application Support.
    static func optional(for agent: AgentID) -> [URL] {
        Array(AgentProviders.all[agent]?.defaultRootCandidates(homeDirectory: RealHome.url).dropFirst() ?? [])
    }

    static func suggested(for agent: AgentID) -> String? {
        standard(for: agent).map(RealHome.abbreviate)
    }
}
