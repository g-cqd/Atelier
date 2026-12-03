import TerminalKitCodecs
import TerminalKitInput

public struct KeymapResolver: Sendable {
    public enum ResolveResult: Sendable, Equatable {
        case command(CommandID)
        case partial
        case none
    }

    private let globalBindings: [KeyStroke: CommandID]
    private let contextBindings: [KeyContext: [KeyStroke: CommandID]]
    private let sequenceBindings: [KeyContext: [[KeyStroke]: CommandID]]

    public init(config: KittyConfig) {
        var global: [KeyStroke: CommandID] = [:]

        switch config.keybindingMode {
            case .nano, .vim:
                Self.buildNanoVimDefaults(config: config, global: &global)
            case .kittycode:
                Self.buildKittyCodeDefaults(config: config, global: &global)
        }

        // Apply config string overrides
        Self.applyConfigOverrides(config: config, global: &global)

        self.globalBindings = global
        self.contextBindings = Self.contextDefaults
        self.sequenceBindings = Self.sequenceDefaults
    }

    public func resolve(_ stroke: KeyStroke, context: KeyContext, isRepeat: Bool = false) -> CommandID? {
        // Context-specific bindings checked first (fire on press and repeat)
        if let contextMap = contextBindings[context], let command = contextMap[stroke] {
            return command
        }
        // Global bindings only fire on press (not repeat)
        if !isRepeat {
            return globalBindings[stroke]
        }
        return nil
    }

    public func resolveSequence(_ strokes: [KeyStroke], context: KeyContext) -> ResolveResult {
        guard let contextSeqs = sequenceBindings[context] else { return .none }

        if let command = contextSeqs[strokes] {
            return .command(command)
        }

        for seq in contextSeqs.keys where seq.count > strokes.count && Array(seq.prefix(strokes.count)) == strokes {
            return .partial
        }

        return .none
    }

    // MARK: - Label lookup

    public func shortcutLabel(for command: CommandID, context: KeyContext? = nil) -> String? {
        // Check context-specific bindings first
        if let ctx = context, let contextMap = contextBindings[ctx] {
            if let stroke = Self.preferredStroke(for: command, in: contextMap) {
                return KeyStrokeFormatter.label(for: stroke)
            }
        }
        // Check global bindings
        if let stroke = Self.preferredStroke(for: command, in: globalBindings) {
            return KeyStrokeFormatter.label(for: stroke)
        }
        return nil
    }

    /// Pick the best keystroke for a command, preferring .super > .meta > .ctrl for deterministic labels.
    private static func preferredStroke(
        for command: CommandID,
        in bindings: [KeyStroke: CommandID]
    ) -> KeyStroke? {
        let matches = bindings.filter { $0.value == command }.map(\.key)
        guard !matches.isEmpty else { return nil }
        return
            matches.sorted { a, b in
                modifierPriority(a.modifiers) < modifierPriority(b.modifiers)
            }
            .first
    }

    private static func modifierPriority(_ mods: KeyModifiers) -> Int {
        if mods.contains(.super) { return 0 }
        if mods.contains(.meta) { return 1 }
        if mods.contains(.ctrl) { return 2 }
        return 3
    }

    // MARK: - Status hints

    public func statusHints() -> String {
        let save = shortcutLabel(for: .saveFile) ?? "^O"
        let quit = shortcutLabel(for: .handleCtrlX) ?? "^X"
        return "\(save): Save, \(quit): Quit"
    }

    public func openedStatusHints() -> String {
        let save = shortcutLabel(for: .saveFile) ?? "^O"
        let quit = shortcutLabel(for: .handleCtrlX) ?? "^X"
        return "\(save): Save, \(quit): Tree/Quit"
    }

    /// The status line for a save refused because `fileName` changed on disk: how to overwrite the file or reload it,
    /// as ex commands in vim mode.
    public func diskConflictHint(for fileName: String, keybindingMode: KittyConfig.KeybindingMode) -> String {
        guard keybindingMode != .vim else { return "\(fileName) changed on disk: :w! overwrites it, :e! reloads it" }
        let overwrite = shortcutLabel(for: .forceSaveFile) ?? "the force-save command"
        let reload = shortcutLabel(for: .reloadFromDisk) ?? "the reload command"
        return "\(fileName) changed on disk: \(overwrite) overwrites it, \(reload) reloads it"
    }

    // MARK: - Default builders

    private static func buildNanoVimDefaults(
        config: KittyConfig,
        global: inout [KeyStroke: CommandID]
    ) {
        // Global hotkeys (Ctrl+key)
        global[KeyStroke(keyCode: AsciiKey.o, modifiers: .ctrl)] = .saveFile
        buildDiskConflictBindings(global: &global)
        global[KeyStroke(keyCode: AsciiKey.n, modifiers: .ctrl)] = .newFile
        global[KeyStroke(keyCode: AsciiKey.b, modifiers: .ctrl)] = .toggleSidebar
        global[KeyStroke(keyCode: AsciiKey.h, modifiers: .ctrl)] = .cycleFileVisibility

        // Tab navigation
        global[KeyStroke(keyCode: Key.pageDown.rawValue, modifiers: .ctrl)] = .nextTab
        global[KeyStroke(keyCode: Key.pageUp.rawValue, modifiers: .ctrl)] = .previousTab

        // Ctrl+W close tab — only in nano mode
        if config.keybindingMode == .nano {
            global[KeyStroke(keyCode: AsciiKey.w, modifiers: .ctrl)] = .closeTab
        }

        // Search
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: .ctrl)] = .searchOpenFile
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: [.ctrl, .shift])] = .searchOpenWorkspace
        global[KeyStroke(keyCode: AsciiKey.f - 32, modifiers: [.ctrl, .shift])] = .searchOpenWorkspace

        // Clipboard shortcuts from configured modifier
        buildClipboardBindings(config: config, global: &global)

        // Ctrl+X always maps to handleCtrlX (dual behavior)
        global[KeyStroke(keyCode: AsciiKey.x, modifiers: .ctrl)] = .handleCtrlX

        // History shortcuts from configured modifier
        buildHistoryBindings(config: config, global: &global)

        // Escape and force quit
        global[KeyStroke(keyCode: AsciiKey.escape)] = .escapeEditor
        global[KeyStroke(keyCode: 3)] = .forceQuit
    }

    private static func buildKittyCodeDefaults(
        config: KittyConfig,
        global: inout [KeyStroke: CommandID]
    ) {
        // Primary: Cmd+key bindings
        global[KeyStroke(keyCode: AsciiKey.s, modifiers: .super)] = .saveFile
        global[KeyStroke(keyCode: AsciiKey.n, modifiers: .super)] = .newFile
        global[KeyStroke(keyCode: AsciiKey.w, modifiers: .super)] = .closeTab
        global[KeyStroke(keyCode: AsciiKey.b, modifiers: .super)] = .toggleSidebar

        // Ctrl fallbacks
        global[KeyStroke(keyCode: AsciiKey.o, modifiers: .ctrl)] = .saveFile
        buildDiskConflictBindings(global: &global)
        global[KeyStroke(keyCode: AsciiKey.n, modifiers: .ctrl)] = .newFile
        global[KeyStroke(keyCode: AsciiKey.w, modifiers: .ctrl)] = .closeTab
        global[KeyStroke(keyCode: AsciiKey.b, modifiers: .ctrl)] = .toggleSidebar

        global[KeyStroke(keyCode: AsciiKey.h, modifiers: .ctrl)] = .cycleFileVisibility

        // Tab navigation
        global[KeyStroke(keyCode: Key.pageDown.rawValue, modifiers: .ctrl)] = .nextTab
        global[KeyStroke(keyCode: Key.pageUp.rawValue, modifiers: .ctrl)] = .previousTab

        // Clipboard: Cmd+C/V/X primary
        global[KeyStroke(keyCode: AsciiKey.c, modifiers: .super)] = .copy
        global[KeyStroke(keyCode: AsciiKey.c - 32, modifiers: .super)] = .copy
        global[KeyStroke(keyCode: AsciiKey.v, modifiers: .super)] = .paste
        global[KeyStroke(keyCode: AsciiKey.v - 32, modifiers: .super)] = .paste
        global[KeyStroke(keyCode: AsciiKey.x, modifiers: .super)] = .cut
        global[KeyStroke(keyCode: AsciiKey.x - 32, modifiers: .super)] = .cut

        // Search
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: .super)] = .searchOpenFile
        global[KeyStroke(keyCode: AsciiKey.f - 32, modifiers: .super)] = .searchOpenFile
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: .ctrl)] = .searchOpenFile
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: [.super, .shift])] = .searchOpenWorkspace
        global[KeyStroke(keyCode: AsciiKey.f - 32, modifiers: [.super, .shift])] = .searchOpenWorkspace
        global[KeyStroke(keyCode: AsciiKey.f, modifiers: [.ctrl, .shift])] = .searchOpenWorkspace
        global[KeyStroke(keyCode: AsciiKey.f - 32, modifiers: [.ctrl, .shift])] = .searchOpenWorkspace

        // Replace
        global[KeyStroke(keyCode: AsciiKey.h, modifiers: .super)] = .searchToggleReplace
        global[KeyStroke(keyCode: AsciiKey.h - 32, modifiers: .super)] = .searchToggleReplace
        global[KeyStroke(keyCode: AsciiKey.h, modifiers: [.super, .shift])] = .searchToggleReplace
        global[KeyStroke(keyCode: AsciiKey.h - 32, modifiers: [.super, .shift])] = .searchToggleReplace

        // Also register clipboard from configured modifier (for fallback)
        buildClipboardBindings(config: config, global: &global)

        // Ctrl+X always maps to handleCtrlX (dual behavior)
        global[KeyStroke(keyCode: AsciiKey.x, modifiers: .ctrl)] = .handleCtrlX

        // History: Cmd+Z/Y primary
        global[KeyStroke(keyCode: AsciiKey.z, modifiers: .super)] = .undo
        global[KeyStroke(keyCode: AsciiKey.z - 32, modifiers: .super)] = .undo
        global[KeyStroke(keyCode: AsciiKey.y, modifiers: .super)] = .redo
        global[KeyStroke(keyCode: AsciiKey.y - 32, modifiers: .super)] = .redo
        global[KeyStroke(keyCode: AsciiKey.z, modifiers: [.super, .shift])] = .redo
        global[KeyStroke(keyCode: AsciiKey.z - 32, modifiers: [.super, .shift])] = .redo

        // Also register history from configured modifier (for fallback)
        buildHistoryBindings(config: config, global: &global)

        // Escape and force quit
        global[KeyStroke(keyCode: AsciiKey.escape)] = .escapeEditor
        global[KeyStroke(keyCode: 3)] = .forceQuit
    }

    /// Ctrl+Shift+O overwrites a file that changed on disk, like Ctrl+O saves; Ctrl+Shift+R reloads it instead.
    private static func buildDiskConflictBindings(global: inout [KeyStroke: CommandID]) {
        for keyCode in [AsciiKey.o, AsciiKey.o - 32] {
            global[KeyStroke(keyCode: keyCode, modifiers: [.ctrl, .shift])] = .forceSaveFile
        }
        for keyCode in [UInt32(UInt8(ascii: "r")), UInt32(UInt8(ascii: "R"))] {
            global[KeyStroke(keyCode: keyCode, modifiers: [.ctrl, .shift])] = .reloadFromDisk
        }
    }

    private static func buildClipboardBindings(
        config: KittyConfig,
        global: inout [KeyStroke: CommandID]
    ) {
        let clipMod = config.keybindings.clipboardModifier
        for mods in modifiersFor(clipMod) {
            global[KeyStroke(keyCode: AsciiKey.c, modifiers: mods)] = .copy
            global[KeyStroke(keyCode: AsciiKey.c - 32, modifiers: mods)] = .copy

            global[KeyStroke(keyCode: AsciiKey.v, modifiers: mods)] = .paste
            global[KeyStroke(keyCode: AsciiKey.v - 32, modifiers: mods)] = .paste

            // Cut: only register if modifier is NOT control (Ctrl+X is handleCtrlX)
            if mods != .ctrl {
                global[KeyStroke(keyCode: AsciiKey.x, modifiers: mods)] = .cut
                global[KeyStroke(keyCode: AsciiKey.x - 32, modifiers: mods)] = .cut
            }
        }
    }

    private static func buildHistoryBindings(
        config: KittyConfig,
        global: inout [KeyStroke: CommandID]
    ) {
        let histMod = config.keybindings.historyModifier
        for mods in modifiersFor(histMod) {
            global[KeyStroke(keyCode: AsciiKey.z, modifiers: mods)] = .undo
            global[KeyStroke(keyCode: AsciiKey.z - 32, modifiers: mods)] = .undo

            global[KeyStroke(keyCode: AsciiKey.y, modifiers: mods)] = .redo
            global[KeyStroke(keyCode: AsciiKey.y - 32, modifiers: mods)] = .redo

            global[KeyStroke(keyCode: AsciiKey.z, modifiers: mods.union(.shift))] = .redo
            global[KeyStroke(keyCode: AsciiKey.z - 32, modifiers: mods.union(.shift))] = .redo
        }
    }

    // MARK: - Config overrides

    private static func applyConfigOverrides(
        config: KittyConfig,
        global: inout [KeyStroke: CommandID]
    ) {
        applyOverride(config.keybindings.tabNext, for: .nextTab, in: &global)
        applyOverride(config.keybindings.tabPrev, for: .previousTab, in: &global)
        applyOverride(config.keybindings.toggleSidebar, for: .toggleSidebar, in: &global)
        if let tabClose = config.keybindings.tabClose {
            applyOverride(tabClose, for: .closeTab, in: &global)
        }

        // General overrides: "commandName": ["key1", "key2"]
        for (commandName, keyStrings) in config.keybindings.overrides {
            guard let command = CommandID(rawValue: commandName) else { continue }
            // Remove all existing bindings for this command
            global = global.filter { $0.value != command }
            // Add new bindings
            for keyString in keyStrings {
                if let parsed = KeyStrokeParser.parse(keyString) {
                    global[parsed] = command
                }
            }
        }
    }

    private static func applyOverride(
        _ keyString: String,
        for command: CommandID,
        in bindings: inout [KeyStroke: CommandID]
    ) {
        guard let parsed = KeyStrokeParser.parse(keyString) else { return }
        // Check if this is the default binding — if so, skip the override
        if bindings[parsed] == command { return }
        replaceBinding(for: command, with: parsed, in: &bindings)
    }

    private static func replaceBinding(
        for command: CommandID,
        with newStroke: KeyStroke,
        in bindings: inout [KeyStroke: CommandID]
    ) {
        bindings = bindings.filter { $0.value != command }
        bindings[newStroke] = command
    }

    private static func modifiersFor(
        _ modifier: KittyConfig.KeybindingsConfig.ShortcutModifier
    ) -> [KeyModifiers] {
        switch modifier {
            case .command:
                return [.super, .meta]
            case .control:
                return [.ctrl]
            case .both:
                return [.super, .meta, .ctrl]
        }
    }
}
