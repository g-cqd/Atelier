import Foundation
import KittySyntax
import TerminalKitCodecs
import TerminalKitRender
import TerminalKitText

extension ViewRenderer {
    struct ResolvedDisplayChar {
        let char: Character
        let style: Style
        let width: Int
        let isControl: Bool
    }

    static func formattedLineNumber(_ lineNumber: Int, width: Int) -> String {
        let digits = String(lineNumber)
        let padding = String(repeating: " ", count: max(0, width - digits.count))
        return padding + digits + " "
    }

    static func renderGutterDecoration(
        _ decoration: TextEditor.GutterDecoration?,
        into buffer: inout ScreenBuffer,
        row: Int,
        col: Int,
        width: Int,
        fallbackStyle: Style
    ) {
        guard width > 0 else { return }

        buffer.fill(
            row: row,
            col: col,
            width: width,
            height: 1,
            cell: Cell(character: " ", style: fallbackStyle)
        )

        guard let decoration else { return }
        buffer[row, col] = Cell(character: decoration.symbol, style: decoration.style)
    }

    static func fillRect(
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        style: Style
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        buffer.fill(
            row: rect.y,
            col: rect.x,
            width: rect.width,
            height: rect.height,
            cell: Cell(character: " ", style: style)
        )
    }

    static func fillRow(
        into buffer: inout ScreenBuffer,
        row: Int,
        col: Int,
        width: Int,
        style: Style
    ) {
        guard width > 0 else { return }
        buffer.fill(
            row: row,
            col: col,
            width: width,
            height: 1,
            cell: Cell(character: " ", style: style)
        )
    }

    static func resolveHighlightStyle(
        for charIndex: Int,
        highlights: [TextHighlight]?,
        base: Style
    ) -> Style {
        guard let highlights, !highlights.isEmpty else { return base }
        var best: TextHighlight?
        for highlight in highlights where highlight.range.contains(charIndex) {
            if let current = best {
                if highlight.role > current.role { best = highlight }
            } else {
                best = highlight
            }
        }
        guard let winner = best else { return base }
        var style = base
        if winner.style.bg != .default { style.bg = winner.style.bg }
        if winner.style.fg != .default { style.fg = winner.style.fg }
        return style
    }

    static func isInSelection(charIndex: Int, highlights: [TextHighlight]?) -> Bool {
        guard let highlights else { return false }
        return highlights.contains { $0.role == .userSelection && $0.range.contains(charIndex) }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length

    // swiftlint:disable:next function_parameter_count
    static func resolveDisplayChar(
        _ char: Character,
        spanStyle: Style,
        xPos: Int,
        tabSize: Int,
        charIndex: Int,
        highlights: [TextHighlight]?,
        whitespaceConfig: WhitespaceRenderer.Config,
        isLeading: inout Bool
    ) -> ResolvedDisplayChar {
        var displayChar = char
        var charStyle = spanStyle
        var width = char == "\t" ? (tabSize - (xPos % tabSize)) : UnicodeWidth.displayWidth(of: char)

        if whitespaceConfig.isEnabledOrSelectionAware {
            let inSelection = isInSelection(charIndex: charIndex, highlights: highlights)
            let category = WhitespaceRenderer.classify(char, isLeading: isLeading)
            switch category {
                case .normal:
                    isLeading = false
                case .indentSpace, .indentTab:
                    if whitespaceConfig.shouldShowIndentation(inSelection: inSelection),
                        let glyph = WhitespaceRenderer.replacementGlyph(for: category)
                    {
                        displayChar = glyph
                        charStyle = whitespaceConfig.indentationStyle
                        if width == 0 { width = 1 }
                    }
                case .space:
                    if whitespaceConfig.shouldShowSpaces(inSelection: inSelection),
                        let glyph = WhitespaceRenderer.replacementGlyph(for: category)
                    {
                        displayChar = glyph
                        charStyle = whitespaceConfig.spaceStyle
                    }
                case .unexpectedInvisible:
                    if whitespaceConfig.showUnexpected,
                        let glyph = WhitespaceRenderer.replacementGlyph(for: category)
                    {
                        displayChar = glyph
                        charStyle = whitespaceConfig.unexpectedStyle
                        if width == 0 { width = 1 }
                    }
            }
        } else if char != " " && char != "\t" {
            isLeading = false
        }

        let isControl = isShownAsBlank(displayChar)
        if isControl {
            displayChar = " "
            if width == 0 { width = 1 }
        }
        return ResolvedDisplayChar(char: displayChar, style: charStyle, width: width, isControl: isControl)
    }

    // swiftlint:disable:next function_parameter_count
    static func renderTrailingLineBreakIfNeeded(
        charIndex: Int,
        highlights: [TextHighlight]?,
        whitespaceConfig: WhitespaceRenderer.Config,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        currentLineStyle: Style,
        into buffer: inout ScreenBuffer,
        row: Int,
        col: inout Int,
        maxCol: Int
    ) {
        guard col < maxCol else { return }
        let inSel = isInSelection(charIndex: charIndex, highlights: highlights)
        guard whitespaceConfig.shouldShowLineBreaks(inSelection: inSel) else { return }
        let lbStyle = resolvedLineStyle(
            from: whitespaceConfig.lineBreakStyle,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: currentLineStyle
        )
        buffer[row, col] = Cell(character: WhitespaceRenderer.lineBreakGlyph, style: lbStyle)
        col += 1
    }

    // swiftlint:disable:next function_parameter_count
    static func renderStyledLine(
        spans: [StyledSpan],
        into buffer: inout ScreenBuffer,
        row: Int,
        col: Int,
        availWidth: Int,
        hScrollOffset: Int,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        editorStyle: Style,
        currentLineStyle: Style,
        whitespaceConfig: WhitespaceRenderer.Config = .disabled,
        tabSize: Int = 4,
        highlights: [TextHighlight]? = nil
    ) {
        guard availWidth > 0 else { return }
        var state = StyledLineState(
            col: col,
            x: 0,
            isLeading: true,
            charIndex: 0,
            maxCol: col + availWidth,
            hScrollOffset: hScrollOffset,
            visibleEnd: hScrollOffset + availWidth,
            tabSize: max(1, tabSize),
            plainASCII: !whitespaceConfig.isEnabledOrSelectionAware,
            canShowLineBreak: whitespaceConfig.showLineBreaks || whitespaceConfig.selectionVisibility == .boundary
        )

        for span in spans {
            let shouldContinue = renderStyledSpan(
                span,
                state: &state,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: currentLineStyle,
                whitespaceConfig: whitespaceConfig,
                highlights: highlights,
                into: &buffer,
                row: row
            )
            if !shouldContinue { break }
        }

        renderTrailingLineBreakIfNeeded(
            charIndex: state.charIndex,
            highlights: highlights,
            whitespaceConfig: whitespaceConfig,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: currentLineStyle,
            into: &buffer,
            row: row,
            col: &state.col,
            maxCol: state.maxCol
        )
        let fillStyle = resolvedLineStyle(
            from: editorStyle,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: currentLineStyle
        )
        while state.col < state.maxCol {
            buffer[row, state.col] = Cell(character: " ", style: fillStyle)
            state.col += 1
        }
    }

    private struct StyledLineState {
        var col: Int
        var x: Int
        var isLeading: Bool
        var charIndex: Int
        let maxCol: Int
        let hScrollOffset: Int
        let visibleEnd: Int
        let tabSize: Int
        let plainASCII: Bool
        let canShowLineBreak: Bool
    }

    // swiftlint:disable:next function_parameter_count
    private static func renderStyledSpan(
        _ span: StyledSpan,
        state: inout StyledLineState,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        currentLineStyle: Style,
        whitespaceConfig: WhitespaceRenderer.Config,
        highlights: [TextHighlight]?,
        into buffer: inout ScreenBuffer,
        row: Int
    ) -> Bool {
        let text = span.text.utf8Span
        let bytes = text.span
        var characters = text.makeCharacterIterator()
        var offset = 0
        let spanStyle = resolvedLineStyle(
            from: span.style,
            lineOverlay: lineOverlay,
            isCurrentLine: isCurrentLine,
            currentLineStyle: currentLineStyle
        )
        while offset < bytes.count {
            if state.x >= state.visibleEnd && (!state.canShowLineBreak || state.col == state.maxCol) {
                return false
            }
            let byte = bytes[offset]
            let next = offset + 1
            if state.plainASCII, byte &- 0x20 < 0x5F, next == bytes.count || bytes[next] < 0x80 {
                if byte != 0x20 { state.isLeading = false }
                if state.x >= state.hScrollOffset && state.x < state.visibleEnd {
                    let style = resolveHighlightStyle(for: state.charIndex, highlights: highlights, base: spanStyle)
                    buffer[row, state.col] = Cell(character: Character(Unicode.Scalar(byte)), style: style)
                    state.col += 1
                }
                state.x += 1
                state.charIndex += 1
                offset = next
                continue
            }
            if characters.currentCodeUnitOffset != offset {
                characters.reset(roundingForwardsFrom: offset)
            }
            guard let char = characters.next() else { break }
            offset = characters.currentCodeUnitOffset
            let resolved = resolveDisplayChar(
                char,
                spanStyle: span.style,
                xPos: state.x,
                tabSize: state.tabSize,
                charIndex: state.charIndex,
                highlights: highlights,
                whitespaceConfig: whitespaceConfig,
                isLeading: &state.isLeading
            )
            if state.x >= state.hScrollOffset && state.x + resolved.width <= state.visibleEnd {
                var style = resolvedLineStyle(
                    from: resolved.style,
                    lineOverlay: lineOverlay,
                    isCurrentLine: isCurrentLine,
                    currentLineStyle: currentLineStyle
                )
                style = resolveHighlightStyle(for: state.charIndex, highlights: highlights, base: style)
                renderCharacter(
                    resolved.char,
                    width: resolved.width,
                    isControl: resolved.isControl,
                    into: &buffer,
                    row: row,
                    col: &state.col,
                    maxCol: state.maxCol,
                    style: style
                )
            }
            state.x += resolved.width
            state.charIndex += 1
        }
        return true
    }

    static func isShownAsBlank(_ char: Character) -> Bool {
        char != "\0" && ScreenBuffer.isControl(char)
    }

    // swiftlint:disable:next function_parameter_count
    static func renderCharacter(
        _ char: Character,
        width: Int,
        isControl: Bool,
        into buffer: inout ScreenBuffer,
        row: Int,
        col: inout Int,
        maxCol: Int,
        style: Style
    ) {
        guard col < maxCol else { return }

        if isControl && width > 1 {
            for _ in 0 ..< width where col < maxCol {
                buffer[row, col] = Cell(character: " ", style: style)
                col += 1
            }
            return
        }

        if width > 1 && UnicodeWidth.displayWidth(of: char) == 1 {
            buffer[row, col] = Cell(character: char, style: style)
            col += 1
            for _ in 1 ..< width where col < maxCol {
                buffer[row, col] = Cell(character: " ", style: style)
                col += 1
            }
            return
        }

        if width == 2 && col + 1 < maxCol {
            buffer[row, col] = Cell(character: char, style: style, width: 2)
            buffer[row, col + 1] = Cell(character: "\0", style: style, width: 0)
            col += 2
        } else if width == 1 {
            buffer[row, col] = Cell(character: char, style: style)
            col += 1
        }
    }

    static func resolvedGutterDecoration(
        _ decoration: TextEditor.GutterDecoration?,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        currentLineStyle: Style
    ) -> TextEditor.GutterDecoration? {
        guard let decoration else { return nil }
        return TextEditor.GutterDecoration(
            symbol: decoration.symbol,
            style: resolvedLineStyle(
                from: decoration.style,
                lineOverlay: lineOverlay,
                isCurrentLine: isCurrentLine,
                currentLineStyle: currentLineStyle
            )
        )
    }

    static func resolvedLineStyle(
        from base: Style,
        lineOverlay: TextStyleOverlay?,
        isCurrentLine: Bool,
        currentLineStyle: Style
    ) -> Style {
        var style = base
        if let lineOverlay {
            style = apply(lineOverlay: lineOverlay, to: style)
        }
        if isCurrentLine {
            style = apply(lineStyle: currentLineStyle, to: style)
        }
        return style
    }

    static func apply(lineStyle: Style, to base: Style) -> Style {
        var style = base
        if lineStyle.fg != .default {
            style.fg = lineStyle.fg
        }
        if lineStyle.bg != .default {
            style.bg = lineStyle.bg
        }
        if lineStyle.underlineColor != .default {
            style.underlineColor = lineStyle.underlineColor
        }
        style.bold = style.bold || lineStyle.bold
        style.dim = style.dim || lineStyle.dim
        style.italic = style.italic || lineStyle.italic
        if lineStyle.underline != .none {
            style.underline = lineStyle.underline
        }
        style.strikethrough = style.strikethrough || lineStyle.strikethrough
        style.inverse = style.inverse || lineStyle.inverse
        return style
    }

    static func apply(lineOverlay: TextStyleOverlay, to base: Style) -> Style {
        var style = base
        if let foreground = lineOverlay.foreground {
            style.fg = blendedColor(overlay: foreground, base: style.fg)
        }
        if let background = lineOverlay.background {
            style.bg = blendedColor(overlay: background, base: style.bg)
        }
        return style
    }

    static func blendedColor(overlay: ColorOverlay, base: Color) -> Color {
        let alpha = min(1, max(0, overlay.alpha))
        guard alpha > 0 else { return base }
        guard alpha < 1 else { return overlay.color }

        guard case .rgb(r: let overlayRed, g: let overlayGreen, b: let overlayBlue) = overlay.color
        else {
            return overlay.color
        }

        let (baseRed, baseGreen, baseBlue): (UInt8, UInt8, UInt8)
        if case .rgb(r: let r, g: let g, b: let b) = base {
            (baseRed, baseGreen, baseBlue) = (r, g, b)
        } else {
            (baseRed, baseGreen, baseBlue) = (0, 0, 0)
        }

        return .rgb(
            r: blendChannel(base: baseRed, overlay: overlayRed, alpha: alpha),
            g: blendChannel(base: baseGreen, overlay: overlayGreen, alpha: alpha),
            b: blendChannel(base: baseBlue, overlay: overlayBlue, alpha: alpha)
        )
    }

    static func blendChannel(base: UInt8, overlay: UInt8, alpha: Double) -> UInt8 {
        let baseComponent = Double(base) * (1 - alpha)
        let overlayComponent = Double(overlay) * alpha
        let blendedValue = Int((baseComponent + overlayComponent).rounded())
        let clampedValue = min(255, max(0, blendedValue))
        return UInt8(clampedValue)
    }
}
