import TerminalKitCodecs
import TerminalKitInput

/// The bindings each context adds over the global ones, and the multi-key sequences: the same in every keybinding mode,
/// which only changes the global bindings.
extension KeymapResolver {
    static let contextDefaults: [KeyContext: [KeyStroke: CommandID]] = [
        .editor: editorBindings,
        .editorVimNormal: vimNormalBindings,
        .editorVimVisual: vimVisualBindings,
        .tree: treeBindings,
        .searchPanel: searchPanelBindings,
        .prompt: promptBindings,
        .contextMenu: contextMenuBindings
    ]

    /// Multi-key sequence bindings (vim normal mode).
    static let sequenceDefaults: [KeyContext: [[KeyStroke]: CommandID]] = {
        var vimNormalSeqs: [[KeyStroke]: CommandID] = [:]
        let gKey = KeyStroke(keyCode: AsciiKey.g)
        let dKey = KeyStroke(keyCode: 0x64)  // 'd'
        let yKey = KeyStroke(keyCode: AsciiKey.y)
        vimNormalSeqs[[gKey, gKey]] = .vimGotoFirstLine
        vimNormalSeqs[[dKey, dKey]] = .vimDeleteLine
        vimNormalSeqs[[yKey, yKey]] = .vimYankLine

        return [.editorVimNormal: vimNormalSeqs]
    }()

    /// Editor context bindings.
    private static let editorBindings: [KeyStroke: CommandID] = {
        var editorBindings: [KeyStroke: CommandID] = [:]
        editorBindings[KeyStroke(keyCode: AsciiKey.b, modifiers: .alt)] = .editorWordBackward
        editorBindings[KeyStroke(keyCode: AsciiKey.f, modifiers: .alt)] = .editorWordForward

        // Arrow keys
        editorBindings[KeyStroke(keyCode: Key.down.rawValue)] = .editorMoveDown
        editorBindings[KeyStroke(keyCode: Key.up.rawValue)] = .editorMoveUp
        editorBindings[KeyStroke(keyCode: Key.left.rawValue)] = .editorMoveLeft
        editorBindings[KeyStroke(keyCode: Key.right.rawValue)] = .editorMoveRight

        // Page navigation
        editorBindings[KeyStroke(keyCode: Key.down.rawValue, modifiers: .alt)] = .editorMoveDownPage
        editorBindings[KeyStroke(keyCode: Key.up.rawValue, modifiers: .alt)] = .editorMoveUpPage
        editorBindings[KeyStroke(keyCode: Key.pageDown.rawValue)] = .editorMoveDownPage
        editorBindings[KeyStroke(keyCode: Key.pageUp.rawValue)] = .editorMoveUpPage

        // Word navigation aliases (Ctrl+Left/Right, Alt+Left/Right)
        editorBindings[KeyStroke(keyCode: Key.left.rawValue, modifiers: .ctrl)] = .editorWordBackward
        editorBindings[KeyStroke(keyCode: Key.right.rawValue, modifiers: .ctrl)] =
            .editorWordForward
        editorBindings[KeyStroke(keyCode: Key.left.rawValue, modifiers: .alt)] = .editorWordBackward
        editorBindings[KeyStroke(keyCode: Key.right.rawValue, modifiers: .alt)] =
            .editorWordForward

        // Home/End
        editorBindings[KeyStroke(keyCode: Key.home.rawValue)] = .editorHome
        editorBindings[KeyStroke(keyCode: Key.end.rawValue)] = .editorEnd

        // Enter and Backspace
        editorBindings[KeyStroke(keyCode: Key.enter.rawValue)] = .editorInsertNewline
        editorBindings[KeyStroke(keyCode: Key.enterAlt.rawValue)] = .editorInsertNewline
        editorBindings[KeyStroke(keyCode: Key.backspace.rawValue)] = .editorDeleteBackward
        editorBindings[KeyStroke(keyCode: Key.backspaceAlt.rawValue)] = .editorDeleteBackward

        return editorBindings
    }()

    /// Vim normal mode context bindings.
    private static let vimNormalBindings: [KeyStroke: CommandID] = {
        var vimNormalBindings: [KeyStroke: CommandID] = [:]
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.colon)] = .vimEnterCommandLine
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.colon, modifiers: .shift)] =
            .vimEnterCommandLine
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.i)] = .vimEnterInsert
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.h)] = .vimMoveLeft
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.j)] = .vimMoveDown
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.k)] = .vimMoveUp
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.l)] = .vimMoveRight
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.g, modifiers: .shift)] = .vimGotoLastLine
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.v)] = .vimEnterVisual
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.v - 32, modifiers: .shift)] =
            .vimEnterVisualLine
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.w)] = .vimMoveWordForward
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.b)] = .vimMoveWordBackward
        vimNormalBindings[KeyStroke(keyCode: UInt32(UInt8(ascii: "0")))] =
            .vimMoveLineStart
        vimNormalBindings[
            KeyStroke(keyCode: UInt32(UInt8(ascii: "$")), modifiers: .shift)
        ] =
            .vimMoveLineEnd
        vimNormalBindings[KeyStroke(keyCode: AsciiKey.p)] = .vimPaste
        vimNormalBindings[KeyStroke(keyCode: UInt32(UInt8(ascii: "/")))] =
            .vimSearchForward
        return vimNormalBindings
    }()

    /// Vim visual mode context bindings.
    private static let vimVisualBindings: [KeyStroke: CommandID] = {
        var vimVisualBindings: [KeyStroke: CommandID] = [:]
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.escape)] = .vimExitVisual
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.h)] = .vimMoveLeft
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.j)] = .vimMoveDown
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.k)] = .vimMoveUp
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.l)] = .vimMoveRight
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.w)] = .vimMoveWordForward
        vimVisualBindings[KeyStroke(keyCode: AsciiKey.b)] = .vimMoveWordBackward
        vimVisualBindings[KeyStroke(keyCode: UInt32(UInt8(ascii: "0")))] =
            .vimMoveLineStart
        vimVisualBindings[
            KeyStroke(keyCode: UInt32(UInt8(ascii: "$")), modifiers: .shift)
        ] =
            .vimMoveLineEnd
        return vimVisualBindings
    }()

    /// Tree context bindings.
    private static let treeBindings: [KeyStroke: CommandID] = {
        var treeBindings: [KeyStroke: CommandID] = [:]
        treeBindings[KeyStroke(keyCode: Key.down.rawValue)] = .treeDown
        treeBindings[KeyStroke(keyCode: Key.up.rawValue)] = .treeUp
        treeBindings[KeyStroke(keyCode: Key.enter.rawValue)] = .treeSelect
        treeBindings[KeyStroke(keyCode: Key.enterAlt.rawValue)] = .treeSelect
        treeBindings[KeyStroke(keyCode: Key.right.rawValue)] = .treeExpandOrOpen
        treeBindings[KeyStroke(keyCode: Key.left.rawValue)] = .treeCollapse
        treeBindings[KeyStroke(keyCode: AsciiKey.tab)] = .focusNext
        treeBindings[KeyStroke(keyCode: AsciiKey.tab, modifiers: .shift)] = .focusPrevious
        return treeBindings
    }()

    /// Search panel context bindings.
    private static let searchPanelBindings: [KeyStroke: CommandID] = {
        var searchPanelBindings: [KeyStroke: CommandID] = [:]
        searchPanelBindings[KeyStroke(keyCode: Key.enter.rawValue)] = .searchNext
        searchPanelBindings[KeyStroke(keyCode: AsciiKey.escape)] = .searchClose
        searchPanelBindings[KeyStroke(keyCode: AsciiKey.tab)] = .searchFocusResults
        return searchPanelBindings
    }()

    /// Prompt context bindings.
    private static let promptBindings: [KeyStroke: CommandID] = {
        var promptBindings: [KeyStroke: CommandID] = [:]
        promptBindings[KeyStroke(keyCode: Key.enter.rawValue)] = .promptConfirm
        promptBindings[KeyStroke(keyCode: Key.enterAlt.rawValue)] = .promptConfirm
        promptBindings[KeyStroke(keyCode: AsciiKey.escape)] = .promptCancel
        return promptBindings
    }()

    /// Context menu context bindings.
    private static let contextMenuBindings: [KeyStroke: CommandID] = {
        var contextMenuBindings: [KeyStroke: CommandID] = [:]
        contextMenuBindings[KeyStroke(keyCode: Key.up.rawValue)] = .contextMenuUp
        contextMenuBindings[KeyStroke(keyCode: Key.down.rawValue)] = .contextMenuDown
        contextMenuBindings[KeyStroke(keyCode: Key.enter.rawValue)] = .contextMenuSelect
        contextMenuBindings[KeyStroke(keyCode: Key.enterAlt.rawValue)] = .contextMenuSelect
        contextMenuBindings[KeyStroke(keyCode: AsciiKey.escape)] = .contextMenuDismiss
        return contextMenuBindings
    }()
}
