import AtelierGit
import Foundation
import KittyApp
import KittyFileTree
import KittySyntax
public import KittyWidgets
public import KittyWorkspace
import System
import TerminalKitCodecs
public import TerminalKitText
import os

extension EditorState {
    // MARK: - Text access

    public var fileContent: [String] {
        get {
            if let cachedFileLines {
                return cachedFileLines
            }

            let lines = textBuffer.lines
            cachedFileLines = lines
            return lines
        }
        set {
            let normalizedLines = newValue.isEmpty ? [""] : newValue
            textBuffer = TextBuffer(lines: normalizedLines)
            cachedFileLines = normalizedLines
            cachedDocumentText = normalizedLines.joined(separator: "\n")
            cachedMaxLineWidth = TextDocument.computeMaxLineWidth(
                for: normalizedLines,
                tabSize: config.editor.tabSize
            )
            cachedSerializedByteCount = TextDocument.computeSerializedByteCount(
                for: normalizedLines,
                lineEnding: currentLineEnding
            )
            highlightSession = nil
        }
    }

    public var documentText: String {
        if let cachedDocumentText {
            return cachedDocumentText
        }

        let text = textBuffer.text
        cachedDocumentText = text
        return text
    }

    public var fileLineCount: Int {
        textBuffer.lineCount
    }

    public var isFileEmpty: Bool {
        textBuffer.isEmpty
    }

    public func fileLine(at index: Int) -> String {
        textBuffer.line(at: index)
    }

    public func invalidateTextSnapshotCache() {
        workspace.invalidateTextSnapshotCache()
    }

    public func invalidateHighlightSession() {
        workspace.invalidateHighlightSession()
    }

    public func activeBufferSnapshot() -> BufferEditSnapshot? {
        guard bufferManager.activeBuffer != nil else { return nil }
        return BufferEditSnapshot(
            textBuffer: textBuffer,
            textCursor: textCursor,
            lineEnding: currentLineEnding,
            selection: selection
        )
    }

    private var bufferUndoCoalescingWindow: Duration? {
        guard config.editor.undoCoalescingEnabled else { return nil }
        return .milliseconds(max(0, config.editor.undoCoalescingMilliseconds))
    }

    private func recordActiveBufferMutation(previousSnapshot: BufferEditSnapshot?) {
        guard let buf = bufferManager.activeBuffer else { return }
        cancelPostOpenProcessing(of: buf)
        if buf.isPreview { buf.isPreview = false }
        buf.documentVersion += 1
        isLoadingGrammar = false
        if let previousSnapshot, let currentSnapshot = activeBufferSnapshot() {
            buf.editHistory.recordChange(
                from: previousSnapshot,
                to: currentSnapshot,
                coalescingWindow: bufferUndoCoalescingWindow
            )
            buf.isDirty = buf.editHistory.isDirty(current: currentSnapshot)
        } else {
            buf.isDirty = true
        }
    }

    public func textDidChange(previousSnapshot: BufferEditSnapshot? = nil) {
        guard !readOnly else {
            statusMessage = "Read-only mode"
            return
        }
        invalidateTextSnapshotCache()
        recordActiveBufferMutation(previousSnapshot: previousSnapshot)
        widenCachedMaxLineWidth(for: textCursor.row ..< (textCursor.row + 1))
        refreshHighlights()
        gitDecorationManager?.scheduleRefreshForActiveBuffer()
        wrapCache.invalidate()
        // Unknown mutation footprint → conservative full content repaint.
        markContentAllDirty()
    }

    public func textDidChange(_ mutation: TextMutation, previousSnapshot: BufferEditSnapshot? = nil) {
        let interval = editorSignposter.beginInterval("textDidChange")
        defer { editorSignposter.endInterval("textDidChange", interval) }

        guard !readOnly else {
            statusMessage = "Read-only mode"
            return
        }
        // An edit can only widen the widest line through its own lines, so the cached width outlives the other caches.
        let knownMaxLineWidth = cachedMaxLineWidth
        invalidateTextSnapshotCache()
        cachedMaxLineWidth = knownMaxLineWidth
        recordActiveBufferMutation(previousSnapshot: previousSnapshot)
        widenCachedMaxLineWidth(for: mutation.updatedLineRange)
        refreshHighlights(after: mutation)
        gitDecorationManager?.scheduleRefreshForActiveBuffer()
        let tabSize = config.editor.tabSize
        let contentWidth = wrapCache.contentWidth
        let nextDocVersion = bufferManager.activeBuffer?.documentVersion ?? 0
        wrapCache.invalidateLines(
            mutation: mutation,
            newDocumentVersion: nextDocVersion,
            tabSize: tabSize
        ) { lineIndex in
            WrapCache.wrapCount(
                of: fileLine(at: lineIndex),
                contentWidth: contentWidth,
                tabSize: tabSize
            )
        }
        // A changed line count moves every row below the edit, so only a stable count repaints just its lines.
        if mutation.originalLineRange.count == mutation.updatedLineRange.count {
            markLinesDirty(mutation.updatedLineRange)
        } else {
            markContentAllDirty()
        }
    }

    public func replaceDocumentText(with content: String) {
        workspace.replaceDocumentText(
            with: content,
            tabSize: config.editor.tabSize,
            lineEnding: currentLineEnding
        )
    }

    public var serializedByteCount: Int {
        workspace.serializedByteCount
    }

    public var cursorRow: Int {
        get { textCursor.row }
        set { textCursor.row = newValue }
    }

    public var cursorCol: Int {
        get { textCursor.col }
        set { textCursor.col = newValue }
    }

    public var scrollOffset: Int {
        get { textCursor.scrollRow }
        set {
            let oldValue = textCursor.scrollRow
            guard oldValue != newValue else { return }
            textCursor.scrollRow = newValue
            wrapRowOffset = 0
            markScrollDirty(from: oldValue, to: newValue)
        }
    }

    /// Marks only the lines a vertical scroll exposes; a jump of a screen or more repaints the whole content.
    private func markScrollDirty(from oldOffset: Int, to newOffset: Int) {
        let visibleRows = max(0, lastRenderRows - 2)
        let delta = newOffset - oldOffset
        guard visibleRows > 0, delta != 0, abs(delta) < visibleRows else {
            markContentAllDirty()
            return
        }
        let exposed: Range<Int>
        if delta > 0 {
            // Scrolling down: the new bottom strip exposes [old+visible, new+visible).
            exposed = (oldOffset + visibleRows) ..< (newOffset + visibleRows)
        } else {
            // Scrolling up: the new top strip exposes [new, old).
            exposed = newOffset ..< oldOffset
        }
        markLinesDirty(exposed)
    }

    public var hScrollOffset: Int {
        get { textCursor.scrollCol }
        set {
            guard textCursor.scrollCol != newValue else { return }
            textCursor.scrollCol = newValue
            markContentAllDirty()
        }
    }

    // MARK: - Active buffer synchronization

    public func saveStateToActiveBuffer() {
        workspace.saveStateToActiveBuffer()
    }

    public func restoreStateFromActiveBuffer() {
        workspace.restoreStateFromActiveBuffer()
        refreshHighlightsIfIncomplete()
    }

    public func switchToTab(_ index: Int) {
        // The outgoing document's highlights and caches: the switch evicts the buffer's copy and the restore lets go
        // of the workspace's, so they are retired once it has, below. Its rope stays with its buffer.
        let retired = RetiredStorage(
            highlights: highlightedLines,
            fileLines: cachedFileLines,
            documentText: cachedDocumentText
        )
        workspace.switchToTab(index)
        refreshHighlightsIfIncomplete()
        markEverythingDirty()
        retire(consume retired)
    }

    /// Refreshes the highlights of an active buffer brought back without them or without its width, as a tab is once
    /// evicted while inactive; the width is then measured by the full pass, never here.
    private func refreshHighlightsIfIncomplete() {
        guard bufferManager.activeBuffer != nil,
            highlightedLines.count != fileLineCount || cachedMaxLineWidth == nil
        else { return }
        refreshHighlights()
    }

    /// Cancels `buffer`'s post-load pass, if it has one pending, and hands its whole-document highlight and
    /// measurement to the full pass, since nothing else may ask for them.
    private func cancelPostOpenProcessing(of buffer: DocumentBuffer) {
        guard let pending = buffer.postOpenProcessingTask else { return }
        pending.cancel()
        buffer.postOpenProcessingTask = nil
        requestFullHighlight()
    }

    public func ensureActiveTabVisible(ribbonWidth: Int) {
        let tabs = tabRibbonTabs()
        let ribbon = TabRibbon(
            tabs: tabs,
            activeIndex: bufferManager.activeIndex,
            scrollOffset: tabScrollOffset
        )
        tabScrollOffset = ribbon.clampedScrollOffset(
            activeIndex: bufferManager.activeIndex,
            ribbonWidth: ribbonWidth
        )
    }

    public func buildWrapCache(contentWidth: Int) {
        let interval = editorSignposter.beginInterval("buildWrapCache")
        defer { editorSignposter.endInterval("buildWrapCache", interval) }

        guard contentWidth > 0 else { return }

        let docVersion = bufferManager.activeBuffer?.documentVersion ?? 0
        let lineCount = fileLineCount
        let tabSize = config.editor.tabSize

        guard
            !wrapCache.isValid(
                contentWidth: contentWidth,
                tabSize: tabSize,
                documentVersion: docVersion,
                lineCount: lineCount
            )
        else {
            return
        }

        wrapCache.contentWidth = contentWidth
        wrapCache.tabSize = tabSize
        wrapCache.documentVersion = docVersion
        wrapCache.lineWrapCounts = (0 ..< lineCount)
            .map { lineIndex in
                WrapCache.wrapCount(
                    of: fileLine(at: lineIndex),
                    contentWidth: contentWidth,
                    tabSize: tabSize
                )
            }
        wrapCache.totalRowCount = wrapCache.lineWrapCounts.reduce(0, +)

        var offset = 0
        wrapCache.visualOffsets = [0]
        for i in 1 ..< lineCount {
            offset += wrapCache.lineWrapCounts[i - 1]
            wrapCache.visualOffsets.append(offset)
        }
    }

    public func visualRowOffset(forLine lineIndex: Int) -> Int {
        guard lineIndex >= 0 && lineIndex < fileLineCount else { return 0 }
        guard lineIndex < wrapCache.visualOffsets.count else { return 0 }
        return wrapCache.visualOffsets[lineIndex]
    }

    public func totalWrappedRowCount() -> Int {
        wrapCache.totalRowCount
    }

    public func lineAndWrapRowOffset(forVisualRowOffset visualRowOffset: Int) -> (line: Int, wrapRow: Int) {
        guard !wrapCache.visualOffsets.isEmpty else { return (0, 0) }

        let target = max(0, visualRowOffset)
        var low = 0
        var high = wrapCache.visualOffsets.count - 1

        while low <= high {
            let mid = (low + high) / 2
            if wrapCache.visualOffsets[mid] <= target {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let lineIndex = max(0, min(high, wrapCache.visualOffsets.count - 1))
        let lineStart = wrapCache.visualOffsets[lineIndex]
        let rowCount =
            wrapCache.lineWrapCounts.indices.contains(lineIndex)
            ? wrapCache.lineWrapCounts[lineIndex] : 1
        let wrapRow = min(max(0, target - lineStart), max(0, rowCount - 1))
        return (lineIndex, wrapRow)
    }

    public func wrapLayoutCacheSnapshot() -> TextEditor.WrapLayoutCache? {
        guard wrapCache.contentWidth > 0 else { return nil }
        guard wrapCache.lineWrapCounts.count == fileLineCount else { return nil }
        guard wrapCache.visualOffsets.count == fileLineCount else { return nil }

        return TextEditor.WrapLayoutCache(
            contentWidth: wrapCache.contentWidth,
            tabSize: wrapCache.tabSize,
            lineCount: fileLineCount,
            totalRowCount: wrapCache.totalRowCount,
            lineWrapCounts: wrapCache.lineWrapCounts,
            visualOffsets: wrapCache.visualOffsets
        )
    }

    public func resolvedWrapContentWidth(columns: Int, rows: Int) -> Int {
        let layout = LayoutMetrics(
            state: self,
            columns: max(1, columns),
            rows: max(2, rows)
        )
        let lineNumberWidth = max(
            3,
            TextDisplayMetrics.lineNumberDigits(forLineCount: fileLineCount) + 1
        )
        let gutterDecorationWidth =
            (config.git.enabled && config.git.decorations.showLineChanges
                && gitLineDecorationProvider != nil) ? 2 : 0
        let gutterWidth = gutterDecorationWidth + lineNumberWidth

        let pessimisticContentWidth = max(1, layout.editorWidth - gutterWidth - 1)
        buildWrapCache(contentWidth: pessimisticContentWidth)

        guard wrapCache.totalRowCount <= layout.contentRows else {
            return pessimisticContentWidth
        }

        let fullWidthContent = max(1, layout.editorWidth - gutterWidth)
        if fullWidthContent != pessimisticContentWidth {
            buildWrapCache(contentWidth: fullWidthContent)
        }
        return fullWidthContent
    }

    public func tabRibbonTabs() -> [TabRibbon.Tab] {
        bufferManager.buffers.map { buf in
            let status =
                config.git.enabled && config.git.decorations.showTabRibbonStatus
                ? fileStatusProvider?.status(for: buf.filePath)
                : nil
            return TabRibbon.Tab(
                name: buf.fileName,
                isDirty: buf.isDirty,
                isPreview: buf.isPreview,
                statusIndicator: status?.indicator.isEmpty == false ? status?.indicator : nil,
                statusStyle: status.map { colorScheme.gitStatusStyle(for: $0.statusColor) }
            )
        }
    }

    /// Grows a known width to cover the lines in `range`; an unknown width stays unknown, left to the pass measuring it.
    private func widenCachedMaxLineWidth(for range: Range<Int>) {
        guard let cachedWidth = cachedMaxLineWidth else { return }

        let lowerBound = max(0, range.lowerBound)
        let upperBound = min(fileLineCount, range.upperBound)
        guard lowerBound < upperBound else { return }

        let widenedWidth = (lowerBound ..< upperBound)
            .reduce(0) { partial, lineIndex in
                max(partial, UnicodeWidth.displayWidth(of: textBuffer.line(at: lineIndex)))
            }

        cachedMaxLineWidth = max(cachedWidth, widenedWidth)
    }

    private func applyActiveBufferSnapshot(_ snapshot: BufferEditSnapshot) {
        textBuffer = snapshot.textBuffer
        textCursor = snapshot.textCursor
        currentLineEnding = snapshot.lineEnding
        // Clears the width too, which the full pass the refresh below asks for measures.
        invalidateTextSnapshotCache()
        highlightSession = nil
        selection = snapshot.selection
        wrapCache.invalidate()

        if let buffer = bufferManager.activeBuffer {
            buffer.postOpenProcessingTask?.cancel()
            buffer.postOpenProcessingTask = nil
            buffer.textBuffer = snapshot.textBuffer
            buffer.textCursor = snapshot.textCursor
            buffer.lineEnding = snapshot.lineEnding
            buffer.cachedFileLines = nil
            buffer.cachedDocumentText = nil
            buffer.cachedMaxLineWidth = cachedMaxLineWidth
            buffer.cachedSerializedByteCount = nil
            let replaced = RetiredStorage(highlights: buffer.highlightedLines)
            buffer.highlightedLines = []
            retire(consume replaced)
            buffer.highlightSession = nil
            buffer.documentVersion += 1
            buffer.isDirty = buffer.editHistory.isDirty(current: snapshot)
        }

        refreshHighlights()
        gitDecorationManager?.scheduleRefreshForActiveBuffer()
        // Undo/redo swaps the whole buffer; chrome (status, tab dirty marker)
        // and content (cursor, highlights, selection) all change.
        markEverythingDirty()
        renderRefreshSource?.invalidate()
    }

    public func undoActiveBuffer() {
        guard let buffer = bufferManager.activeBuffer,
            let currentSnapshot = activeBufferSnapshot()
        else {
            statusMessage = "No active buffer"
            return
        }

        switch buffer.editHistory.undo(current: currentSnapshot) {
            case .applied(let snapshot):
                applyActiveBufferSnapshot(snapshot)
                statusMessage = "Undo \(activeFileDisplayName)"
            case .unavailable:
                statusMessage = "Nothing to undo"
            case .invalidated:
                switch buffer.editHistory.lastInvalidationReason {
                    case .externalFileChange:
                        statusMessage = "Undo history cleared after external file change"
                    case .fingerprintMismatch:
                        statusMessage = "Undo history cleared (buffer content diverged)"
                    case nil:
                        statusMessage = "Undo history cleared"
                }
        }
    }

    public func redoActiveBuffer() {
        guard let buffer = bufferManager.activeBuffer,
            let currentSnapshot = activeBufferSnapshot()
        else {
            statusMessage = "No active buffer"
            return
        }

        switch buffer.editHistory.redo(current: currentSnapshot) {
            case .applied(let snapshot):
                applyActiveBufferSnapshot(snapshot)
                statusMessage = "Redo \(activeFileDisplayName)"
            case .unavailable:
                statusMessage = "Nothing to redo"
            case .invalidated:
                switch buffer.editHistory.lastInvalidationReason {
                    case .externalFileChange:
                        statusMessage = "Redo history cleared after external file change"
                    case .fingerprintMismatch:
                        statusMessage = "Redo history cleared (buffer content diverged)"
                    case nil:
                        statusMessage = "Redo history cleared"
                }
        }
    }

    public var isGitIgnoreFilterAvailable: Bool {
        guard config.git.enabled, fileStatusProvider != nil else { return false }
        return FileManager.default.fileExists(
            atPath: FilePath(rootPath).appending(".gitignore").string
        )
    }
}
