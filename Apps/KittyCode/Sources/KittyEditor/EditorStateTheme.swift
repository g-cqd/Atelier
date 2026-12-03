import AtelierTheme
import Foundation
import KittySyntax
import KittyWidgets
import TerminalKitCodecs

extension EditorState {
    public static func makeColorScheme(config: KittyConfig) -> ColorScheme {
        let theme = config.theme
        let cursorLineStyle =
            if config.editor.highlightCurrentLine {
                Style(
                    fg: theme.cursorLineForeground?.color ?? .default,
                    bg: (theme.cursorLineBackground ?? theme.separatorForeground).color
                )
            } else {
                Style()
            }
        return ColorScheme(
            bg: Style(),
            treeBg: Style(fg: theme.treePanelForeground.color),
            treeSelected: Style(fg: theme.treeSelectedForeground.color, bold: true),
            treeDir: Style(fg: theme.treeDirectoryForeground.color, bold: true),
            lineNumber: Style(fg: theme.lineNumberForeground.color),
            editorText: Style(fg: theme.editorForeground.color),
            editorCursorLine: cursorLineStyle,
            gitModifiedLine: theme.gitLine(.modified),
            gitAddedLine: theme.gitLine(.added),
            gitUntrackedLine: theme.gitLine(.untracked),
            gitDeletedLine: theme.gitLine(.deleted),
            gitConflictedLine: theme.gitLine(.conflicted),
            statusBar: Style(fg: theme.statusBarForeground.color),
            titleBar: Style(fg: theme.titleBarForeground.color),
            separator: Style(fg: theme.separatorForeground.color),
            syntaxKeyword: Style(fg: theme.keywordForeground.color),
            syntaxType: Style(fg: theme.typeForeground.color),
            syntaxComment: Style(fg: theme.commentForeground.color, italic: true),
            syntaxString: Style(fg: theme.stringForeground.color),
            syntaxNumber: Style(fg: theme.numberForeground.color),
            syntaxAttribute: Style(fg: theme.attributeForeground.color),
            gitModified: Style(fg: theme.gitModifiedForeground.color),
            gitAdded: Style(fg: theme.gitAddedForeground.color),
            gitUntracked: Style(fg: theme.gitUntrackedForeground.color, dim: true),
            gitDeleted: Style(fg: theme.gitDeletedForeground.color),
            gitConflicted: Style(fg: theme.gitConflictedForeground.color, bold: true),
            whitespaceIndentation: theme.whitespace(theme.whitespaceIndentationForeground),
            whitespaceSpace: theme.whitespace(theme.whitespaceSpaceForeground),
            whitespaceLineBreak: theme.whitespace(theme.whitespaceLineBreakForeground),
            whitespaceUnexpected: theme.whitespaceUnexpected,
            verticalScrollIndicator: Self.verticalScrollIndicator,
            horizontalScrollIndicator: Self.horizontalScrollIndicator,
            emptyEditorMessage: Style(fg: .rgb(r: 100, g: 100, b: 100)),
            selection: theme.selection,
            searchMatch: theme.searchMatch,
            activeSearchMatch: theme.activeSearchMatch,
            commandFeedback: theme.commandFeedback
        )
    }

    private static let scrollTrack = Style(fg: .rgb(r: 60, g: 60, b: 60), dim: true)
    private static let scrollThumb = Style(fg: .rgb(r: 140, g: 140, b: 140), dim: true)
    private static let verticalScrollIndicator = VerticalScrollIndicatorStyle(
        trackStyle: scrollTrack,
        thumbStyle: scrollThumb,
        trackCharacter: " ",
        thumbCharacter: "\u{2593}"
    )
    private static let horizontalScrollIndicator = HorizontalScrollIndicatorStyle(
        trackStyle: scrollTrack,
        thumbStyle: scrollThumb,
        trackCharacter: " ",
        thumbCharacter: "\u{2501}"
    )

    /// The syntax theme the config asks for beyond its own colours: the Xcode theme it names, else one derived
    /// from the terminal palette when `syntax.themeFromTerminal` is set and the palette has been answered.
    /// - Throws: The read or parse error of the `.xccolortheme` file.
    static func resolveConfiguredSyntaxTheme(config: KittyConfig, palette: TerminalPalette) throws -> Theme? {
        if let xcode = try loadXcodeTheme(config: config) { return xcode }
        guard config.syntax.themeFromTerminal, palette.foreground != nil || palette.background != nil else {
            return nil
        }
        return Theme(.derived(from: palette))
    }

    /// Feeds one undecoded terminal reply to what waits for it: a clipboard reply to the paste request it answers,
    /// a palette reply to the palette collector. Returns whether something took the bytes; the device-attributes
    /// reply that ends a palette round applies the derived theme when the config asks for it and no Xcode theme is
    /// set.
    @discardableResult
    public func receiveTerminalReply(_ bytes: [UInt8]) -> Bool {
        if let clipboard = OSCClipboard.parse(bytes) {
            return receiveClipboardReply(clipboard, state: self)
        }
        guard let reply = OSCPalette.parse(bytes) else { return false }
        switch reply {
            case .foreground(let color):
                terminalPalette.foreground = ThemeColor(color)
            case .background(let color):
                terminalPalette.background = ThemeColor(color)
            case .ansi(let index, let color):
                guard index < 256 else { return true }
                if terminalPalette.ansi.count <= index {
                    terminalPalette.ansi.append(
                        contentsOf: repeatElement(nil, count: index + 1 - terminalPalette.ansi.count)
                    )
                }
                terminalPalette.ansi[index] = ThemeColor(color)
            case .end:
                guard config.syntax.themeFromTerminal, config.syntax.xcodeTheme == nil else { return true }
                replaceConfiguredSyntaxTheme(Theme(.derived(from: terminalPalette)))
        }
        return true
    }

    /// The syntax theme `config.syntax.xcodeTheme` names, resolved to terminal styles; nil when none is set.
    /// - Throws: The read or parse error of the `.xccolortheme` file.
    static func loadXcodeTheme(config: KittyConfig) throws -> Theme? {
        guard let path = config.syntax.xcodeTheme, !path.isEmpty else { return nil }
        let url = URL(filePath: PathUtilities.expandingTilde(in: path))
        let document = try XcodeThemeDocument(contentsOf: url)
        return Theme(document.syntaxTheme(named: url.deletingPathExtension().lastPathComponent))
    }
}

extension ThemeColor {
    /// A theme colour from the terminal's 8-bit channels.
    init(_ color: ColorRGB) {
        self.init(byteRed: color.r, green: color.g, blue: color.b)
    }
}

/// A git status a line can carry, for its overlay colours.
enum GitLineColors {
    case modified, added, untracked, deleted, conflicted
}

extension KittyConfig.Theme {
    private static let whitespaceDefault = ColorRGB(r: 0x48, g: 0x4f, b: 0x58)

    /// A git status line's overlay: the theme's own colours for it, else the status colour at 45% over the text and
    /// 18% over the background.
    func gitLine(_ kind: GitLineColors) -> TextStyleOverlay {
        let (ownForeground, ownBackground, status) =
            switch kind {
                case .modified: (gitModifiedLineForeground, gitModifiedLineBackground, gitModifiedForeground)
                case .added: (gitAddedLineForeground, gitAddedLineBackground, gitAddedForeground)
                case .untracked: (gitUntrackedLineForeground, gitUntrackedLineBackground, gitUntrackedForeground)
                case .deleted: (gitDeletedLineForeground, gitDeletedLineBackground, gitDeletedForeground)
                case .conflicted: (gitConflictedLineForeground, gitConflictedLineBackground, gitConflictedForeground)
            }
        let foreground = ownForeground ?? ColorOverlayConfig(color: status, alpha: 0.45)
        let background = ownBackground ?? ColorOverlayConfig(color: status, alpha: 0.18)
        return TextStyleOverlay(
            foreground: ColorOverlay(color: foreground.color.color, alpha: foreground.alpha),
            background: ColorOverlay(color: background.color.color, alpha: background.alpha)
        )
    }

    /// A visible whitespace mark: `color`, else the default grey, dimmed.
    func whitespace(_ color: ColorRGB?) -> Style {
        Style(fg: (color ?? Self.whitespaceDefault).color, dim: true)
    }

    var whitespaceUnexpected: Style {
        Style(fg: (whitespaceUnexpectedForeground ?? ColorRGB(r: 0xff, g: 0x7b, b: 0x72)).color)
    }

    var selection: Style {
        Style(
            fg: selectionForeground?.color ?? .default,
            bg: (selectionBackground ?? ColorRGB(r: 0x26, g: 0x4f, b: 0x78)).color
        )
    }

    var searchMatch: Style {
        Style(
            fg: searchMatchForeground?.color ?? .default,
            bg: (searchMatchBackground ?? ColorRGB(r: 0x3a, g: 0x3d, b: 0x41)).color
        )
    }

    var activeSearchMatch: Style {
        Style(
            fg: activeSearchMatchForeground?.color ?? .rgb(r: 0xff, g: 0xff, b: 0xff),
            bg: (activeSearchMatchBackground ?? ColorRGB(r: 0x61, g: 0x4f, b: 0x0e)).color,
            bold: true
        )
    }

    var commandFeedback: Style {
        Style(
            fg: commandFeedbackForeground?.color ?? .rgb(r: 0x8b, g: 0x94, b: 0x9e),
            bg: commandFeedbackBackground?.color ?? .default,
            dim: true
        )
    }
}
