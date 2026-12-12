import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittySearch
public import KittyWidgets
import KittyWorkspace
public import TerminalKitCodecs
public import TerminalKitRender
import TerminalKitText

@MainActor
public func handleMouse(_ mouse: MouseEvent, state: EditorState, pipeline: RenderPipeline) {
    let layout = LayoutMetrics(state: state, columns: pipeline.columns, rows: pipeline.rows)
    let treeRect = Rect(
        x: layout.activityBarWidth,
        y: layout.contentStartRow,
        width: layout.sidebarWidth,
        height: layout.contentRows
    )
    let editorRect = Rect(
        x: layout.editorStart,
        y: layout.contentStartRow,
        width: layout.editorWidth,
        height: layout.contentRows
    )

    if state.contextMenu != nil {
        guard handleContextMenuMouse(mouse, state: state, pipeline: pipeline) else { return }
    }

    if !mouse.button.isScroll, mouse.kind != .drag {
        cancelPendingAcceleratedScroll(state: state, resetBurst: true)
    }

    if mouse.kind == .release {
        state.scrollDragState = nil
        state.isScrolling = false
        return
    }

    if mouse.kind == .drag, mouse.button == .left {
        handleLeftDrag(mouse: mouse, treeRect: treeRect, editorRect: editorRect, layout: layout, state: state)
        return
    }

    if mouse.button.isScroll {
        handleScrollWheel(mouse: mouse, layout: layout, editorRect: editorRect, state: state)
        return
    }

    guard mouse.kind == .press, mouse.button == .left || mouse.button == .right else { return }
    handleMousePress(
        mouse: mouse,
        layout: layout,
        treeRect: treeRect,
        editorRect: editorRect,
        state: state,
        pipeline: pipeline
    )
}

/// Returns `true` only when a right-click outside the dismissed menu should continue to open a new menu.
@MainActor
private func handleContextMenuMouse(
    _ mouse: MouseEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    if mouse.kind == .release { return false }
    if mouse.kind == .press, mouse.button == .left,
        let itemIndex = contextMenuItemIndex(
            at: mouse,
            state: state,
            columns: pipeline.columns,
            rows: pipeline.rows
        )
    {
        state.performContextMenuSelection(at: itemIndex)
        return false
    }
    if isWithinContextMenu(mouse, state: state, columns: pipeline.columns, rows: pipeline.rows) {
        return false
    }
    state.dismissContextMenu()
    return mouse.button == .right && mouse.kind == .press
}

@MainActor
private func handleLeftDrag(
    mouse: MouseEvent,
    treeRect: Rect,
    editorRect: Rect,
    layout: LayoutMetrics,
    state: EditorState
) {
    if let dragState = state.scrollDragState {
        updateScrollDrag(
            mouse: mouse,
            dragState: dragState,
            treeRect: treeRect,
            editorRect: editorRect,
            state: state
        )
    } else if state.selection != nil {
        handleSelectionDrag(mouse: mouse, editorRect: editorRect, layout: layout, state: state)
    }
}

@MainActor
public func makeEditorView(state: EditorState) -> TextEditor {
    let wrapLayoutCache: TextEditor.WrapLayoutCache?
    if state.config.editor.wrapLines {
        _ = state.resolvedWrapContentWidth(
            columns: max(1, state.lastRenderColumns),
            rows: max(2, state.lastRenderRows)
        )
        wrapLayoutCache = state.wrapLayoutCacheSnapshot()
    } else {
        wrapLayoutCache = nil
    }

    return TextEditor(
        buffer: state.textBuffer,
        lineSpans: state.highlightedLines,
        scrollOffset: state.scrollOffset,
        wrapRowOffset: state.wrapRowOffset,
        horizontalScrollOffset: state.hScrollOffset,
        cursorRow: state.cursorRow,
        cursorCol: state.cursorCol,
        showLineNumbers: true,
        showsGutterDecorations: state.config.git.enabled
            && state.config.git.decorations.showLineChanges
            && state.gitLineDecorationProvider != nil,
        wrapLines: state.config.editor.wrapLines,
        showsVerticalScrollIndicator: true,
        showsHorizontalScrollIndicator: !state.config.editor.wrapLines,
        maxLineWidth: state.maxLineWidth,
        tabSize: state.config.editor.tabSize,
        wrapLayoutCache: wrapLayoutCache
    )
}

@MainActor
public func scrollLinesPerTick(visibleRows: Int, configured: Int?) -> Int {
    if let configured, configured > 0 {
        return configured
    }
    return min(12, max(3, visibleRows / 8))
}
