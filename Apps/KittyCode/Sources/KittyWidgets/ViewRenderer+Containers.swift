import Foundation
import KittySyntax
import TerminalKitCodecs
import TerminalKitRender
import TerminalKitText

extension ViewRenderer {
    private static func renderScrollView(
        _ scrollView: any _ScrollViewProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        guard !rect.isEmpty else { return }

        let metrics = ScrollMetrics(
            contentLength: scrollView.contentHeight,
            viewportLength: rect.height,
            offset: scrollView.scrollOffset
        )

        if metrics.isScrollable, rect.width > 1 {
            let contentRect = Rect(
                x: rect.x,
                y: rect.y,
                width: rect.width - 1,
                height: rect.height
            )
            scrollView.contentView.render(to: &buffer, in: contentRect, context: context)

            let indicatorRect = Rect(
                x: rect.maxX - 1,
                y: rect.y,
                width: 1,
                height: rect.height
            )
            VerticalScrollIndicator(
                metrics: metrics,
                style: scrollView.scrollViewStyle.indicatorStyle
            )
            .render(to: &buffer, in: indicatorRect, context: context)
        } else {
            scrollView.contentView.render(to: &buffer, in: rect, context: context)
        }
    }

    private static func renderTree(
        _ tree: any _TreeViewProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let rows = tree.rowsForRendering
        let normalStyle = context.applyTo(tree.normalStyle)
        let metrics = ScrollMetrics(
            contentLength: rows.count,
            viewportLength: rect.height,
            offset: tree.scrollOffset,
            maxOffset: max(0, rows.count - 1)
        )
        let showIndicator =
            tree.showsVerticalScrollIndicator && rect.width > 0 && rows.count > rect.height
        let contentWidth = max(0, rect.width - (showIndicator ? 1 : 0))

        guard !rows.isEmpty else {
            fillRect(into: &buffer, in: rect, style: normalStyle)
            return
        }

        let start = max(0, min(tree.scrollOffset, rows.count))
        let visibleCount = min(rect.height, rows.count - start)
        let indentWidth = max(0, tree.indentWidth)

        for offset in 0 ..< visibleCount {
            let row = rows[start + offset]
            let baseStyle = row.index == tree.selectedIndex ? tree.selectedStyle : row.style
            let style = context.applyTo(baseStyle)
            let indent = String(repeating: " ", count: row.depth * indentWidth)
            let labelText = indent + row.icon + row.label
            let line = String(labelText.prefix(contentWidth))
            fillRow(
                into: &buffer,
                row: rect.y + offset,
                col: rect.x,
                width: rect.width,
                style: style
            )
            buffer.write(line, row: rect.y + offset, col: rect.x, style: style)

            if !row.suffix.isEmpty {
                let suffixLen = row.suffix.count
                let labelLen = line.count
                let suffixCol = rect.x + contentWidth - suffixLen - 1
                if suffixCol > rect.x + labelLen {
                    let resolvedSuffixStyle = context.applyTo(row.suffixStyle)
                    buffer.write(
                        " " + row.suffix,
                        row: rect.y + offset,
                        col: suffixCol,
                        style: resolvedSuffixStyle
                    )
                }
            }
        }

        if visibleCount < rect.height {
            for offset in visibleCount ..< rect.height {
                fillRow(
                    into: &buffer,
                    row: rect.y + offset,
                    col: rect.x,
                    width: rect.width,
                    style: normalStyle
                )
            }
        }

        if showIndicator {
            VerticalScrollIndicator(
                metrics: metrics,
                style: tree.scrollIndicatorStyle
            )
            .render(
                to: &buffer,
                in: Rect(x: rect.maxX - 1, y: rect.y, width: 1, height: rect.height),
                context: context
            )
        }
    }

    static func renderGeneric<V: View>(
        _ view: V,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        if let scrollView = view as? any _ScrollViewProtocol {
            renderScrollView(scrollView, into: &buffer, in: rect, context: context)
            return
        }

        if let tree = view as? any _TreeViewProtocol {
            renderTree(tree, into: &buffer, in: rect, context: context)
            return
        }

        if let conditional = view as? any _ConditionalViewProtocol {
            conditional.activeView.render(to: &buffer, in: rect, context: context)
            return
        }

        if let forEach = view as? any ForEachProtocol {
            renderForEach(forEach, into: &buffer, in: rect, context: context)
            return
        }

        if let modified = view as? any _ModifiedViewProtocol {
            if let region = _extractFocusRegion(from: view) {
                context.focusMap?.register(region, rect: rect)
            }
            let contentRect =
                (modified as? any _RectAdjustingModifierProtocol)
                .map { $0.adjustedRect(from: rect) } ?? rect
            let mergedContext = modified.modifiedContext(from: context)
            modified.contentView.render(to: &buffer, in: contentRect, context: mergedContext)
            return
        }

        if let stack = view as? any _StackViewProtocol {
            renderStack(stack, into: &buffer, in: rect, context: context)
            return
        }

        if let zstack = view as? any _ZStackProtocol {
            renderZStack(zstack, into: &buffer, in: rect, context: context)
            return
        }

        if let tuple = view as? any _TupleViewProtocol {
            renderTupleView(tuple, into: &buffer, in: rect, context: context)
            return
        }

        if let array = view as? any _ForEachArrayViewProtocol {
            renderTupleView(array, into: &buffer, in: rect, context: context)
            return
        }

        if V.Body.self != Never.self {
            let body = view.body
            render(body, into: &buffer, in: rect, context: context)
        }
    }

    private static func renderForEach(
        _ forEach: any ForEachProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let children = forEach.childViews
        guard !children.isEmpty else { return }

        let rowHeight = children.count > 0 ? rect.height / children.count : 0
        var currentY = rect.y
        for (index, child) in children.enumerated() {
            let isLast = index == children.count - 1
            let height = isLast ? rect.maxY - currentY : rowHeight
            guard height > 0 else { continue }
            let childRect = Rect(x: rect.x, y: currentY, width: rect.width, height: height)
            if let region = _extractFocusRegion(from: child) {
                context.focusMap?.register(region, rect: childRect)
            }
            child.render(to: &buffer, in: childRect, context: context)
            currentY += height
        }
    }

    private static func renderTupleView(
        _ tuple: any _TupleViewProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        for child in tuple.childViews {
            if let region = _extractFocusRegion(from: child) {
                context.focusMap?.register(region, rect: rect)
            }
            child.render(to: &buffer, in: rect, context: context)
        }
    }

    private static func renderZStack(
        _ zstack: any _ZStackProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        for child in zstack.childViews {
            child.render(to: &buffer, in: rect, context: context)
        }
    }

    private static func renderStack(
        _ stack: any _StackViewProtocol,
        into buffer: inout ScreenBuffer,
        in rect: Rect,
        context: RenderContext
    ) {
        let children = stack.childViews
        guard !children.isEmpty else { return }

        if children.count == 1 {
            children[0].render(to: &buffer, in: rect, context: context)
            return
        }

        let isVertical = stack.axis == .vertical
        let dimensions = children.map { child -> LayoutDimension in
            _extractLayoutDimension(from: child, axis: isVertical ? .vertical : .horizontal)
        }

        let segments = StackLayout.distribute(
            dimensions: dimensions,
            available: isVertical ? rect.height : rect.width,
            spacing: stack.spacing
        )

        for (child, segment) in zip(children, segments) {
            let childRect: Rect
            switch stack.axis {
                case .vertical:
                    childRect = Rect(
                        x: rect.x,
                        y: rect.y + segment.offset,
                        width: rect.width,
                        height: segment.length
                    )
                case .horizontal:
                    childRect = Rect(
                        x: rect.x + segment.offset,
                        y: rect.y,
                        width: segment.length,
                        height: rect.height
                    )
            }

            guard !childRect.isEmpty else { continue }

            // Register focus region if present (walks nested modifiers)
            if let region = _extractFocusRegion(from: child) {
                context.focusMap?.register(region, rect: childRect)
            }

            child.render(to: &buffer, in: childRect, context: context)
        }
    }
}

private enum _StackAxis {
    case vertical
    case horizontal
}

private protocol _TupleViewProtocol {
    var childViews: [any View] { get }
}

private protocol _ForEachArrayViewProtocol: _TupleViewProtocol {}

private protocol _ConditionalViewProtocol {
    var activeView: any View { get }
}

private protocol _ModifiedViewProtocol {
    var contentView: any View { get }
    func modifiedContext(from context: RenderContext) -> RenderContext
}

private protocol _StackViewProtocol {
    var axis: _StackAxis { get }
    var childViews: [any View] { get }
    var spacing: Int { get }
}

private protocol _ZStackProtocol {
    var childViews: [any View] { get }
}

private protocol _ScrollViewProtocol {
    var contentView: any View { get }
    var contentHeight: Int { get }
    var scrollOffset: Int { get }
    var scrollViewStyle: ScrollViewStyle { get }
}

private struct _TreeRow: Sendable {
    let depth: Int
    let icon: String
    let label: String
    let index: Int
    let style: Style
    let suffix: String
    let suffixStyle: Style
}

private protocol _TreeViewProtocol {
    var rowsForRendering: [_TreeRow] { get }
    var rowCount: Int { get }
    var normalStyle: Style { get }
    var selectedStyle: Style { get }
    var selectedIndex: Int { get }
    var indentWidth: Int { get }
    var scrollOffset: Int { get }
    var showsVerticalScrollIndicator: Bool { get }
    var scrollIndicatorStyle: VerticalScrollIndicatorStyle { get }
}

private protocol _RectAdjustingModifierProtocol {
    func adjustedRect(from rect: Rect) -> Rect
}

private protocol _LayoutDimensionProvider {
    var layoutDimension: (width: LayoutDimension?, height: LayoutDimension?) { get }
}

private protocol _FocusRegionProvider {
    var focusRegion: FocusRegion { get }
}

private func _extractFocusRegion(from view: any View) -> FocusRegion? {
    if let provider = view as? any _FocusRegionProvider {
        return provider.focusRegion
    }
    if let modified = view as? any _ModifiedViewProtocol {
        return _extractFocusRegion(from: modified.contentView)
    }
    return nil
}

private func _extractLayoutDimension(from view: any View, axis: Axis) -> LayoutDimension {
    if let provider = view as? any _LayoutDimensionProvider {
        let dims = provider.layoutDimension
        switch axis {
            case .horizontal:
                if let w = dims.width { return w }
            case .vertical:
                if let h = dims.height { return h }
        }
    }
    if let spacer = view as? Spacer {
        return .flexible(min: spacer.minLength)
    }
    if let sep = view as? Separator {
        switch axis {
            case .horizontal:
                return sep.axis == .vertical ? .fixed(1) : .flexible(min: 0)
            case .vertical:
                return sep.axis == .horizontal ? .fixed(1) : .flexible(min: 0)
        }
    }
    // Walk through non-frame modifiers to find inner frame/spacer/separator
    if let modified = view as? any _ModifiedViewProtocol {
        return _extractLayoutDimension(from: modified.contentView, axis: axis)
    }
    return .flexible(min: 0)
}

extension ModifiedView: _LayoutDimensionProvider where Modifier == FrameModifier {
    fileprivate var layoutDimension: (width: LayoutDimension?, height: LayoutDimension?) {
        (width: modifier.width, height: modifier.height)
    }
}

extension ModifiedView: _RectAdjustingModifierProtocol where Modifier == PaddingModifier {
    fileprivate func adjustedRect(from rect: Rect) -> Rect {
        let insets = modifier.insets
        let x = rect.x + insets.left
        let y = rect.y + insets.top
        let width = max(0, rect.width - insets.left - insets.right)
        let height = max(0, rect.height - insets.top - insets.bottom)
        return Rect(x: x, y: y, width: width, height: height)
    }
}

extension ModifiedView: _FocusRegionProvider where Modifier == FocusRegionModifier {
    fileprivate var focusRegion: FocusRegion { modifier.region }
}

private func _childViews<Content: View>(from content: Content) -> [any View] {
    if let tuple = content as? any _TupleViewProtocol {
        return tuple.childViews
    }
    return [content]
}

extension TupleView: _TupleViewProtocol {
    fileprivate var childViews: [any View] { _children }
}

extension ForEachArrayView: _ForEachArrayViewProtocol {
    fileprivate var childViews: [any View] { views }
}

extension ConditionalView: _ConditionalViewProtocol {
    fileprivate var activeView: any View {
        switch self {
            case .first(let view):
                view
            case .second(let view):
                view
        }
    }
}

extension ModifiedView: _ModifiedViewProtocol {
    fileprivate var contentView: any View { content }

    fileprivate func modifiedContext(from context: RenderContext) -> RenderContext {
        modifier.modifyContext(context)
    }
}

extension VStack: _StackViewProtocol {
    fileprivate var axis: _StackAxis { .vertical }
    fileprivate var childViews: [any View] { _childViews(from: content) }
}

extension HStack: _StackViewProtocol {
    fileprivate var axis: _StackAxis { .horizontal }
    fileprivate var childViews: [any View] { _childViews(from: content) }
}

extension ZStack: _ZStackProtocol {
    fileprivate var childViews: [any View] { _childViews(from: content) }
}

extension TreeView: _TreeViewProtocol {
    fileprivate var rowsForRendering: [_TreeRow] {
        visibleRows()
            .map { row in
                let icon: String
                if row.node.isLeaf {
                    icon = style.leafIcon
                } else if row.node.isExpanded {
                    icon = style.expandedIcon
                } else {
                    icon = style.collapsedIcon
                }

                return _TreeRow(
                    depth: row.depth,
                    icon: icon,
                    label: label(row.node.value),
                    index: row.index,
                    style: rowStyle(row.node.value),
                    suffix: rowSuffix(row.node.value),
                    suffixStyle: rowSuffixStyle(row.node.value)
                )
            }
    }

    fileprivate var rowCount: Int {
        rowsForRendering.count
    }

    fileprivate var normalStyle: Style { style.normalStyle }
    fileprivate var selectedStyle: Style { style.selectedStyle }
    fileprivate var indentWidth: Int { style.indent }
    fileprivate var scrollIndicatorStyle: VerticalScrollIndicatorStyle {
        style.scrollIndicatorStyle
    }
}

extension ScrollView: _ScrollViewProtocol {
    fileprivate var contentView: any View { content }
    fileprivate var scrollViewStyle: ScrollViewStyle { style }
}
