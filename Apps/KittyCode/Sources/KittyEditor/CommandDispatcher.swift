import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittySearch
import KittyWidgets
import KittyWorkspace
import TerminalKitCodecs
public import TerminalKitRender
import TerminalKitText

@MainActor
public func dispatchCommand(
    _ command: CommandID,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch command {
        case .saveFile, .forceSaveFile, .reloadFromDisk, .newFile, .closeTab,
            .toggleSidebar, .cycleFileVisibility, .nextTab, .previousTab,
            .copy, .cut, .paste, .undo, .redo, .handleCtrlX:
            return dispatchFileAndTabCommand(command, state: state, pipeline: pipeline)

        case .searchOpenFile, .searchOpenPanel, .searchOpenWorkspace,
            .searchNext, .searchPrevious, .searchClose, .searchToggleReplace,
            .searchReplaceOne, .searchReplaceAll, .searchToggleCase,
            .searchToggleRegex, .searchToggleWholeWord, .searchFocusFind,
            .searchFocusReplace, .searchFocusResults:
            return dispatchSearchCommand(command, state: state, pipeline: pipeline)

        case .promptConfirm, .promptCancel, .contextMenuUp, .contextMenuDown,
            .contextMenuSelect, .contextMenuDismiss, .escapeEditor, .forceQuit,
            .focusNext, .focusPrevious:
            return dispatchOverlayAndFocusCommand(command, state: state)

        case .editorWordForward, .editorWordBackward, .editorMoveDown, .editorMoveUp,
            .editorMoveLeft, .editorMoveRight, .editorMoveDownPage, .editorMoveUpPage,
            .editorHome, .editorEnd, .editorInsertNewline, .editorDeleteBackward:
            return dispatchEditorMovementCommand(command, state: state, pipeline: pipeline)

        case .vimEnterInsert, .vimEnterCommandLine, .vimMoveLeft, .vimMoveDown,
            .vimMoveUp, .vimMoveRight, .vimGotoLastLine, .vimGotoFirstLine,
            .vimDeleteLine, .vimYankLine, .vimEnterVisual, .vimEnterVisualLine,
            .vimExitVisual, .vimMoveWordForward, .vimMoveWordBackward,
            .vimMoveLineStart, .vimMoveLineEnd, .vimPaste, .vimSearchForward:
            return dispatchVimCommand(command, state: state, pipeline: pipeline)

        case .treeDown, .treeUp, .treeSelect, .treeExpandOrOpen, .treeCollapse:
            return dispatchTreeCommand(command, state: state, pipeline: pipeline)
    }
}

@MainActor
public func ensureEditorVisibleFull(state: EditorState, pipeline: RenderPipeline) {
    let layout = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows)
    let availWidth: Int
    if state.config.editor.wrapLines {
        availWidth = state.resolvedWrapContentWidth(columns: pipeline.columns, rows: pipeline.rows)
    } else {
        let editorRect = Rect(
            x: layout.editorStart,
            y: layout.contentStartRow,
            width: layout.editorWidth,
            height: layout.contentRows
        )
        availWidth = max(
            1,
            TextEditorLayout.contentWidth(for: makeEditorView(state: state), in: editorRect)
        )
    }
    ensureEditorVisible(state, contentRows: layout.contentRows, availWidth: availWidth)
}
