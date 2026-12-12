import Foundation
import KittySyntax
import TerminalKitCodecs
public import TerminalKitRender
import TerminalKitText

public enum ViewRenderer {
    /// Render a view into a buffer region.
    public static func render<V: View>(
        _ view: V,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext = RenderContext()
    ) {
        guard !rect.isEmpty else { return }

        switch view {
            case let text as Text:
                renderText(text, into: &buffer, in: rect, context: context)
            case let styled as StyledTextView:
                renderStyledText(styled, into: &buffer, in: rect, context: context)
            case let status as StatusBar:
                renderStatusBar(status, into: &buffer, in: rect, context: context)
            case let indicator as VerticalScrollIndicator:
                renderVerticalScrollIndicator(indicator, into: &buffer, in: rect, context: context)
            case let hIndicator as HorizontalScrollIndicator:
                renderHorizontalScrollIndicator(hIndicator, into: &buffer, in: rect, context: context)
            case let editor as TextEditor:
                renderTextEditor(editor, into: &buffer, in: rect, context: context)
            case let list as ListView:
                renderListView(list, into: &buffer, in: rect, context: context)
            case let centered as CenteredText:
                renderCenteredText(centered, into: &buffer, in: rect, context: context)
            case let activityBar as ActivityBar:
                activityBar.render(to: &buffer, in: rect)
            case let tabRibbon as TabRibbon:
                tabRibbon.render(to: &buffer, in: rect)
            case let spacer as Spacer:
                _ = spacer  // no-op: spacer just occupies space
            case let separator as Separator:
                renderSeparator(separator, into: &buffer, in: rect, context: context)
            case is EmptyView:
                break
            default:
                renderGeneric(view, into: &buffer, in: rect, context: context)
        }
    }

    // MARK: - Leaf Renderers

    private static func renderText(
        _ text: Text,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let style = context.applyTo(text.style)
        fillRow(into: &buffer, row: rect.y, col: rect.x, width: rect.width, style: style)
        buffer.write(
            String(text.content.prefix(rect.width)),
            row: rect.y,
            col: rect.x,
            style: style
        )
    }

    private static func renderStyledText(
        _ view: StyledTextView,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        fillRow(
            into: &buffer,
            row: rect.y,
            col: rect.x,
            width: rect.width,
            style: context.applyTo(.default)
        )
        var col = rect.x
        let maxCol = rect.x + rect.width
        for span in view.spans {
            let style = context.applyTo(span.style)
            for char in span.text {
                let w = UnicodeWidth.displayWidth(of: char)
                guard col + w <= maxCol else { return }
                if w == 2 {
                    buffer[rect.y, col] = Cell(character: char, style: style, width: 2)
                    buffer[rect.y, col + 1] = Cell(character: "\0", style: style, width: 0)
                    col += 2
                } else if w == 1 {
                    buffer[rect.y, col] = Cell(character: char, style: style)
                    col += 1
                }
            }
        }
    }

    private static func renderStatusBar(
        _ bar: StatusBar,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let style = context.applyTo(bar.style)
        let rendered = bar.render(width: rect.width)
        buffer.write(rendered, row: rect.y, col: rect.x, style: style)
    }

    private static func renderSeparator(
        _ separator: Separator,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let style = context.applyTo(separator.style)
        let cell = Cell(character: separator.character, style: style)
        switch separator.axis {
            case .vertical:
                for row in rect.y ..< rect.maxY {
                    buffer[row, rect.x] = cell
                }
            case .horizontal:
                for col in rect.x ..< rect.maxX {
                    buffer[rect.y, col] = cell
                }
        }
    }

    private static func renderVerticalScrollIndicator(
        _ indicator: VerticalScrollIndicator,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard !rect.isEmpty else { return }

        let trackStyle = context.applyTo(indicator.style.trackStyle)
        let thumbStyle = context.applyTo(indicator.style.thumbStyle)
        buffer.fill(
            row: rect.y,
            col: rect.x,
            width: rect.width,
            height: rect.height,
            cell: Cell(character: indicator.style.trackCharacter, style: trackStyle)
        )

        if let thumbRect = VerticalScrollIndicatorLayout.thumbRect(for: indicator.metrics, in: rect) {
            buffer.fill(
                row: thumbRect.y,
                col: thumbRect.x,
                width: thumbRect.width,
                height: thumbRect.height,
                cell: Cell(character: indicator.style.thumbCharacter, style: thumbStyle)
            )
        }
    }

    private static func renderHorizontalScrollIndicator(
        _ indicator: HorizontalScrollIndicator,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard !rect.isEmpty else { return }

        let trackStyle = context.applyTo(indicator.style.trackStyle)
        let thumbStyle = context.applyTo(indicator.style.thumbStyle)
        buffer.fill(
            row: rect.y,
            col: rect.x,
            width: rect.width,
            height: rect.height,
            cell: Cell(character: indicator.style.trackCharacter, style: trackStyle)
        )

        if let thumbRect = HorizontalScrollIndicatorLayout.thumbRect(
            for: indicator.metrics,
            in: rect
        ) {
            for col in thumbRect.x ..< thumbRect.maxX {
                guard col >= rect.x, col < rect.maxX else { continue }
                buffer[thumbRect.y, col] = Cell(
                    character: indicator.style.thumbCharacter,
                    style: thumbStyle
                )
            }
        }
    }

    private static func renderListView(
        _ list: ListView,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard rect.width > 0, rect.height > 0 else { return }

        let normalStyle = context.applyTo(list.style.normalStyle)
        let selectedStyle = context.applyTo(list.style.selectedStyle)
        let showIndicator = list.showsVerticalScrollIndicator && list.items.count > rect.height
        let contentWidth = max(0, rect.width - (showIndicator ? 1 : 0))

        for row in 0 ..< rect.height {
            let itemIdx = list.scrollOffset + row
            let screenRow = rect.y + row

            guard itemIdx < list.items.count else {
                fillRow(
                    into: &buffer,
                    row: screenRow,
                    col: rect.x,
                    width: rect.width,
                    style: normalStyle
                )
                continue
            }

            let item = list.items[itemIdx]
            let isSelected = (itemIdx == list.selectedIndex)
            let rowStyle = isSelected ? selectedStyle : normalStyle

            let icon = item.icon
            let prefix = icon.isEmpty ? " " : " \(icon) "
            var label = prefix + item.label
            let indicatorCol = UnicodeWidth.displayWidth(of: label) + 1

            if !item.suffix.isEmpty {
                label += " \(item.suffix)"
            }
            if item.isDirty {
                label += " \(list.style.dirtyIndicator)"
            }
            let padded = String(label.prefix(contentWidth))
                .padding(
                    toLength: contentWidth,
                    withPad: " ",
                    startingAt: 0
                )

            fillRow(into: &buffer, row: screenRow, col: rect.x, width: rect.width, style: rowStyle)
            buffer.write(padded, row: screenRow, col: rect.x, style: rowStyle)

            if !item.suffix.isEmpty && indicatorCol < contentWidth {
                let suffixStyle = context.applyTo(item.suffixStyle)
                buffer.write(
                    item.suffix,
                    row: screenRow,
                    col: rect.x + indicatorCol,
                    style: suffixStyle
                )
            }
        }

        if showIndicator {
            let metrics = ScrollMetrics(
                contentLength: list.items.count,
                viewportLength: rect.height,
                offset: list.scrollOffset,
                maxOffset: max(0, list.items.count - 1)
            )
            VerticalScrollIndicator(
                metrics: metrics,
                style: list.style.scrollIndicatorStyle
            )
            .render(
                to: &buffer,
                in: Rect(x: rect.maxX - 1, y: rect.y, width: 1, height: rect.height),
                context: context
            )
        }
    }

    private static func renderCenteredText(
        _ centered: CenteredText,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard rect.width > 0, rect.height > 0 else { return }

        let bgStyle = context.applyTo(centered.backgroundStyle)
        let textStyle = context.applyTo(centered.style)
        let messageRow = rect.height / 2

        for row in 0 ..< rect.height {
            let screenRow = rect.y + row
            if row == messageRow {
                let leftPadding = max(0, (rect.width - centered.text.count) / 2)
                let line =
                    String(repeating: " ", count: leftPadding)
                    + centered.text
                    + String(
                        repeating: " ",
                        count: max(0, rect.width - leftPadding - centered.text.count)
                    )
                buffer.write(
                    String(line.prefix(rect.width)),
                    row: screenRow,
                    col: rect.x,
                    style: textStyle
                )
            } else {
                fillRow(
                    into: &buffer,
                    row: screenRow,
                    col: rect.x,
                    width: rect.width,
                    style: bgStyle
                )
            }
        }
    }
}
