public import Foundation

extension KittyConfig {
    public struct ActivityBarConfig: Codable, Sendable {
        public var show: Bool = true
        public var position: Position = .left
        public var items: [String] = ["explorer", "openDocuments", "search"]
        public enum Position: String, Codable, Sendable { case left, right }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = ActivityBarConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            show = try c.decodeIfPresent(Bool.self, forKey: .show) ?? d.show
            position = try c.decodeIfPresent(Position.self, forKey: .position) ?? d.position
            items = try c.decodeIfPresent([String].self, forKey: .items) ?? d.items
        }
    }

    public struct KeybindingsConfig: Codable, Sendable {
        public enum ShortcutModifier: String, Codable, Sendable {
            case command
            case control
            case both
        }

        public var tabNext: String = "ctrl+pagedown"
        public var tabPrev: String = "ctrl+pageup"
        public var tabClose: String? = nil
        public var toggleSidebar: String = "ctrl+b"
        public var clipboardModifier: ShortcutModifier = .command
        public var historyModifier: ShortcutModifier = .command
        public var overrides: [String: [String]] = [:]
        public var sequenceTimeoutMilliseconds: Int = 500

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = KeybindingsConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tabNext = try c.decodeIfPresent(String.self, forKey: .tabNext) ?? d.tabNext
            tabPrev = try c.decodeIfPresent(String.self, forKey: .tabPrev) ?? d.tabPrev
            tabClose = try c.decodeIfPresent(String.self, forKey: .tabClose) ?? d.tabClose
            toggleSidebar =
                try c.decodeIfPresent(String.self, forKey: .toggleSidebar) ?? d.toggleSidebar
            clipboardModifier =
                try c.decodeIfPresent(ShortcutModifier.self, forKey: .clipboardModifier)
                ?? d.clipboardModifier
            historyModifier =
                try c.decodeIfPresent(ShortcutModifier.self, forKey: .historyModifier)
                ?? d.historyModifier
            overrides =
                try c.decodeIfPresent([String: [String]].self, forKey: .overrides) ?? d.overrides
            sequenceTimeoutMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .sequenceTimeoutMilliseconds)
                ?? d.sequenceTimeoutMilliseconds
        }
    }

    public struct EditorConfig: Codable, Sendable {
        public var highlightCurrentLine: Bool = false
        public var arrowKeysWrapAcrossLines: Bool = true
        public var wrapLines: Bool = false
        public var tabSize: Int = 4
        public var undoCoalescingEnabled: Bool = true
        public var undoCoalescingMilliseconds: Int = 400
        public var scrollLines: Int? = nil
        public var scrollHorizontalStep: Int = 4
        public var scrollMomentumBlockMilliseconds: Int = 5
        public var scrollAccelerationEnabled: Bool = true
        public var scrollAccelerationWindowMilliseconds: Int = 120
        public var scrollAccelerationStepIntervalMilliseconds: Int = 1
        public var scrollAccelerationMaxExtraLines: Int = 8
        public var keyRepeatIntervalMilliseconds: Int = 40
        public var maxUndoSteps: Int = 200
        public var maxTreeUndoSteps: Int = 50
        public var snapshotMaxFiles: Int = 500
        public var snapshotMaxBytes: Int = 10_000_000

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = EditorConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            highlightCurrentLine =
                try c.decodeIfPresent(Bool.self, forKey: .highlightCurrentLine)
                ?? d.highlightCurrentLine
            arrowKeysWrapAcrossLines =
                try c.decodeIfPresent(Bool.self, forKey: .arrowKeysWrapAcrossLines)
                ?? d.arrowKeysWrapAcrossLines
            wrapLines = try c.decodeIfPresent(Bool.self, forKey: .wrapLines) ?? d.wrapLines
            tabSize = try c.decodeIfPresent(Int.self, forKey: .tabSize) ?? d.tabSize
            undoCoalescingEnabled =
                try c.decodeIfPresent(Bool.self, forKey: .undoCoalescingEnabled)
                ?? d.undoCoalescingEnabled
            undoCoalescingMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .undoCoalescingMilliseconds)
                ?? d.undoCoalescingMilliseconds
            scrollLines = try c.decodeIfPresent(Int.self, forKey: .scrollLines)
            scrollHorizontalStep =
                try c.decodeIfPresent(Int.self, forKey: .scrollHorizontalStep)
                ?? d.scrollHorizontalStep
            scrollMomentumBlockMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .scrollMomentumBlockMilliseconds)
                ?? d.scrollMomentumBlockMilliseconds
            scrollAccelerationEnabled =
                try c.decodeIfPresent(Bool.self, forKey: .scrollAccelerationEnabled)
                ?? d.scrollAccelerationEnabled
            scrollAccelerationWindowMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .scrollAccelerationWindowMilliseconds)
                ?? d.scrollAccelerationWindowMilliseconds
            scrollAccelerationStepIntervalMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .scrollAccelerationStepIntervalMilliseconds)
                ?? d.scrollAccelerationStepIntervalMilliseconds
            scrollAccelerationMaxExtraLines =
                try c.decodeIfPresent(Int.self, forKey: .scrollAccelerationMaxExtraLines)
                ?? d.scrollAccelerationMaxExtraLines
            keyRepeatIntervalMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .keyRepeatIntervalMilliseconds)
                ?? d.keyRepeatIntervalMilliseconds
            maxUndoSteps =
                try c.decodeIfPresent(Int.self, forKey: .maxUndoSteps) ?? d.maxUndoSteps
            maxTreeUndoSteps =
                try c.decodeIfPresent(Int.self, forKey: .maxTreeUndoSteps) ?? d.maxTreeUndoSteps
            snapshotMaxFiles =
                try c.decodeIfPresent(Int.self, forKey: .snapshotMaxFiles) ?? d.snapshotMaxFiles
            snapshotMaxBytes =
                try c.decodeIfPresent(Int.self, forKey: .snapshotMaxBytes) ?? d.snapshotMaxBytes
        }
    }

    public struct StatusBarConfig: Codable, Sendable {
        public enum Item: String, Codable, Sendable {
            case path, file, status, language, size, lineEnding, git, position, visibility, undo
        }

        public var show: Bool = true
        public var leftItems: [Item] = [.path, .status]
        public var rightItems: [Item] = [.visibility, .language, .size, .lineEnding, .git, .position]
        public var showContextHints: Bool = true

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = StatusBarConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            show = try c.decodeIfPresent(Bool.self, forKey: .show) ?? d.show
            leftItems = try c.decodeIfPresent([Item].self, forKey: .leftItems) ?? d.leftItems
            rightItems = try c.decodeIfPresent([Item].self, forKey: .rightItems) ?? d.rightItems
            showContextHints =
                try c.decodeIfPresent(Bool.self, forKey: .showContextHints) ?? d.showContextHints
        }
    }

    public struct GitDecorationsConfig: Codable, Sendable {
        public var showLineChanges: Bool = true
        public var showLineBackgrounds: Bool = false
        public var showLineForegrounds: Bool = false
        public var showTabRibbonStatus: Bool = true
        public var showOpenFilesStatus: Bool = true
        public var lineChangeDebounceMilliseconds: UInt64 = 150
        public var maxLineDiffBytes: Int = 8_000_000

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = GitDecorationsConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showLineChanges =
                try c.decodeIfPresent(Bool.self, forKey: .showLineChanges) ?? d.showLineChanges
            showLineBackgrounds =
                try c.decodeIfPresent(Bool.self, forKey: .showLineBackgrounds)
                ?? d.showLineBackgrounds
            showLineForegrounds =
                try c.decodeIfPresent(Bool.self, forKey: .showLineForegrounds)
                ?? d.showLineForegrounds
            showTabRibbonStatus =
                try c.decodeIfPresent(Bool.self, forKey: .showTabRibbonStatus)
                ?? d.showTabRibbonStatus
            showOpenFilesStatus =
                try c.decodeIfPresent(Bool.self, forKey: .showOpenFilesStatus)
                ?? d.showOpenFilesStatus
            lineChangeDebounceMilliseconds =
                try c.decodeIfPresent(UInt64.self, forKey: .lineChangeDebounceMilliseconds)
                ?? d.lineChangeDebounceMilliseconds
            maxLineDiffBytes =
                try c.decodeIfPresent(Int.self, forKey: .maxLineDiffBytes) ?? d.maxLineDiffBytes
        }
    }

    public struct GitConfig: Codable, Sendable {
        static let defaultRefreshInterval: TimeInterval = 10

        public var enabled: Bool = true
        public var refreshInterval: TimeInterval = GitConfig.defaultRefreshInterval {
            didSet {
                refreshInterval = KittyConfig.boundedInterval(refreshInterval, fallback: Self.defaultRefreshInterval)
            }
        }
        public var decorations: GitDecorationsConfig = .init()

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = GitConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
            refreshInterval = KittyConfig.boundedInterval(
                try c.decodeIfPresent(TimeInterval.self, forKey: .refreshInterval) ?? d.refreshInterval,
                fallback: Self.defaultRefreshInterval
            )
            decorations =
                try c.decodeIfPresent(GitDecorationsConfig.self, forKey: .decorations)
                ?? d.decorations
        }
    }

    public struct TabRibbonConfig: Codable, Sendable {
        public var position: TabRibbonPosition = .top
        public var persistence: TabPersistence = .pinned

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = TabRibbonConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            position =
                try c.decodeIfPresent(TabRibbonPosition.self, forKey: .position) ?? d.position
            persistence =
                try c.decodeIfPresent(TabPersistence.self, forKey: .persistence) ?? d.persistence
        }
    }

    public struct SyntaxConfig: Codable, Sendable {
        public var enabled: Bool = true
        public var disabledLanguages: [String] = []
        public var xcodeTheme: String?
        public var themeFromTerminal: Bool = false

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = SyntaxConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
            disabledLanguages =
                try c.decodeIfPresent([String].self, forKey: .disabledLanguages)
                ?? d.disabledLanguages
            xcodeTheme = try c.decodeIfPresent(String.self, forKey: .xcodeTheme) ?? d.xcodeTheme
            themeFromTerminal =
                try c.decodeIfPresent(Bool.self, forKey: .themeFromTerminal) ?? d.themeFromTerminal
        }
    }

    public struct AutoSaveConfig: Codable, Sendable {
        static let defaultInterval: TimeInterval = 30

        public var enabled: Bool = false
        public var interval: TimeInterval = AutoSaveConfig.defaultInterval {
            didSet { interval = KittyConfig.boundedInterval(interval, fallback: Self.defaultInterval) }
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = AutoSaveConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
            interval = KittyConfig.boundedInterval(
                try c.decodeIfPresent(TimeInterval.self, forKey: .interval) ?? d.interval,
                fallback: Self.defaultInterval
            )
        }
    }

    public struct SearchConfig: Codable, Sendable {
        public var defaultTarget: String = "currentFile"
        public var includeHiddenByDefault: Bool = false
        public var includeGitIgnoredByDefault: Bool = false
        public var caseSensitiveByDefault: Bool = false
        public var regexByDefault: Bool = false
        public var wholeWordByDefault: Bool = false
        public var excludeGlobs: [String] = ["**/.git/**", "**/build/**", "**/.build/**"]
        public var maxResults: Int = 5000
        public var debounceMilliseconds: Int = 150

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = SearchConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            defaultTarget =
                try c.decodeIfPresent(String.self, forKey: .defaultTarget) ?? d.defaultTarget
            includeHiddenByDefault =
                try c.decodeIfPresent(Bool.self, forKey: .includeHiddenByDefault)
                ?? d.includeHiddenByDefault
            includeGitIgnoredByDefault =
                try c.decodeIfPresent(Bool.self, forKey: .includeGitIgnoredByDefault)
                ?? d.includeGitIgnoredByDefault
            caseSensitiveByDefault =
                try c.decodeIfPresent(Bool.self, forKey: .caseSensitiveByDefault)
                ?? d.caseSensitiveByDefault
            regexByDefault =
                try c.decodeIfPresent(Bool.self, forKey: .regexByDefault) ?? d.regexByDefault
            wholeWordByDefault =
                try c.decodeIfPresent(Bool.self, forKey: .wholeWordByDefault)
                ?? d.wholeWordByDefault
            excludeGlobs =
                try c.decodeIfPresent([String].self, forKey: .excludeGlobs) ?? d.excludeGlobs
            maxResults = try c.decodeIfPresent(Int.self, forKey: .maxResults) ?? d.maxResults
            debounceMilliseconds =
                try c.decodeIfPresent(Int.self, forKey: .debounceMilliseconds)
                ?? d.debounceMilliseconds
        }
    }

    public struct WhitespaceConfig: Codable, Sendable {
        public var showIndentation: Bool = false
        public var showSpaces: Bool = false
        public var showLineBreaks: Bool = false
        public var showUnexpected: Bool = true
        public var selectionWhitespace: WhitespaceVisibility = .none

        public init() {}

        public init(from decoder: any Decoder) throws {
            let d = WhitespaceConfig()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showIndentation =
                try c.decodeIfPresent(Bool.self, forKey: .showIndentation) ?? d.showIndentation
            showSpaces = try c.decodeIfPresent(Bool.self, forKey: .showSpaces) ?? d.showSpaces
            showLineBreaks =
                try c.decodeIfPresent(Bool.self, forKey: .showLineBreaks) ?? d.showLineBreaks
            showUnexpected =
                try c.decodeIfPresent(Bool.self, forKey: .showUnexpected) ?? d.showUnexpected
            selectionWhitespace =
                try c.decodeIfPresent(WhitespaceVisibility.self, forKey: .selectionWhitespace)
                ?? d.selectionWhitespace
        }
    }
}
