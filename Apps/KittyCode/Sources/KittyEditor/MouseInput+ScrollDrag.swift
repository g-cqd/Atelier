import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittyWidgets
import KittyWorkspace
import TerminalKitCodecs
import TerminalKitRender
import TerminalKitText

@MainActor
func beginScrollDragIfNeeded(
    mouse: MouseEvent,
    treeRect: Rect,
    editorRect: Rect,
    state: EditorState
) -> Bool {
    let pointerRow = mouse.row - 1
    let pointerCol = mouse.col - 1

    if beginTreeScrollDrag(pointerRow: pointerRow, pointerCol: pointerCol, treeRect: treeRect, state: state) {
        return true
    }
    let editor = makeEditorView(state: state)
    if beginEditorVerticalScrollDrag(
        editor: editor,
        pointerRow: pointerRow,
        pointerCol: pointerCol,
        editorRect: editorRect,
        state: state
    ) {
        return true
    }
    return beginEditorHorizontalScrollDrag(
        editor: editor,
        pointerRow: pointerRow,
        pointerCol: pointerCol,
        editorRect: editorRect,
        state: state
    )
}

@MainActor
private func beginTreeScrollDrag(
    pointerRow: Int,
    pointerCol: Int,
    treeRect: Rect,
    state: EditorState
) -> Bool {
    let treeRowCount = state.cachedFlatTree.count
    guard let indicatorRect = TreePanelLayout.verticalScrollIndicatorRect(rowCount: treeRowCount, in: treeRect),
        pointerCol >= indicatorRect.x, pointerCol < indicatorRect.maxX,
        let gripOffset = TreePanelLayout.scrollGripOffset(
            rowCount: treeRowCount,
            scrollOffset: state.treeScrollOffset,
            in: treeRect,
            pointerRow: pointerRow
        )
    else { return false }
    state.scrollDragState = EditorState.ScrollDragState(target: .tree, gripOffset: gripOffset)
    state.treeScrollOffset = TreePanelLayout.scrollOffset(
        rowCount: treeRowCount,
        currentOffset: state.treeScrollOffset,
        in: treeRect,
        pointerRow: pointerRow,
        gripOffset: gripOffset
    )
    state.mode = .tree
    state.isScrolling = true
    return true
}

@MainActor
private func beginEditorVerticalScrollDrag(
    editor: TextEditor,
    pointerRow: Int,
    pointerCol: Int,
    editorRect: Rect,
    state: EditorState
) -> Bool {
    guard let indicatorRect = TextEditorLayout.verticalScrollIndicatorRect(for: editor, in: editorRect),
        pointerCol >= indicatorRect.x, pointerCol < indicatorRect.maxX,
        let gripOffset = TextEditorLayout.scrollGripOffset(for: editor, in: editorRect, pointerRow: pointerRow)
    else { return false }
    state.scrollDragState = EditorState.ScrollDragState(target: .editor, gripOffset: gripOffset)
    let pos = TextEditorLayout.scrollPosition(
        for: editor,
        in: editorRect,
        pointerRow: pointerRow,
        gripOffset: gripOffset
    )
    state.scrollOffset = pos.lineOffset
    state.wrapRowOffset = pos.wrapRowOffset
    state.mode = .editor
    state.isScrolling = true
    return true
}

@MainActor
private func beginEditorHorizontalScrollDrag(
    editor: TextEditor,
    pointerRow: Int,
    pointerCol: Int,
    editorRect: Rect,
    state: EditorState
) -> Bool {
    guard
        let hRect = TextEditorLayout.horizontalScrollIndicatorRect(
            for: editor,
            in: editorRect,
            maxLineWidth: state.maxLineWidth
        ),
        pointerRow >= hRect.y, pointerRow < hRect.maxY,
        pointerCol >= hRect.x, pointerCol < hRect.maxX
    else { return false }
    let hMetrics = TextEditorLayout.horizontalScrollMetrics(
        for: editor,
        in: editorRect,
        maxLineWidth: state.maxLineWidth
    )
    guard
        let gripOffset = HorizontalScrollIndicatorLayout.gripOffset(
            for: hMetrics,
            in: hRect,
            pointerCol: pointerCol
        )
    else { return false }
    state.scrollDragState = EditorState.ScrollDragState(target: .editorHorizontal, gripOffset: gripOffset)
    state.hScrollOffset = HorizontalScrollIndicatorLayout.offset(
        for: hMetrics,
        in: hRect,
        pointerCol: pointerCol,
        gripOffset: gripOffset
    )
    state.mode = .editor
    state.isScrolling = true
    return true
}

@MainActor
func updateScrollDrag(
    mouse: MouseEvent,
    dragState: EditorState.ScrollDragState,
    treeRect: Rect,
    editorRect: Rect,
    state: EditorState
) {
    let pointerRow = mouse.row - 1
    switch dragState.target {
        case .tree:
            state.treeScrollOffset = TreePanelLayout.scrollOffset(
                rowCount: state.cachedFlatTree.count,
                currentOffset: state.treeScrollOffset,
                in: treeRect,
                pointerRow: pointerRow,
                gripOffset: dragState.gripOffset
            )
            state.mode = .tree
        case .editor:
            let editor = makeEditorView(state: state)
            let pos = TextEditorLayout.scrollPosition(
                for: editor,
                in: editorRect,
                pointerRow: pointerRow,
                gripOffset: dragState.gripOffset
            )
            state.scrollOffset = pos.lineOffset
            state.wrapRowOffset = pos.wrapRowOffset
            state.mode = .editor
        case .editorHorizontal:
            let editor = makeEditorView(state: state)
            if let hRect = TextEditorLayout.horizontalScrollIndicatorRect(
                for: editor,
                in: editorRect,
                maxLineWidth: state.maxLineWidth
            ) {
                let hMetrics = TextEditorLayout.horizontalScrollMetrics(
                    for: editor,
                    in: editorRect,
                    maxLineWidth: state.maxLineWidth
                )
                state.hScrollOffset = HorizontalScrollIndicatorLayout.offset(
                    for: hMetrics,
                    in: hRect,
                    pointerCol: mouse.col - 1,
                    gripOffset: dragState.gripOffset
                )
            }
            state.mode = .editor
    }
    state.isScrolling = true
}

@MainActor
func scrollTabRibbon(direction: MouseButton, state: EditorState) -> Bool {
    let nextOffset: Int
    if direction == .scrollUp || direction == .scrollLeft {
        nextOffset = max(0, state.tabScrollOffset - 1)
    } else if direction == .scrollDown || direction == .scrollRight {
        nextOffset = min(max(0, state.bufferManager.count - 1), state.tabScrollOffset + 1)
    } else {
        nextOffset = state.tabScrollOffset
    }
    guard nextOffset != state.tabScrollOffset else { return false }
    state.tabScrollOffset = nextOffset
    return true
}

@MainActor
func scrollEditorHorizontally(state: EditorState, editorRect: Rect, delta: Int) -> Bool {
    let editor = makeEditorView(state: state)
    let metrics = TextEditorLayout.horizontalScrollMetrics(
        for: editor,
        in: editorRect,
        maxLineWidth: state.maxLineWidth
    )
    let nextOffset = min(metrics.maxOffset, max(0, state.hScrollOffset + delta))
    guard nextOffset != state.hScrollOffset else { return false }
    state.hScrollOffset = nextOffset
    return true
}
