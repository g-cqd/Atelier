import AemiJSON
public import Foundation
import TerminalKitIO

/// Why `~/.kittycode.json` could not be loaded. `load(from:)` throws neither: it logs the failure and falls back to
/// the default config.
public enum ConfigError: Error {
    case fileUnreadable(URL, any Error)
    case decodeFailed(URL, any Error)
}

public struct KittyConfig: Codable, Sendable {
    public enum KeybindingMode: String, Codable, Sendable {
        case nano
        case vim
        case kittycode
    }

    public enum TabRibbonPosition: String, Codable, Sendable {
        case top
        case hidden
    }

    public enum TabPersistence: String, Codable, Sendable {
        case pinned
        case preview
    }

    public enum WhitespaceVisibility: String, Codable, Sendable {
        case none
        case indentation
        case all
        case boundary
    }

    public enum SidebarOverflowMode: String, Codable, Sendable {
        case truncateEnd
        case marquee
    }

    public var sidebarOverflowMode: SidebarOverflowMode = .truncateEnd
    public var keybindingMode: KeybindingMode = .nano
    public var treeWidth: Int = 30
    public var useSFSymbolsInTerminal: Bool = true
    public var fileWatcherEnabled: Bool = true
    public var editor: EditorConfig = .init()
    public var theme: Theme = .init()
    public var statusBar: StatusBarConfig = .init()
    public var git: GitConfig = .init()
    public var syntax: SyntaxConfig = .init()
    public var tabRibbon: TabRibbonConfig = .init()
    public var autoSave: AutoSaveConfig = .init()
    public var activityBar: ActivityBarConfig = .init()
    public var keybindings: KeybindingsConfig = .init()
    public var whitespace: WhitespaceConfig = .init()
    public var search: SearchConfig = .init()

    public init() {}

    public init(from decoder: any Decoder) throws {
        let d = KittyConfig()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sidebarOverflowMode =
            try c.decodeIfPresent(SidebarOverflowMode.self, forKey: .sidebarOverflowMode)
            ?? d.sidebarOverflowMode
        keybindingMode =
            try c.decodeIfPresent(KeybindingMode.self, forKey: .keybindingMode) ?? d.keybindingMode
        treeWidth = try c.decodeIfPresent(Int.self, forKey: .treeWidth) ?? d.treeWidth
        useSFSymbolsInTerminal =
            try c.decodeIfPresent(Bool.self, forKey: .useSFSymbolsInTerminal)
            ?? d.useSFSymbolsInTerminal
        fileWatcherEnabled =
            try c.decodeIfPresent(Bool.self, forKey: .fileWatcherEnabled) ?? d.fileWatcherEnabled
        editor = try c.decodeIfPresent(EditorConfig.self, forKey: .editor) ?? d.editor
        theme = try c.decodeIfPresent(Theme.self, forKey: .theme) ?? d.theme
        statusBar = try c.decodeIfPresent(StatusBarConfig.self, forKey: .statusBar) ?? d.statusBar
        git = try c.decodeIfPresent(GitConfig.self, forKey: .git) ?? d.git
        syntax = try c.decodeIfPresent(SyntaxConfig.self, forKey: .syntax) ?? d.syntax
        tabRibbon = try c.decodeIfPresent(TabRibbonConfig.self, forKey: .tabRibbon) ?? d.tabRibbon
        autoSave = try c.decodeIfPresent(AutoSaveConfig.self, forKey: .autoSave) ?? d.autoSave
        activityBar =
            try c.decodeIfPresent(ActivityBarConfig.self, forKey: .activityBar) ?? d.activityBar
        keybindings =
            try c.decodeIfPresent(KeybindingsConfig.self, forKey: .keybindings) ?? d.keybindings
        whitespace =
            try c.decodeIfPresent(WhitespaceConfig.self, forKey: .whitespace) ?? d.whitespace
        search = try c.decodeIfPresent(SearchConfig.self, forKey: .search) ?? d.search
    }

    public static let configURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".kittycode.json")

    public static func load() -> KittyConfig {
        load(from: configURL)
    }

    public static func load(from url: URL) -> KittyConfig {
        do {
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                if (error as NSError).code != NSFileReadNoSuchFileError {
                    TerminalLogger.warning("config unreadable at \(url.path): \(error). using defaults")
                }
                return KittyConfig()
            }
            var decoder = AemiJSON.JSONDecoder()
            decoder.maxDecodingDepth = Self.maxJSONDepth
            decoder.options.maxDepth = Self.maxJSONDepth
            return try decoder.decode(KittyConfig.self, from: Self.utf8JSONBytes(data))
        } catch let error as DecodingError {
            TerminalLogger.warning("config decode failed at \(url.path): \(error). using defaults")
            return KittyConfig()
        } catch let error as JSONError {
            TerminalLogger.warning("config is not valid JSON at \(url.path): \(error). using defaults")
            return KittyConfig()
        } catch {
            TerminalLogger.warning("config load failed at \(url.path): \(error). using defaults")
            return KittyConfig()
        }
    }
}

extension KittyConfig {
    static let maxJSONDepth = 64

    static func utf8JSONBytes(_ data: Data) -> [UInt8] {
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]),
            let text = String(data: data, encoding: .utf16)
        {
            return Array(text.utf8)
        }
        let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
        return data.starts(with: byteOrderMark) ? Array(data.dropFirst(byteOrderMark.count)) : Array(data)
    }

    static let intervalRange: ClosedRange<TimeInterval> = 1 ... 3_600

    static func boundedInterval(_ interval: TimeInterval, fallback: TimeInterval) -> TimeInterval {
        guard interval.isFinite else { return fallback }
        return min(max(interval, intervalRange.lowerBound), intervalRange.upperBound)
    }
}
