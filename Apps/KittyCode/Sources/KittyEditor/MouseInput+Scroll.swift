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
func handleScrollWheel(
    mouse: MouseEvent,
    layout: LayoutMetrics,
    editorRect: Rect,
    state: EditorState
) {
    state.scrollDragState = nil
    let now = state.clock.erasedNow()
    let scrollStep = scrollLinesPerTick(
        visibleRows: max(1, layout.contentRows),
        configured: state.config.editor.scrollLines
    )
    let momentumBlockInterval = Duration.milliseconds(
        max(0, state.config.editor.scrollMomentumBlockMilliseconds)
    )
    let isVerticalWheel = mouse.button == .scrollUp || mouse.button == .scrollDown
    let isHorizontalEditorWheel =
        mouse.col - 1 >= layout.editorStart && !state.config.editor.wrapLines
        && (mouse.button == .scrollLeft || mouse.button == .scrollRight
            || (mouse.modifiers.contains(.shift) && isVerticalWheel))
    let isTabRibbonWheel =
        layout.showTabRibbon && mouse.row == layout.contentStartRow
        && mouse.col - 1 >= layout.editorStart
    let isTreeVerticalWheel =
        !isTabRibbonWheel && mouse.col - 1 < layout.editorStart && isVerticalWheel
    let isEditorVerticalWheel =
        !isTabRibbonWheel && !isTreeVerticalWheel && !isHorizontalEditorWheel && isVerticalWheel

    if isTreeVerticalWheel || isEditorVerticalWheel {
        if shouldCancelPendingAcceleratedScroll(for: mouse.button, state: state) {
            cancelPendingAcceleratedScroll(state: state, resetBurst: true)
        }
        if isBlockedByMomentum(direction: mouse.button, at: now, state: state) {
            state.isScrolling = false
            return
        }
    }

    if isTabRibbonWheel {
        state.isScrolling = scrollTabRibbon(direction: mouse.button, state: state)
        return
    }
    if isTreeVerticalWheel {
        acceptVerticalScroll(
            target: .tree,
            direction: mouse.button,
            scrollStep: scrollStep,
            at: now,
            momentumBlockInterval: momentumBlockInterval,
            state: state
        )
    } else if isHorizontalEditorWheel {
        let hStep = state.config.editor.scrollHorizontalStep
        let delta = (mouse.button == .scrollUp || mouse.button == .scrollLeft) ? -hStep : hStep
        state.isScrolling = scrollEditorHorizontally(state: state, editorRect: editorRect, delta: delta)
    } else if isEditorVerticalWheel {
        acceptVerticalScroll(
            target: .editor,
            direction: mouse.button,
            scrollStep: scrollStep,
            at: now,
            momentumBlockInterval: momentumBlockInterval,
            state: state
        )
    } else {
        state.isScrolling = false
    }
}

@MainActor
private func isBlockedByMomentum(
    direction: MouseButton,
    at now: ClockInstant,
    state: EditorState
) -> Bool {
    guard let blockedDirection = state.blockedMomentumDirection,
        let deadline = state.blockedMomentumDeadline
    else { return false }
    if now < deadline, direction == blockedDirection {
        state.blockedMomentumDirection = nil
        state.blockedMomentumDeadline = nil
        return true
    }
    if now >= deadline {
        state.blockedMomentumDirection = nil
        state.blockedMomentumDeadline = nil
    }
    return false
}

@MainActor
private func acceptVerticalScroll(
    target: EditorState.AcceleratedScrollTarget,
    direction: MouseButton,
    scrollStep: Int,
    at now: ClockInstant,
    momentumBlockInterval: Duration,
    state: EditorState
) {
    let didScroll = scrollVertically(
        target: target,
        direction: direction,
        scrollStep: scrollStep,
        state: state,
        at: now
    )
    state.isScrolling = didScroll
    if didScroll {
        updateMomentumTracking(
            afterAcceptedVerticalScroll: direction,
            at: now,
            momentumBlockInterval: momentumBlockInterval,
            state: state
        )
    }
}

@MainActor
private func shouldCancelPendingAcceleratedScroll(for direction: MouseButton, state: EditorState)
    -> Bool
{
    guard direction == .scrollUp || direction == .scrollDown else { return false }
    guard state.pendingAcceleratedScrollLines != 0 || state.scrollAccelerationTask != nil else {
        return false
    }
    let pendingDirection: MouseButton? =
        if state.pendingAcceleratedScrollLines > 0 {
            .scrollDown
        } else if state.pendingAcceleratedScrollLines < 0 {
            .scrollUp
        } else {
            state.scrollAccelerationDirection
        }
    return pendingDirection.map { $0 != direction } ?? false
}

@MainActor
private func updateMomentumTracking(
    afterAcceptedVerticalScroll direction: MouseButton,
    at now: ClockInstant,
    momentumBlockInterval: Duration,
    state: EditorState
) {
    if let prev = state.lastScrollDirection, prev.isScroll, prev != direction,
        momentumBlockInterval > .zero
    {
        state.blockedMomentumDirection = prev
        state.blockedMomentumDeadline = now.advanced(by: momentumBlockInterval)
    }
    state.lastScrollDirection = direction
}

@MainActor
private func scrollVertically(
    target: EditorState.AcceleratedScrollTarget,
    direction: MouseButton,
    scrollStep: Int,
    state: EditorState,
    at now: ClockInstant
) -> Bool {
    let unitDelta = direction == .scrollUp ? -scrollStep : scrollStep
    if state.scrollAccelerationDirection != nil && state.scrollAccelerationDirection != direction {
        cancelPendingAcceleratedScroll(state: state, resetBurst: false)
    }
    guard applyVerticalScrollDelta(unitDelta, target: target, state: state) else {
        cancelPendingAcceleratedScroll(state: state, resetBurst: true)
        return false
    }
    let extraLines = extraAcceleratedScrollLines(
        for: direction,
        target: target,
        scrollStep: scrollStep,
        state: state,
        at: now
    )
    guard extraLines > 0 else { return true }
    enqueueAcceleratedScroll(
        lineDelta: direction == .scrollUp ? -extraLines : extraLines,
        target: target,
        state: state
    )
    return true
}

@MainActor
func applyVerticalScrollDelta(
    _ delta: Int,
    target: EditorState.AcceleratedScrollTarget,
    state: EditorState
) -> Bool {
    switch target {
        case .tree:
            let next = min(max(0, state.cachedFlatTree.count - 1), max(0, state.treeScrollOffset + delta))
            guard next != state.treeScrollOffset else { return false }
            state.treeScrollOffset = next
        case .editor:
            if state.config.editor.wrapLines {
                return applyWrapModeScrollDelta(delta, state: state)
            }
            let next = min(max(0, state.fileLineCount - 1), max(0, state.scrollOffset + delta))
            guard next != state.scrollOffset else { return false }
            state.scrollOffset = next
    }
    return true
}

@MainActor
func applyWrapModeScrollDelta(_ delta: Int, state: EditorState) -> Bool {
    let oldLine = state.scrollOffset
    let oldWrapRow = state.wrapRowOffset
    var lineIndex = oldLine
    var wrapRow = oldWrapRow
    let contentWidth = state.resolvedWrapContentWidth(
        columns: max(1, state.lastRenderColumns),
        rows: max(2, state.lastRenderRows)
    )
    state.buildWrapCache(contentWidth: contentWidth)

    if delta > 0 {
        for _ in 0 ..< delta {
            let lineCount =
                state.wrapCache.lineWrapCounts.indices.contains(lineIndex)
                ? state.wrapCache.lineWrapCounts[lineIndex] : 1
            wrapRow += 1
            if wrapRow >= lineCount {
                if lineIndex >= state.fileLineCount - 1 {
                    wrapRow = max(0, lineCount - 1)
                    break
                }
                lineIndex += 1
                wrapRow = 0
            }
        }
    } else {
        for _ in 0 ..< (-delta) {
            wrapRow -= 1
            if wrapRow < 0 {
                if lineIndex <= 0 {
                    wrapRow = 0
                    break
                }
                lineIndex -= 1
                wrapRow =
                    (state.wrapCache.lineWrapCounts.indices.contains(lineIndex)
                        ? state.wrapCache.lineWrapCounts[lineIndex] : 1) - 1
            }
        }
    }

    guard lineIndex != oldLine || wrapRow != oldWrapRow else { return false }
    state.scrollOffset = lineIndex
    state.wrapRowOffset = wrapRow
    return true
}

@MainActor
private func extraAcceleratedScrollLines(
    for direction: MouseButton,
    target: EditorState.AcceleratedScrollTarget,
    scrollStep: Int,
    state: EditorState,
    at now: ClockInstant
) -> Int {
    let config = state.config.editor
    guard config.scrollAccelerationEnabled, scrollStep == 1 else {
        resetScrollAccelerationBurst(state: state)
        return 0
    }
    let window = Duration.milliseconds(max(0, config.scrollAccelerationWindowMilliseconds))
    if state.scrollAccelerationDirection == direction,
        state.scrollAccelerationTarget == target,
        window > .zero,
        let last = state.scrollAccelerationLastEventAt,
        last.duration(to: now) <= window
    {
        state.scrollAccelerationBurstCount += 1
    } else {
        state.scrollAccelerationDirection = direction
        state.scrollAccelerationTarget = target
        state.scrollAccelerationBurstCount = 1
    }
    state.scrollAccelerationLastEventAt = now
    let maxExtra = max(0, config.scrollAccelerationMaxExtraLines)
    return min(maxExtra, max(0, (state.scrollAccelerationBurstCount - 1) * 2))
}

@MainActor
private func enqueueAcceleratedScroll(
    lineDelta: Int,
    target: EditorState.AcceleratedScrollTarget,
    state: EditorState
) {
    guard lineDelta != 0 else { return }
    if state.pendingAcceleratedScrollTarget != target
        || (state.pendingAcceleratedScrollLines != 0
            && state.pendingAcceleratedScrollLines.signum() != lineDelta.signum())
    {
        cancelPendingAcceleratedScroll(state: state, resetBurst: false)
    }
    state.pendingAcceleratedScrollTarget = target
    state.pendingAcceleratedScrollLines += lineDelta
    guard state.scrollAccelerationTask == nil else { return }

    let intervalMs = max(1, state.config.editor.scrollAccelerationStepIntervalMilliseconds)
    let clock = state.clock
    state.scrollAccelerationTask = state.taskProvider.detachedTask(role: .work) { [weak state] in
        guard let state else { return }
        while !Task.isCancelled {
            try? await clock.sleep(for: .milliseconds(intervalMs))
            let shouldContinue = await MainActor.run { stepAcceleratedScroll(state: state) }
            guard shouldContinue else { return }
        }
        await MainActor.run { state.scrollAccelerationTask = nil }
    }
}

@MainActor
private func stepAcceleratedScroll(state: EditorState) -> Bool {
    guard state.config.editor.scrollAccelerationEnabled else {
        cancelPendingAcceleratedScroll(state: state, resetBurst: false)
        return false
    }
    guard !Task.isCancelled,
        let target = state.pendingAcceleratedScrollTarget,
        state.pendingAcceleratedScrollLines != 0
    else {
        state.scrollAccelerationTask = nil
        return false
    }
    let step = state.pendingAcceleratedScrollLines > 0 ? 1 : -1
    guard applyVerticalScrollDelta(step, target: target, state: state) else {
        cancelPendingAcceleratedScroll(state: state, resetBurst: true)
        return false
    }
    state.pendingAcceleratedScrollLines -= step
    state.renderRefreshSource?.invalidate()
    if state.pendingAcceleratedScrollLines == 0 {
        state.pendingAcceleratedScrollTarget = nil
        state.scrollAccelerationTask = nil
        return false
    }
    return true
}

@MainActor
public func cancelPendingAcceleratedScroll(state: EditorState, resetBurst: Bool) {
    state.scrollAccelerationTask?.cancel()
    state.scrollAccelerationTask = nil
    state.pendingAcceleratedScrollLines = 0
    state.pendingAcceleratedScrollTarget = nil
    if resetBurst { resetScrollAccelerationBurst(state: state) }
}

/// Cancels the acceleration task, then applies the pending accelerated scroll synchronously, for deterministic tests.
@MainActor
public func drainPendingAcceleratedScroll(state: EditorState) {
    state.scrollAccelerationTask?.cancel()
    state.scrollAccelerationTask = nil
    guard let target = state.pendingAcceleratedScrollTarget else {
        state.pendingAcceleratedScrollLines = 0
        return
    }
    while state.pendingAcceleratedScrollLines != 0 {
        let step = state.pendingAcceleratedScrollLines > 0 ? 1 : -1
        guard applyVerticalScrollDelta(step, target: target, state: state) else { break }
        state.pendingAcceleratedScrollLines -= step
    }
    state.pendingAcceleratedScrollLines = 0
    state.pendingAcceleratedScrollTarget = nil
}

@MainActor
private func resetScrollAccelerationBurst(state: EditorState) {
    state.scrollAccelerationDirection = nil
    state.scrollAccelerationTarget = nil
    state.scrollAccelerationBurstCount = 0
    state.scrollAccelerationLastEventAt = nil
}
