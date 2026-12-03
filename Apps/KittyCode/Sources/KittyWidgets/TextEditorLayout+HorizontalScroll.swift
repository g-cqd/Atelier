import TerminalKitText

// MARK: - Horizontal Scroll

extension TextEditorLayout {
    public static func horizontalScrollMetrics(for editor: TextEditor, maxLineWidth: Int)
        -> ScrollMetrics
    {
        let contentWidth = max(1, maxLineWidth + 1)
        return ScrollMetrics(
            contentLength: contentWidth,
            viewportLength: 1,  // computed per-rect below
            offset: editor.horizontalScrollOffset
        )
    }

    public static func needsHorizontalScrollIndicator(
        for editor: TextEditor,
        in rect: Rect,
        maxLineWidth: Int
    ) -> Bool {
        guard editor.showsHorizontalScrollIndicator, !editor.wrapLines else { return false }
        guard rect.width > 0, rect.height > 1 else { return false }
        let gutterW = gutterWidth(for: editor)
        let vsiW = verticalScrollIndicatorWidth(for: editor, in: rect)
        let availWidth = max(0, rect.width - gutterW - vsiW)
        return maxLineWidth + 1 > availWidth
    }

    public static func horizontalScrollIndicatorRect(
        for editor: TextEditor,
        in rect: Rect,
        maxLineWidth: Int
    ) -> Rect? {
        guard needsHorizontalScrollIndicator(for: editor, in: rect, maxLineWidth: maxLineWidth)
        else { return nil }
        let gutterW = gutterWidth(for: editor)
        let vsiW = verticalScrollIndicatorWidth(for: editor, in: rect)
        let trackWidth = max(0, rect.width - gutterW - vsiW)
        guard trackWidth > 0 else { return nil }
        return Rect(x: rect.x + gutterW, y: rect.maxY - 1, width: trackWidth, height: 1)
    }

    public static func horizontalScrollMetrics(
        for editor: TextEditor,
        in rect: Rect,
        maxLineWidth: Int
    ) -> ScrollMetrics {
        let gutterW = gutterWidth(for: editor)
        let vsiW = verticalScrollIndicatorWidth(for: editor, in: rect)
        let availWidth = max(0, rect.width - gutterW - vsiW)
        let contentLength = max(1, maxLineWidth + 1)
        return ScrollMetrics(
            contentLength: contentLength,
            viewportLength: availWidth,
            offset: editor.horizontalScrollOffset,
            maxOffset: max(0, contentLength - availWidth)
        )
    }
}
