import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittySearch
import KittyWidgets
import KittyWorkspace
import TerminalKitCodecs
import TerminalKitRender
import TerminalKitText

@MainActor
func dispatchFileAndTabCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .saveFile: state.saveFile()
        case .forceSaveFile: state.forceSaveFile()
        case .reloadFromDisk: state.reloadActiveBufferFromDisk()
        case .newFile: state.beginNewFile()
        case .closeTab:
            if state.bufferManager.count > 0 { state.closeCurrentTab() }
        case .toggleSidebar: state.sidebarCollapsed.toggle()
        case .cycleFileVisibility:
            state.taskProvider.task(role: .work) { @MainActor in
                await state.cycleFileVisibility()
                state.renderRefreshSource?.invalidate()
            }
        case .nextTab, .previousTab:
            switchTab(next: command == .nextTab, state: state, pipeline: pipeline)
        case .copy:
            if state.hasActiveSelection { handleCopy(state: state) }
        case .cut:
            if state.hasActiveSelection { handleCut(state: state) }
        case .paste: handlePasteRequest(state: state)
        case .undo: state.performUndo()
        case .redo: state.performRedo()
        case .handleCtrlX:
            return handleCtrlXCommand(state: state)
        default: break
    }
    return true
}

@MainActor
private func switchTab(next: Bool, state: EditorState, pipeline: RenderPipeline) {
    state.saveStateToActiveBuffer()
    if next { state.bufferManager.nextTab() } else { state.bufferManager.prevTab() }
    state.restoreStateFromActiveBuffer()
    let ribbonWidth = max(0, pipeline.columns - LayoutMetrics.editorStart(state: state, columns: pipeline.columns))
    state.ensureActiveTabVisible(ribbonWidth: ribbonWidth)
}

@MainActor
private func handleCtrlXCommand(state: EditorState) -> Bool {
    let mod = state.config.keybindings.clipboardModifier
    if (mod == .control || mod == .both) && state.hasActiveSelection {
        handleCut(state: state)
        return true
    }
    if state.mode == .editor {
        state.mode = .tree
        state.statusMessage = "Ready | \(KeymapResolver(config: state.config).statusHints())"
        return true
    }
    return false
}

@MainActor
func dispatchSearchCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .searchOpenFile: openInFileSearch(state: state)
        case .searchOpenPanel: openSearchPanel(target: .currentFile, state: state)
        case .searchOpenWorkspace: openSearchPanel(target: .workspace, state: state)
        case .searchNext:
            if state.inFileSearch != nil { stepSearchMatch(direction: .next, state: state, pipeline: pipeline) }
        case .searchPrevious:
            if state.inFileSearch != nil { stepSearchMatch(direction: .previous, state: state, pipeline: pipeline) }
        case .searchClose:
            cancelInFileSearch(state: state)
            state.inFileSearch = nil
            state.workspaceSearchTask?.cancel()
            state.workspaceSearchTask = nil
            state.workspaceSearchResults = []
            state.isSearchingWorkspace = false
        case .searchToggleReplace: state.inFileSearch?.showReplace.toggle()
        case .searchReplaceOne: replaceCurrentMatch(state: state, pipeline: pipeline)
        case .searchReplaceAll: triggerSearchReplaceAll(state: state, pipeline: pipeline)
        case .searchToggleCase:
            toggleSearchFlag(\.isCaseSensitive, state: state, pipeline: pipeline)
        case .searchToggleRegex:
            toggleSearchFlag(\.isRegex, state: state, pipeline: pipeline)
        case .searchToggleWholeWord:
            toggleSearchFlag(\.isWholeWord, state: state, pipeline: pipeline)
        case .searchFocusFind:
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
        case .searchFocusReplace: state.searchPanelFocus = .replaceField
        case .searchFocusResults:
            state.searchPanelFocus = .resultsList
            state.searchPanelSelectedIndex = max(0, state.inFileSearch?.activeMatchIndex ?? 0)
        default: break
    }
    return true
}

@MainActor
private func openSearchPanel(target: EditorState.SearchTarget, state: EditorState) {
    state.activeSidebarPanel = .search
    state.sidebarCollapsed = false
    if state.inFileSearch == nil { openInFileSearch(state: state) }
    state.searchTarget = target
    state.mode = .searchPanel
    state.searchPanelSelectedIndex = -1
    state.searchPanelFocus = .findField
    if target == .workspace, let search = state.inFileSearch, !search.query.isEmpty {
        triggerWorkspaceSearch(state: state)
    }
}

@MainActor
private func toggleSearchFlag(
    _ keyPath: WritableKeyPath<EditorState.InFileSearch, Bool>,
    state: EditorState,
    pipeline: RenderPipeline
) {
    guard state.inFileSearch != nil else { return }
    state.inFileSearch?[keyPath: keyPath].toggle()
    reExecuteSearch(state: state, pipeline: pipeline)
}

@MainActor
private func triggerSearchReplaceAll(state: EditorState, pipeline: RenderPipeline) {
    guard state.searchTarget == .workspace else {
        replaceAllInFile(state: state, pipeline: pipeline)
        return
    }
    let matchCount = state.workspaceSearchResults.reduce(0) { $0 + $1.matches.count }
    let fileCount = state.workspaceSearchResults.count
    if matchCount > 0 {
        state.prompt = EditorPrompt(
            kind: .confirmReplaceAll(matchCount: matchCount, fileCount: fileCount),
            promptText: "Replace \(matchCount) matches in \(fileCount) files? [Enter] ",
            input: ""
        )
    }
}

@MainActor
func dispatchOverlayAndFocusCommand(_ command: CommandID, state: EditorState) -> Bool {
    switch command {
        case .promptConfirm: state.confirmPrompt()
        case .promptCancel: state.cancelPrompt()
        case .contextMenuUp: state.contextMenuMoveUp()
        case .contextMenuDown: state.contextMenuMoveDown()
        case .contextMenuSelect: state.contextMenuConfirm()
        case .contextMenuDismiss: state.dismissContextMenu()
        case .escapeEditor:
            guard state.mode == .editor else { return false }
            if state.config.keybindingMode == .vim {
                state.vimMode = .normal
                state.statusMessage = "-- NORMAL -- [\(state.fileName)] :w=Save, :q=Quit"
            } else {
                state.mode = .tree
                state.statusMessage = "Ready | \(KeymapResolver(config: state.config).statusHints())"
            }
        case .forceQuit: return false
        case .focusNext: cycleFocus(forward: true, state: state)
        case .focusPrevious: cycleFocus(forward: false, state: state)
        default: break
    }
    return true
}

@MainActor
private func cycleFocus(forward: Bool, state: EditorState) {
    let hasSearchPanel = state.activeSidebarPanel == .search && !state.sidebarCollapsed
    switch (state.mode, forward) {
        case (.tree, true), (.searchPanel, false):
            state.mode = .editor
        case (.editor, true), (.tree, false):
            if hasSearchPanel {
                state.mode = .searchPanel
                state.searchPanelFocus = .findField
            } else {
                state.mode = forward ? .tree : .editor
            }
        case (.searchPanel, true), (.editor, false):
            state.mode = .tree
    }
}

@MainActor
func dispatchEditorMovementCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .editorWordForward: jumpWordForward(state: state)
        case .editorWordBackward: jumpWordBackward(state: state)
        case .editorMoveDown: moveCursorVertically(delta: 1, state: state)
        case .editorMoveUp: moveCursorVertically(delta: -1, state: state)
        case .editorMoveLeft: moveCursorLeft(state: state)
        case .editorMoveRight: moveCursorRight(state: state)
        case .editorMoveDownPage:
            let rows = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows).contentRows
            moveCursorVertically(delta: rows, state: state)
        case .editorMoveUpPage:
            let rows = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows).contentRows
            moveCursorVertically(delta: -rows, state: state)
        case .editorHome: state.cursorCol = 0
        case .editorEnd: state.cursorCol = currentRowLength(state: state)
        case .editorInsertNewline:
            let previousSnapshot = state.activeBufferSnapshot()
            let mutation = TextOperations.insertNewline(into: &state.textBuffer, at: &state.textCursor)
            state.textDidChange(mutation, previousSnapshot: previousSnapshot)
        case .editorDeleteBackward:
            let previousSnapshot = state.activeBufferSnapshot()
            if let mutation = TextOperations.deleteBackward(in: &state.textBuffer, at: &state.textCursor) {
                state.textDidChange(mutation, previousSnapshot: previousSnapshot)
            }
        default: break
    }
    ensureEditorVisibleFull(state: state, pipeline: pipeline)
    return true
}

@MainActor
func dispatchVimCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .vimEnterInsert:
            state.vimMode = .insert
            state.statusMessage = "-- INSERT -- [\(state.fileName)]"
            return true
        case .vimEnterCommandLine:
            state.vimCommandLine = VimCommandLine()
            state.statusMessage = ":"
            return true
        case .vimMoveLeft: state.cursorCol = max(0, state.cursorCol - 1)
        case .vimMoveDown: state.cursorRow = min(state.cursorRow + 1, max(0, state.fileLineCount - 1))
        case .vimMoveUp: state.cursorRow = max(state.cursorRow - 1, 0)
        case .vimMoveRight: state.cursorCol = min(state.cursorCol + 1, currentRowLength(state: state))
        case .vimGotoLastLine: state.cursorRow = max(0, state.fileLineCount - 1)
        case .vimGotoFirstLine:
            state.cursorRow = 0
            state.cursorCol = 0
        case .vimMoveWordForward: jumpWordForward(state: state)
        case .vimMoveWordBackward: jumpWordBackward(state: state)
        case .vimMoveLineStart: state.cursorCol = 0
        case .vimMoveLineEnd: state.cursorCol = currentRowLength(state: state)
        case .vimDeleteLine:
            vimDeleteCurrentLine(state: state, pipeline: pipeline)
            return true
        case .vimYankLine:
            vimYankCurrentLine(state: state)
            return true
        case .vimEnterVisual, .vimEnterVisualLine, .vimExitVisual:
            applyVimVisualCommand(command, state: state)
            return true
        case .vimPaste:
            handlePasteRequest(state: state)
            return true
        case .vimSearchForward:
            openInFileSearch(state: state)
            return true
        default: return true
    }
    updateVisualSelection(state: state)
    ensureEditorVisibleFull(state: state, pipeline: pipeline)
    return true
}

@MainActor
private func vimDeleteCurrentLine(state: EditorState, pipeline: RenderPipeline) {
    guard !state.isFileEmpty else { return }
    let prev = state.activeBufferSnapshot()
    let row = state.cursorRow
    let count = state.fileLineCount
    let mutation = TextOperations.deleteLine(in: &state.textBuffer, at: &state.textCursor)
    state.textDidChange(mutation, previousSnapshot: prev)
    if count > 1 { state.cursorRow = min(row, state.fileLineCount - 1) }
    state.cursorCol = 0
    state.vimMode = .normal
    state.vimVisualAnchor = nil
    state.clearSelection()
    ensureEditorVisibleFull(state: state, pipeline: pipeline)
}

@MainActor
private func vimYankCurrentLine(state: EditorState) {
    let yankText = state.fileLine(at: state.cursorRow) + "\n"
    let base64 = Data(yankText.utf8).base64EncodedString()
    state.terminalWriter?(EscapeSequences.setClipboard(base64))
    state.statusMessage = "Yanked line"
    state.vimMode = .normal
    state.vimVisualAnchor = nil
    state.clearSelection()
}

@MainActor
private func applyVimVisualCommand(_ command: CommandID, state: EditorState) {
    switch command {
        case .vimEnterVisual:
            state.vimMode = .visual
            state.vimVisualAnchor = (line: state.cursorRow, col: state.cursorCol)
            let pos = TextPosition(row: state.cursorRow, col: state.cursorCol)
            state.selection = TextSelection(anchor: pos, head: pos)
            state.statusMessage = "-- VISUAL -- [\(state.fileName)]"
        case .vimEnterVisualLine:
            state.vimMode = .visualLine
            state.vimVisualAnchor = (line: state.cursorRow, col: 0)
            state.selection = TextSelection(
                anchor: TextPosition(row: state.cursorRow, col: 0),
                head: TextPosition(row: state.cursorRow, col: currentRowLength(state: state))
            )
            state.statusMessage = "-- VISUAL LINE -- [\(state.fileName)]"
        case .vimExitVisual:
            state.vimMode = .normal
            state.vimVisualAnchor = nil
            state.clearSelection()
            state.statusMessage = "-- NORMAL -- [\(state.fileName)]"
        default: break
    }
}

@MainActor
func dispatchTreeCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .treeDown:
            state.selectedTreeIndex = min(state.selectedTreeIndex + 1, max(0, state.cachedFlatTree.count - 1))
            updateSelectedTreePath(state)
            let layout = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows)
            ensureTreeVisible(state, contentRows: layout.contentRows)
        case .treeUp:
            state.selectedTreeIndex = max(state.selectedTreeIndex - 1, 0)
            updateSelectedTreePath(state)
            let layout = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows)
            ensureTreeVisible(state, contentRows: layout.contentRows)
        case .treeSelect, .treeExpandOrOpen, .treeCollapse:
            applyTreeNodeAction(command, state: state)
        default: break
    }
    return true
}

@MainActor
private func applyTreeNodeAction(_ command: CommandID, state: EditorState) {
    guard state.selectedTreeIndex >= 0 && state.selectedTreeIndex < state.cachedFlatTree.count else { return }
    let entry = state.cachedFlatTree[state.selectedTreeIndex].node
    state.noteSelectedPath(entry.path, isDirectory: entry.isDirectory)
    switch command {
        case .treeSelect:
            if entry.isDirectory {
                state.toggleExpand(at: state.selectedTreeIndex)
            } else {
                state.openFile(at: state.selectedTreeIndex)
                state.cursorCol = 0
            }
        case .treeExpandOrOpen:
            if entry.isDirectory && !entry.isExpanded {
                state.toggleExpand(at: state.selectedTreeIndex)
            } else if !entry.isDirectory {
                state.openFile(at: state.selectedTreeIndex)
                state.cursorCol = 0
            }
        case .treeCollapse:
            if entry.isDirectory && entry.isExpanded {
                state.toggleExpand(at: state.selectedTreeIndex)
            }
        default: break
    }
}

@MainActor
private func moveCursorVertically(delta: Int, state: EditorState) {
    let maxRow = max(0, state.fileLineCount - 1)
    state.cursorRow = min(max(state.cursorRow + delta, 0), maxRow)
    state.cursorCol = min(state.cursorCol, currentRowLength(state: state))
}

@MainActor
private func currentRowLength(state: EditorState) -> Int {
    state.isFileEmpty ? 0 : state.fileLine(at: state.cursorRow).count
}

@MainActor
private func updateVisualSelection(state: EditorState) {
    guard state.vimMode == .visual || state.vimMode == .visualLine,
        let anchor = state.vimVisualAnchor
    else { return }
    state.selection = TextSelection(
        anchor: TextPosition(row: anchor.line, col: anchor.col),
        head: TextPosition(row: state.cursorRow, col: state.cursorCol)
    )
}
