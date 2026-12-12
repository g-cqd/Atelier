import Foundation
import KittySyntax
import TerminalKitCodecs
import TerminalKitRender
import TerminalKitText

extension ViewRenderer {
    struct EditorRenderMetrics {
        let editorStyle: Style
        let lineNumberStyle: Style
        let currentLineStyle: Style
        let gutterWidth: Int
        let gutterDecorationWidth: Int
        let lineNumberColumnWidth: Int
        let contentWidth: Int
        let contentMaxX: Int
    }

    static func renderTextEditor(
        _ editor: TextEditor,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard rect.height > 0 else { return }
        let gutterWidth = TextEditorLayout.gutterWidth(for: editor)
        let contentWidth = TextEditorLayout.contentWidth(for: editor, in: rect)
        let metrics = EditorRenderMetrics(
            editorStyle: context.applyTo(editor.editorStyle),
            lineNumberStyle: context.applyTo(editor.lineNumberStyle),
            currentLineStyle: context.applyTo(editor.currentLineStyle),
            gutterWidth: gutterWidth,
            gutterDecorationWidth: TextEditorLayout.gutterDecorationWidth(for: editor),
            lineNumberColumnWidth: TextEditorLayout.lineNumberColumnWidth(for: editor),
            contentWidth: contentWidth,
            contentMaxX: rect.x + gutterWidth + contentWidth
        )

        if editor.wrapLines {
            renderWrappedTextEditor(editor, metrics: metrics, into: &buffer, in: rect, context: context)
            return
        }
        renderUnwrappedTextEditor(editor, metrics: metrics, into: &buffer, in: rect, context: context)
    }

    private static func renderWrappedTextEditor(
        _ editor: TextEditor,
        metrics: EditorRenderMetrics,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        var screenRow = 0
        let firstLine = max(0, min(editor.scrollOffset, editor.lineCount))
        var lineIndex = firstLine
        while screenRow < rect.height && lineIndex < editor.lineCount {
            renderWrappedDocumentLine(
                editor,
                lineIndex: lineIndex,
                firstWrapRow: lineIndex == firstLine ? editor.wrapRowOffset : 0,
                metrics: metrics,
                screenRow: &screenRow,
                into: &buffer,
                in: rect
            )
            lineIndex += 1
        }
        while screenRow < rect.height {
            renderEmptyEditorRow(metrics: metrics, into: &buffer, row: rect.y + screenRow, rect: rect)
            screenRow += 1
        }
        renderVerticalEditorScrollbar(editor, into: &buffer, in: rect, context: context)
    }

    // swiftlint:disable:next function_parameter_count
    private static func renderWrappedDocumentLine(
        _ editor: TextEditor,
        lineIndex: Int,
        firstWrapRow: Int,
        metrics: EditorRenderMetrics,
        screenRow: inout Int,
        into buffer: inout ScreenBuffer,
        in rect: Rect
    ) {
        let spans = editor.spans(at: lineIndex)
        let line = editor.line(at: lineIndex)
        let rowStarts = TextEditorLayout.wrappedRowStartColumns(
            for: line,
            contentWidth: max(1, metrics.contentWidth),
            tabSize: editor.tabSize
        )
        let totalWidth = max(1, TextDisplayMetrics.displayWidth(of: line, tabSize: editor.tabSize))
        let lineOverlay = editor.lineStyleOverlays[lineIndex]
        let isCurrentLine = lineIndex == editor.cursorRow
        let resolvedEditor = resolvedLineStyle(
            from: metrics.editorStyle,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: metrics.currentLineStyle
        )
        let resolvedLineNumber = resolvedLineStyle(
            from: metrics.lineNumberStyle,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: metrics.currentLineStyle
        )

        for wrapRow in firstWrapRow ..< rowStarts.count where screenRow < rect.height {
            let row = rect.y + screenRow
            if isCurrentLine || lineOverlay != nil {
                fillRow(into: &buffer, row: row, col: rect.x, width: rect.width, style: resolvedEditor)
            }
            renderWrappedGutter(
                editor,
                lineIndex: lineIndex,
                isFirstWrapRow: wrapRow == 0,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                metrics: metrics,
                resolvedLineNumber: resolvedLineNumber,
                into: &buffer,
                row: row,
                rect: rect
            )
            let segStart = rowStarts[wrapRow]
            let segEnd = wrapRow + 1 < rowStarts.count ? rowStarts[wrapRow + 1] : totalWidth
            renderWrappedSegment(
                spans: spans,
                segStart: segStart,
                segEnd: segEnd,
                isLastWrapRow: wrapRow == rowStarts.count - 1,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                editor: editor,
                lineHighlights: editor.highlights[lineIndex],
                metrics: metrics,
                resolvedEditor: resolvedEditor,
                into: &buffer,
                row: row,
                rect: rect
            )
            screenRow += 1
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func renderWrappedGutter(
        _ editor: TextEditor,
        lineIndex: Int,
        isFirstWrapRow: Bool,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        metrics: EditorRenderMetrics,
        resolvedLineNumber: Style,
        into buffer: inout ScreenBuffer,
        row: Int,
        rect: Rect
    ) {
        guard metrics.gutterWidth > 0 else { return }
        guard isFirstWrapRow else {
            buffer.fill(
                row: row,
                col: rect.x,
                width: metrics.gutterWidth,
                height: 1,
                cell: Cell(character: " ", style: resolvedLineNumber)
            )
            return
        }
        renderLineGutter(
            editor,
            lineIndex: lineIndex,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            metrics: metrics,
            resolvedLineNumber: resolvedLineNumber,
            into: &buffer,
            row: row,
            rect: rect
        )
    }

    // swiftlint:disable:next function_parameter_count
    private static func renderWrappedSegment(
        spans: [StyledSpan],
        segStart: Int,
        segEnd: Int,
        isLastWrapRow: Bool,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        editor: TextEditor,
        lineHighlights: [TextHighlight]?,
        metrics: EditorRenderMetrics,
        resolvedEditor: Style,
        into buffer: inout ScreenBuffer,
        row: Int,
        rect: Rect
    ) {
        let wrapTabSize = max(1, editor.tabSize)
        let wsConfig = editor.whitespaceConfig
        var col = rect.x + metrics.gutterWidth
        var widthPos = 0
        var charIndex = 0
        var isLeading = true

        spanLoop: for span in spans {
            for char in span.text {
                let resolved = resolveDisplayChar(
                    char,
                    spanStyle: span.style,
                    xPos: widthPos,
                    tabSize: wrapTabSize,
                    charIndex: charIndex,
                    highlights: lineHighlights,
                    whitespaceConfig: wsConfig,
                    isLeading: &isLeading
                )
                if widthPos < segStart {
                    widthPos += resolved.width
                    charIndex += 1
                    continue
                }
                if widthPos >= segEnd { break spanLoop }
                if col < metrics.contentMaxX {
                    var style = resolvedLineStyle(
                        from: resolved.style,
                        lineOverlay: lineOverlay,
                        isCurrentLine: isCurrentLine,
                        currentLineStyle: metrics.currentLineStyle
                    )
                    style = resolveHighlightStyle(for: charIndex, highlights: lineHighlights, base: style)
                    renderCharacter(
                        resolved.char,
                        width: resolved.width,
                        isControl: resolved.isControl,
                        into: &buffer,
                        row: row,
                        col: &col,
                        maxCol: metrics.contentMaxX,
                        style: style
                    )
                }
                widthPos += resolved.width
                charIndex += 1
            }
        }

        if isLastWrapRow {
            renderTrailingLineBreakIfNeeded(
                charIndex: charIndex,
                highlights: lineHighlights,
                whitespaceConfig: wsConfig,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: metrics.currentLineStyle,
                into: &buffer,
                row: row,
                col: &col,
                maxCol: metrics.contentMaxX
            )
        }
        while col < metrics.contentMaxX {
            buffer[row, col] = Cell(character: " ", style: resolvedEditor)
            col += 1
        }
    }

    private static func renderUnwrappedTextEditor(
        _ editor: TextEditor,
        metrics: EditorRenderMetrics,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let startLine = max(0, min(editor.scrollOffset, editor.lineCount))
        let endLine = min(editor.lineCount, startLine + rect.height)

        for rowOffset in 0 ..< rect.height {
            let row = rect.y + rowOffset
            let lineIndex = startLine + rowOffset
            guard lineIndex < endLine else {
                renderEmptyEditorRow(metrics: metrics, into: &buffer, row: row, rect: rect)
                continue
            }

            let lineOverlay = editor.lineStyleOverlays[lineIndex]
            let isCurrentLine = lineIndex == editor.cursorRow
            let resolvedEditor = resolvedLineStyle(
                from: metrics.editorStyle,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: metrics.currentLineStyle
            )
            let resolvedLineNumber = resolvedLineStyle(
                from: metrics.lineNumberStyle,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: metrics.currentLineStyle
            )
            if isCurrentLine || lineOverlay != nil {
                fillRow(into: &buffer, row: row, col: rect.x, width: rect.width, style: resolvedEditor)
            }
            if metrics.gutterWidth > 0 {
                renderLineGutter(
                    editor,
                    lineIndex: lineIndex,
                    lineOverlay: lineOverlay,
                    isCurrentLine: isCurrentLine,
                    metrics: metrics,
                    resolvedLineNumber: resolvedLineNumber,
                    into: &buffer,
                    row: row,
                    rect: rect
                )
            }
            renderStyledLine(
                spans: editor.spans(at: lineIndex),
                into: &buffer,
                row: row,
                col: rect.x + metrics.gutterWidth,
                availWidth: metrics.contentWidth,
                hScrollOffset: editor.horizontalScrollOffset,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                editorStyle: metrics.editorStyle,
                currentLineStyle: metrics.currentLineStyle,
                whitespaceConfig: editor.whitespaceConfig,
                tabSize: editor.tabSize,
                highlights: editor.highlights[lineIndex]
            )
        }

        renderVerticalEditorScrollbar(editor, into: &buffer, in: rect, context: context)
        renderHorizontalEditorScrollbar(editor, into: &buffer, in: rect, context: context)
    }

    // swiftlint:disable:next function_parameter_count
    private static func renderLineGutter(
        _ editor: TextEditor,
        lineIndex: Int,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        metrics: EditorRenderMetrics,
        resolvedLineNumber: Style,
        into buffer: inout ScreenBuffer,
        row: Int,
        rect: Rect
    ) {
        renderGutterDecoration(
            resolvedGutterDecoration(
                editor.gutterDecorations[lineIndex],
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: metrics.currentLineStyle
            ),
            into: &buffer,
            row: row,
            col: rect.x,
            width: metrics.gutterDecorationWidth,
            fallbackStyle: resolvedLineNumber
        )
        if metrics.lineNumberColumnWidth > 0 {
            buffer.write(
                formattedLineNumber(lineIndex + 1, width: metrics.lineNumberColumnWidth - 1) + " ",
                row: row,
                col: rect.x + metrics.gutterDecorationWidth,
                style: resolvedLineNumber
            )
        }
    }

    private static func renderEmptyEditorRow(
        metrics: EditorRenderMetrics,
        into buffer: inout ScreenBuffer,
        row: Int,
        rect: Rect
    ) {
        if metrics.gutterWidth > 0 {
            renderGutterDecoration(
                nil,
                into: &buffer,
                row: row,
                col: rect.x,
                width: metrics.gutterDecorationWidth,
                fallbackStyle: metrics.lineNumberStyle
            )
            if metrics.lineNumberColumnWidth > 0 {
                buffer.write("~", row: row, col: rect.x + metrics.gutterDecorationWidth, style: metrics.lineNumberStyle)
                if metrics.lineNumberColumnWidth > 1 {
                    buffer.fill(
                        row: row,
                        col: rect.x + metrics.gutterDecorationWidth + 1,
                        width: metrics.lineNumberColumnWidth - 1,
                        height: 1,
                        cell: Cell(character: " ", style: metrics.lineNumberStyle)
                    )
                }
            }
        }
        if metrics.contentWidth > 0 {
            buffer.fill(
                row: row,
                col: rect.x + metrics.gutterWidth,
                width: metrics.contentWidth,
                height: 1,
                cell: Cell(character: " ", style: metrics.editorStyle)
            )
        }
    }

    private static func renderVerticalEditorScrollbar(
        _ editor: TextEditor,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        if let indicatorRect = TextEditorLayout.verticalScrollIndicatorRect(for: editor, in: rect) {
            VerticalScrollIndicator(
                metrics: TextEditorLayout.verticalScrollMetrics(for: editor, in: rect),
                style: editor.verticalScrollIndicatorStyle
            )
            .render(to: &buffer, in: indicatorRect, context: context)
        }
    }

    private static func renderHorizontalEditorScrollbar(
        _ editor: TextEditor,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard editor.showsHorizontalScrollIndicator, !editor.wrapLines,
            let hRect = TextEditorLayout.horizontalScrollIndicatorRect(
                for: editor,
                in: rect,
                maxLineWidth: editor.maxLineWidth
            )
        else { return }
        let hMetrics = TextEditorLayout.horizontalScrollMetrics(
            for: editor,
            in: rect,
            maxLineWidth: editor.maxLineWidth
        )
        HorizontalScrollIndicator(metrics: hMetrics, style: editor.horizontalScrollIndicatorStyle)
            .render(to: &buffer, in: hRect, context: context)
    }
}
