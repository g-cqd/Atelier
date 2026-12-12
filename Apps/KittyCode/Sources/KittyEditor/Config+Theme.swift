public import TerminalKitCodecs

extension KittyConfig {
    public struct Theme: Codable, Sendable {
        // GitHub Dark (foreground-focused) defaults.
        public var treePanelForeground = ColorRGB(r: 0xc9, g: 0xd1, b: 0xd9)
        public var treeSelectedForeground = ColorRGB(r: 0x58, g: 0xa6, b: 0xff)
        public var treeDirectoryForeground = ColorRGB(r: 0x7e, g: 0xe7, b: 0x87)
        public var editorForeground = ColorRGB(r: 0xc9, g: 0xd1, b: 0xd9)
        public var lineNumberForeground = ColorRGB(r: 0x8b, g: 0x94, b: 0x9e)
        public var statusBarForeground = ColorRGB(r: 0x79, g: 0xc0, b: 0xff)
        public var titleBarForeground = ColorRGB(r: 0xf0, g: 0xf6, b: 0xfc)
        public var separatorForeground = ColorRGB(r: 0x30, g: 0x36, b: 0x3d)

        public var keywordForeground = ColorRGB(r: 0xff, g: 0x7b, b: 0x72)
        public var typeForeground = ColorRGB(r: 0x79, g: 0xc0, b: 0xff)
        public var commentForeground = ColorRGB(r: 0x8b, g: 0x94, b: 0x9e)
        public var stringForeground = ColorRGB(r: 0xa5, g: 0xd6, b: 0xff)
        public var numberForeground = ColorRGB(r: 0x79, g: 0xc0, b: 0xff)
        public var attributeForeground = ColorRGB(r: 0xd2, g: 0xa8, b: 0xff)

        public var gitModifiedForeground = ColorRGB(r: 0xe3, g: 0xb3, b: 0x41)
        public var gitAddedForeground = ColorRGB(r: 0x3f, g: 0xb9, b: 0x50)
        public var gitUntrackedForeground = ColorRGB(r: 0x8b, g: 0x94, b: 0x9e)
        public var gitDeletedForeground = ColorRGB(r: 0xf8, g: 0x51, b: 0x49)
        public var gitConflictedForeground = ColorRGB(r: 0xff, g: 0x7b, b: 0x72)

        public var tabActiveBackground: ColorRGB?
        public var tabActiveForeground: ColorRGB?
        public var tabInactiveBackground: ColorRGB?
        public var tabInactiveForeground: ColorRGB?
        public var tabDirtyIndicator: ColorRGB?

        public var activityBarBackground: ColorRGB?
        public var activityBarForeground: ColorRGB?
        public var activityBarActiveForeground: ColorRGB?

        public var openFilesForeground: ColorRGB?
        public var openFilesSelectedForeground: ColorRGB?

        public var cursorLineBackground: ColorRGB?
        public var cursorLineForeground: ColorRGB?

        public var selectionBackground: ColorRGB?
        public var selectionForeground: ColorRGB?

        public var whitespaceIndentationForeground: ColorRGB?
        public var whitespaceSpaceForeground: ColorRGB?
        public var whitespaceLineBreakForeground: ColorRGB?
        public var whitespaceUnexpectedForeground: ColorRGB?

        public var searchMatchForeground: ColorRGB?
        public var searchMatchBackground: ColorRGB?
        public var activeSearchMatchForeground: ColorRGB?
        public var activeSearchMatchBackground: ColorRGB?

        public var commandFeedbackForeground: ColorRGB?
        public var commandFeedbackBackground: ColorRGB?

        public var gitModifiedLineBackground: ColorOverlayConfig?
        public var gitModifiedLineForeground: ColorOverlayConfig?
        public var gitAddedLineBackground: ColorOverlayConfig?
        public var gitAddedLineForeground: ColorOverlayConfig?
        public var gitUntrackedLineBackground: ColorOverlayConfig?
        public var gitUntrackedLineForeground: ColorOverlayConfig?
        public var gitDeletedLineBackground: ColorOverlayConfig?
        public var gitDeletedLineForeground: ColorOverlayConfig?
        public var gitConflictedLineBackground: ColorOverlayConfig?
        public var gitConflictedLineForeground: ColorOverlayConfig?

        private enum CodingKeys: String, CodingKey {
            case treePanelForeground, treeSelectedForeground, treeDirectoryForeground
            case editorForeground, lineNumberForeground, statusBarForeground
            case titleBarForeground, separatorForeground
            case keywordForeground, typeForeground, commentForeground
            case stringForeground, numberForeground, attributeForeground
            case gitModifiedForeground, gitAddedForeground, gitUntrackedForeground
            case gitDeletedForeground, gitConflictedForeground
            case tabActiveBackground, tabActiveForeground, tabInactiveBackground
            case tabInactiveForeground, tabDirtyIndicator
            case activityBarBackground, activityBarForeground, activityBarActiveForeground
            case openFilesForeground, openFilesSelectedForeground
            case cursorLineBackground, cursorLineForeground
            case selectionBackground, selectionForeground
            case whitespaceIndentationForeground, whitespaceSpaceForeground
            case whitespaceLineBreakForeground, whitespaceUnexpectedForeground
            case searchMatchForeground, searchMatchBackground
            case activeSearchMatchForeground, activeSearchMatchBackground
            case commandFeedbackForeground, commandFeedbackBackground
            case gitModifiedLineBackground, gitModifiedLineForeground
            case gitAddedLineBackground, gitAddedLineForeground
            case gitUntrackedLineBackground, gitUntrackedLineForeground
            case gitDeletedLineBackground, gitDeletedLineForeground
            case gitConflictedLineBackground, gitConflictedLineForeground
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let defaults = Theme()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            try decodeForegroundDefaults(from: container, defaults: defaults)
            try decodeChromeColors(from: container)
            try decodeGitLineOverlays(from: container)
        }

        private mutating func decodeForegroundDefaults(
            from c: KeyedDecodingContainer<CodingKeys>,
            defaults d: Theme
        ) throws {
            treePanelForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .treePanelForeground) ?? d.treePanelForeground
            treeSelectedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .treeSelectedForeground) ?? d.treeSelectedForeground
            treeDirectoryForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .treeDirectoryForeground) ?? d.treeDirectoryForeground
            editorForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .editorForeground) ?? d.editorForeground
            lineNumberForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .lineNumberForeground) ?? d.lineNumberForeground
            statusBarForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .statusBarForeground) ?? d.statusBarForeground
            titleBarForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .titleBarForeground) ?? d.titleBarForeground
            separatorForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .separatorForeground) ?? d.separatorForeground
            keywordForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .keywordForeground) ?? d.keywordForeground
            typeForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .typeForeground) ?? d.typeForeground
            commentForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .commentForeground) ?? d.commentForeground
            stringForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .stringForeground) ?? d.stringForeground
            numberForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .numberForeground) ?? d.numberForeground
            attributeForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .attributeForeground) ?? d.attributeForeground
            gitModifiedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .gitModifiedForeground) ?? d.gitModifiedForeground
            gitAddedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .gitAddedForeground) ?? d.gitAddedForeground
            gitUntrackedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .gitUntrackedForeground) ?? d.gitUntrackedForeground
            gitDeletedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .gitDeletedForeground) ?? d.gitDeletedForeground
            gitConflictedForeground =
                try c.decodeIfPresent(ColorRGB.self, forKey: .gitConflictedForeground) ?? d.gitConflictedForeground
        }

        private mutating func decodeChromeColors(from c: KeyedDecodingContainer<CodingKeys>) throws {
            tabActiveBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .tabActiveBackground)
            tabActiveForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .tabActiveForeground)
            tabInactiveBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .tabInactiveBackground)
            tabInactiveForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .tabInactiveForeground)
            tabDirtyIndicator = try c.decodeIfPresent(ColorRGB.self, forKey: .tabDirtyIndicator)
            activityBarBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .activityBarBackground)
            activityBarForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .activityBarForeground)
            activityBarActiveForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .activityBarActiveForeground)
            openFilesForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .openFilesForeground)
            openFilesSelectedForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .openFilesSelectedForeground)
            cursorLineBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .cursorLineBackground)
            cursorLineForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .cursorLineForeground)
            selectionBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .selectionBackground)
            selectionForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .selectionForeground)
            whitespaceIndentationForeground = try c.decodeIfPresent(
                ColorRGB.self,
                forKey: .whitespaceIndentationForeground
            )
            whitespaceSpaceForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .whitespaceSpaceForeground)
            whitespaceLineBreakForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .whitespaceLineBreakForeground)
            whitespaceUnexpectedForeground = try c.decodeIfPresent(
                ColorRGB.self,
                forKey: .whitespaceUnexpectedForeground
            )
            searchMatchForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .searchMatchForeground)
            searchMatchBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .searchMatchBackground)
            activeSearchMatchForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .activeSearchMatchForeground)
            activeSearchMatchBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .activeSearchMatchBackground)
            commandFeedbackForeground = try c.decodeIfPresent(ColorRGB.self, forKey: .commandFeedbackForeground)
            commandFeedbackBackground = try c.decodeIfPresent(ColorRGB.self, forKey: .commandFeedbackBackground)
        }

        private mutating func decodeGitLineOverlays(from c: KeyedDecodingContainer<CodingKeys>) throws {
            gitModifiedLineBackground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitModifiedLineBackground
            )
            gitModifiedLineForeground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitModifiedLineForeground
            )
            gitAddedLineBackground = try c.decodeIfPresent(ColorOverlayConfig.self, forKey: .gitAddedLineBackground)
            gitAddedLineForeground = try c.decodeIfPresent(ColorOverlayConfig.self, forKey: .gitAddedLineForeground)
            gitUntrackedLineBackground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitUntrackedLineBackground
            )
            gitUntrackedLineForeground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitUntrackedLineForeground
            )
            gitDeletedLineBackground = try c.decodeIfPresent(ColorOverlayConfig.self, forKey: .gitDeletedLineBackground)
            gitDeletedLineForeground = try c.decodeIfPresent(ColorOverlayConfig.self, forKey: .gitDeletedLineForeground)
            gitConflictedLineBackground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitConflictedLineBackground
            )
            gitConflictedLineForeground = try c.decodeIfPresent(
                ColorOverlayConfig.self,
                forKey: .gitConflictedLineForeground
            )
        }

        public func resolvedStyle(_ color: ColorRGB?, bold: Bool = false) -> Style? {
            guard let color else { return nil }
            return Style(fg: color.color, bold: bold)
        }
    }
}
