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

/// Two clicks within this window make a double-click.
private let doubleClickThreshold: Duration = .milliseconds(300)

@inline(__always)
private func isWithinDoubleClickThreshold(now: ClockInstant, last: ClockInstant?) -> Bool {
    guard let last else { return false }
    return last.duration(to: now) < doubleClickThreshold
}

@MainActor
func handleMousePress(
    mouse: MouseEvent,
    layout: LayoutMetrics,
    treeRect: Rect,
    editorRect: Rect,
    state: EditorState,
    pipeline: RenderPipeline
) {
    let isRightClick = mouse.button == .right
    let now = state.clock.erasedNow()
    let isDoubleClick = !isRightClick && isWithinDoubleClickThreshold(now: now, last: state.lastClickTime)

    if layout.showTabRibbon && mouse.row == layout.contentStartRow && mouse.col - 1 >= layout.editorStart {
        guard !isRightClick else { return }
        handleTabRibbonClick(mouse: mouse, layout: layout, isDoubleClick: isDoubleClick, now: now, state: state)
        return
    }
    if state.config.activityBar.show && mouse.col - 1 < layout.activityBarWidth
        && mouse.row - 1 >= layout.contentStartRow
    {
        guard !isRightClick else { return }
        handleActivityBarClick(mouse: mouse, layout: layout, state: state)
        return
    }
    let inSidebarContent =
        !state.sidebarCollapsed && mouse.col - 1 >= layout.activityBarWidth
        && mouse.col - 1 < layout.editorStart - 1 && mouse.row - 1 >= layout.contentStartRow
    if inSidebarContent && state.activeSidebarPanel == .openDocuments {
        guard !isRightClick else { return }
        handleOpenFilesClick(mouse: mouse, layout: layout, state: state)
        return
    }
    if inSidebarContent && state.activeSidebarPanel == .search {
        guard !isRightClick else { return }
        handleSearchPanelClick(mouse: mouse, layout: layout, state: state, pipeline: pipeline)
        return
    }
    if !isRightClick, beginScrollDragIfNeeded(mouse: mouse, treeRect: treeRect, editorRect: editorRect, state: state) {
        return
    }

    state.isScrolling = false
    handleContentRegionClick(
        mouse: mouse,
        layout: layout,
        editorRect: editorRect,
        isRightClick: isRightClick,
        isDoubleClick: isDoubleClick,
        state: state
    )
    if !isRightClick { state.lastClickTime = now }
}

@MainActor
private func handleTabRibbonClick(
    mouse: MouseEvent,
    layout: LayoutMetrics,
    isDoubleClick: Bool,
    now: ClockInstant,
    state: EditorState
) {
    let ribbon = TabRibbon(
        tabs: state.tabRibbonTabs(),
        activeIndex: state.bufferManager.activeIndex,
        scrollOffset: state.tabScrollOffset
    )
    if let tabIdx = ribbon.tabIndex(
        atColumn: mouse.col - 1,
        ribbonX: layout.editorStart,
        ribbonWidth: layout.editorWidth
    ) {
        if isDoubleClick && tabIdx == state.bufferManager.activeIndex,
            let buf = state.bufferManager.activeBuffer, buf.isPreview
        {
            buf.isPreview = false
        } else {
            state.switchToTab(tabIdx)
        }
        state.mode = .editor
    }
    state.lastClickTime = now
}

@MainActor
private func handleActivityBarClick(mouse: MouseEvent, layout: LayoutMetrics, state: EditorState) {
    let items = state.config.activityBar.items
    let relativeRow = mouse.row - 1 - layout.contentStartRow
    guard relativeRow >= 0, relativeRow < items.count else { return }
    switch items[relativeRow] {
        case "explorer": state.activeSidebarPanel = .explorer
        case "openDocuments": state.activeSidebarPanel = .openDocuments
        case "search":
            state.activeSidebarPanel = .search
            if state.inFileSearch == nil { openInFileSearch(state: state) }
            state.mode = .searchPanel
            state.searchPanelSelectedIndex = -1
        default: break
    }
    state.sidebarCollapsed = false
}

@MainActor
private func handleOpenFilesClick(mouse: MouseEvent, layout: LayoutMetrics, state: EditorState) {
    let bufferIdx = state.openFilesScrollOffset + (mouse.row - 1 - layout.contentStartRow)
    guard bufferIdx >= 0, bufferIdx < state.bufferManager.count else { return }
    state.switchToTab(bufferIdx)
    state.openFilesSelectedIndex = bufferIdx
    state.mode = .editor
}

@MainActor
private func handleSearchPanelClick(
    mouse: MouseEvent,
    layout: LayoutMetrics,
    state: EditorState,
    pipeline: RenderPipeline
) {
    let relativeRow = mouse.row - 1 - layout.contentStartRow
    let relativeCol = mouse.col - 1 - layout.activityBarWidth
    if relativeRow <= 1 {
        state.mode = .searchPanel
        state.searchPanelFocus = .findField
        state.searchPanelSelectedIndex = -1
        return
    }
    let replaceOffset = state.inFileSearch?.showReplace == true ? 1 : 0
    let toggleRow = 2 + replaceOffset
    let resultsStartRow = 4 + replaceOffset

    if relativeRow == 1 + replaceOffset && state.inFileSearch?.showReplace == true {
        state.mode = .searchPanel
        state.searchPanelFocus = .replaceField
    } else if relativeRow == toggleRow {
        handleSearchToggleClick(relativeCol: relativeCol, state: state, pipeline: pipeline)
    } else if relativeRow >= resultsStartRow {
        handleSearchResultClick(
            rowOffset: relativeRow - resultsStartRow,
            state: state,
            pipeline: pipeline
        )
    }
}

@MainActor
private func handleSearchToggleClick(relativeCol: Int, state: EditorState, pipeline: RenderPipeline) {
    if relativeCol >= 1 && relativeCol < 5 {
        toggleSearchOption(\.isCaseSensitive, state: state, pipeline: pipeline)
    } else if relativeCol >= 6 && relativeCol < 10 {
        toggleSearchOption(\.isRegex, state: state, pipeline: pipeline)
    } else if relativeCol >= 11 && relativeCol < 15 {
        state.searchTarget = state.searchTarget == .currentFile ? .workspace : .currentFile
        if state.searchTarget == .workspace { triggerWorkspaceSearch(state: state) }
    }
    state.mode = .searchPanel
}

@MainActor
private func toggleSearchOption(
    _ keyPath: WritableKeyPath<EditorState.InFileSearch, Bool>,
    state: EditorState,
    pipeline: RenderPipeline
) {
    state.inFileSearch?[keyPath: keyPath].toggle()
    if var search = state.inFileSearch {
        scheduleInFileSearch(&search, state: state, pipeline: pipeline, moveCursorOnCompletion: false)
        state.inFileSearch = search
    }
    if state.searchTarget == .workspace {
        triggerWorkspaceSearchDebounced(state: state)
    }
}

@MainActor
private func handleSearchResultClick(rowOffset: Int, state: EditorState, pipeline: RenderPipeline) {
    let index = state.searchPanelScrollOffset + rowOffset
    if state.searchTarget == .currentFile {
        guard let search = state.inFileSearch, index >= 0, index < search.matches.count else { return }
        state.searchPanelSelectedIndex = index
        state.inFileSearch?.activeMatchIndex = index
        let match = search.matches[index]
        state.cursorRow = match.row
        state.cursorCol = match.colStart
        state.mode = .editor
    } else if let (filePath, match) = workspaceFlatResult(at: index, state: state) {
        openWorkspaceSearchResult(filePath: filePath, match: match, state: state, pipeline: pipeline)
    }
}

@MainActor
private func handleContentRegionClick(
    mouse: MouseEvent,
    layout: LayoutMetrics,
    editorRect: Rect,
    isRightClick: Bool,
    isDoubleClick: Bool,
    state: EditorState
) {
    let contentRow = mouse.row - 1 - layout.contentStartRow
    guard contentRow >= 0 else { return }
    let clickRegion = state.focusMap?.hitTest(row: mouse.row - 1, col: mouse.col - 1)
    let isSidebar =
        clickRegion == .sidebar
        || (clickRegion == nil && mouse.col - 1 >= layout.activityBarWidth
            && mouse.col - 1 < layout.editorStart - 1)
    let isEditor =
        clickRegion == .editor || (clickRegion == nil && mouse.col - 1 >= layout.editorStart)

    if isSidebar {
        if isRightClick {
            state.showTreeContextMenu(at: state.treeScrollOffset + contentRow)
        } else {
            handleTreeClick(contentRow: contentRow, isDoubleClick: isDoubleClick, state: state)
        }
    } else if isEditor {
        if isRightClick {
            state.mode = .editor
            state.showEditorContextMenu()
        } else {
            handleEditorClick(mouseRow: mouse.row, mouseCol: mouse.col, editorRect: editorRect, state: state)
        }
    }
}

@MainActor
private func handleTreeClick(contentRow: Int, isDoubleClick: Bool, state: EditorState) {
    let clickIndex = state.treeScrollOffset + contentRow
    guard clickIndex >= 0 && clickIndex < state.cachedFlatTree.count else { return }
    let entry = state.cachedFlatTree[clickIndex].node
    state.noteSelectedPath(entry.path, isDirectory: entry.isDirectory)

    if isDoubleClick && clickIndex == state.lastClickIndex {
        if entry.isDirectory {
            state.toggleExpand(at: clickIndex)
        } else {
            state.openFile(at: clickIndex)
            state.cursorCol = 0
            if let buf = state.bufferManager.activeBuffer, buf.isPreview {
                buf.isPreview = false
            }
        }
    } else {
        state.selectedTreeIndex = clickIndex
        state.mode = .tree
    }
    state.lastClickIndex = clickIndex
}

@MainActor
private func handleEditorClick(mouseRow: Int, mouseCol: Int, editorRect: Rect, state: EditorState) {
    let editor = makeEditorView(state: state)
    guard
        let position = TextEditorLayout.textPosition(
            for: editor,
            in: editorRect,
            row: mouseRow - 1,
            col: mouseCol - 1
        )
    else { return }
    state.clearSelection()
    state.selection = TextSelection(anchor: position, head: position)
    state.cursorRow = position.row
    state.cursorCol = position.col
    state.mode = .editor

    let now = state.clock.erasedNow()
    let isDoubleClick = isWithinDoubleClickThreshold(now: now, last: state.lastClickTime)
    state.lastClickTime = now
    state.lastClickIndex = position.row
    if isDoubleClick { handleWordSelection(at: position, state: state) }
}

@MainActor
private func handleWordSelection(at pos: TextPosition, state: EditorState) {
    let chars = Array(state.fileLine(at: pos.row))
    var start = pos.col
    var end = pos.col
    while start > 0 && isWordChar(chars[start - 1]) { start -= 1 }
    while end < chars.count && isWordChar(chars[end]) { end += 1 }
    state.selection = TextSelection(
        anchor: TextPosition(row: pos.row, col: start),
        head: TextPosition(row: pos.row, col: end)
    )
}

@MainActor
private func isWordChar(_ char: Character) -> Bool {
    char.isLetter || char.isNumber || char == "_"
}

@MainActor
func handleSelectionDrag(
    mouse: MouseEvent,
    editorRect: Rect,
    layout: LayoutMetrics,
    state: EditorState
) {
    let contentTop = layout.contentStartRow
    let contentBottom = layout.contentStartRow + layout.contentRows
    if mouse.row <= contentTop {
        if state.config.editor.wrapLines {
            _ = applyWrapModeScrollDelta(-1, state: state)
        } else {
            state.scrollOffset = max(0, state.scrollOffset - 1)
        }
    } else if mouse.row >= contentBottom {
        if state.config.editor.wrapLines {
            _ = applyWrapModeScrollDelta(1, state: state)
        } else {
            state.scrollOffset = min(state.fileLineCount - 1, state.scrollOffset + 1)
        }
    }
    let editor = makeEditorView(state: state)
    if let pos = TextEditorLayout.textPosition(
        for: editor,
        in: editorRect,
        row: mouse.row - 1,
        col: mouse.col - 1
    ) {
        state.selection?.head = pos
        state.cursorRow = pos.row
        state.cursorCol = pos.col
    }
}
