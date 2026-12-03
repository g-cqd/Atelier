import TerminalKitText

// MARK: - Wrapping

extension TextEditorLayout {
    static func wrappedRowCount(for line: String, contentWidth: Int, tabSize: Int = 4)
        -> Int
    {
        guard contentWidth > 0 else { return 1 }
        return wrappedRowStartColumns(for: line, contentWidth: contentWidth, tabSize: tabSize).count
    }

    static func totalWrappedRowCount(for editor: TextEditor, contentWidth: Int) -> Int {
        if let cache = wrapLayoutCache(for: editor, contentWidth: contentWidth) {
            return cache.totalRowCount
        }

        return (0 ..< editor.lineCount)
            .reduce(into: 0) { total, lineIndex in
                total += wrappedRowCount(
                    for: editor.line(at: lineIndex),
                    contentWidth: contentWidth,
                    tabSize: editor.tabSize
                )
            }
    }

    static func visualRowOffset(
        forLineOffset lineOffset: Int,
        editor: TextEditor,
        contentWidth: Int
    ) -> Int {
        guard editor.lineCount > 0 else { return 0 }

        let clampedLineOffset = min(max(0, lineOffset), max(0, editor.lineCount - 1))
        if let cache = wrapLayoutCache(for: editor, contentWidth: contentWidth),
            cache.visualOffsets.indices.contains(clampedLineOffset)
        {
            return cache.visualOffsets[clampedLineOffset]
        }

        var visualOffset = 0

        for lineIndex in 0 ..< clampedLineOffset {
            visualOffset += wrappedRowCount(
                for: editor.line(at: lineIndex),
                contentWidth: contentWidth,
                tabSize: editor.tabSize
            )
        }

        return visualOffset
    }

    static func lineOffset(
        forVisualRowOffset visualRowOffset: Int,
        editor: TextEditor,
        contentWidth: Int
    ) -> Int {
        lineAndWrapRowOffset(
            forVisualRowOffset: visualRowOffset,
            editor: editor,
            contentWidth: contentWidth
        )
        .0
    }

    static func lineAndWrapRowOffset(
        forVisualRowOffset visualRowOffset: Int,
        editor: TextEditor,
        contentWidth: Int
    ) -> (Int, Int) {
        guard editor.lineCount > 0 else { return (0, 0) }

        let resolvedVisualRowOffset = max(0, visualRowOffset)
        if let cache = wrapLayoutCache(for: editor, contentWidth: contentWidth) {
            var low = 0
            var high = cache.visualOffsets.count - 1

            while low <= high {
                let mid = (low + high) / 2
                if cache.visualOffsets[mid] <= resolvedVisualRowOffset {
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }

            let lineIndex = max(0, min(high, cache.visualOffsets.count - 1))
            let lineStart = cache.visualOffsets[lineIndex]
            let rowCount =
                cache.lineWrapCounts.indices.contains(lineIndex)
                ? cache.lineWrapCounts[lineIndex] : 1
            return (
                lineIndex,
                min(max(0, resolvedVisualRowOffset - lineStart), max(0, rowCount - 1))
            )
        }

        var currentVisualRow = 0

        for lineIndex in 0 ..< editor.lineCount {
            let line = editor.line(at: lineIndex)
            let rowCount = wrappedRowCount(
                for: line,
                contentWidth: contentWidth,
                tabSize: editor.tabSize
            )
            let nextVisualRow = currentVisualRow + rowCount
            if resolvedVisualRowOffset < nextVisualRow {
                return (lineIndex, resolvedVisualRowOffset - currentVisualRow)
            }
            currentVisualRow = nextVisualRow
        }

        return (max(0, editor.lineCount - 1), 0)
    }

    static func wrappedRowStartColumns(for line: String, contentWidth: Int, tabSize: Int = 4)
        -> [Int]
    {
        guard contentWidth > 0 else { return [0] }

        var starts = [0]
        var rowStartColumn = 0
        var currentRowWidth = 0

        for char in line {
            let absoluteColumn = rowStartColumn + currentRowWidth
            let width = displayWidth(of: char, atColumn: absoluteColumn, tabSize: tabSize)
            guard width > 0 else { continue }

            if currentRowWidth > 0, currentRowWidth + width > contentWidth {
                rowStartColumn += currentRowWidth
                starts.append(rowStartColumn)
                currentRowWidth = 0
            }

            currentRowWidth += width
        }

        return starts
    }

    static func wrappedRowPosition(
        forDisplayColumn displayColumn: Int,
        in line: String,
        contentWidth: Int,
        tabSize: Int = 4
    ) -> (row: Int, column: Int) {
        let rowStarts = wrappedRowStartColumns(
            for: line,
            contentWidth: contentWidth,
            tabSize: tabSize
        )
        let totalWidth = max(0, TextDisplayMetrics.displayWidth(of: line, tabSize: tabSize))
        let clampedDisplayColumn = max(0, displayColumn)

        for rowIndex in rowStarts.indices {
            let start = rowStarts[rowIndex]
            let end = rowIndex + 1 < rowStarts.count ? rowStarts[rowIndex + 1] : totalWidth
            if clampedDisplayColumn < end || rowIndex == rowStarts.count - 1 {
                return (rowIndex, clampedDisplayColumn - start)
            }
        }

        return (0, 0)
    }

    static func displayWidth(of char: Character, atColumn column: Int, tabSize: Int) -> Int {
        if char == "\t" {
            let ts = max(1, tabSize)
            return ts - (column % ts)
        }
        return UnicodeWidth.displayWidth(of: char)
    }

    static func wrapLayoutCache(for editor: TextEditor, contentWidth: Int)
        -> TextEditor.WrapLayoutCache?
    {
        guard let cache = editor.wrapLayoutCache else { return nil }
        guard cache.contentWidth == contentWidth else { return nil }
        guard cache.tabSize == editor.tabSize else { return nil }
        guard cache.lineCount == editor.lineCount else { return nil }
        guard cache.lineWrapCounts.count == editor.lineCount else { return nil }
        guard cache.visualOffsets.count == editor.lineCount else { return nil }
        return cache
    }
}
