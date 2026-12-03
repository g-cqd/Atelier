public import KittyWidgets
import KittyWorkspace
import TerminalKitCodecs
public import TerminalKitRender

public struct ShellLayoutRects {
    public var tabRibbon: Rect?
    public var activityBar: Rect?
    public var sidebar: Rect?
    public var separator: Rect?
    public var editor: Rect
    public var statusBar: Rect
}

@MainActor
public func computeShellLayout(state: EditorState, columns: Int, rows: Int) -> (
    rects: ShellLayoutRects, focusMap: FocusMap
) {
    let layout = LayoutMetrics(state: state, columns: columns, rows: rows)
    let collector = FocusMapCollector()

    let tabRect: Rect? =
        layout.showTabRibbon
        ? Rect(x: 0, y: 0, width: columns, height: 1)
        : nil

    let activityBarRect: Rect? =
        layout.activityBarWidth > 0
        ? Rect(x: 0, y: layout.contentStartRow, width: layout.activityBarWidth, height: layout.contentRows)
        : nil

    let sidebarRect: Rect? =
        layout.sidebarWidth > 0
        ? Rect(
            x: layout.activityBarWidth,
            y: layout.contentStartRow,
            width: layout.sidebarWidth,
            height: layout.contentRows
        )
        : nil

    let separatorRect: Rect? =
        layout.sidebarWidth > 0 && !state.usesPixelChrome
        ? Rect(
            x: layout.activityBarWidth + layout.sidebarWidth,
            y: layout.contentStartRow,
            width: 1,
            height: layout.contentRows
        )
        : nil

    let editorRect = Rect(
        x: layout.editorStart,
        y: layout.contentStartRow,
        width: layout.editorWidth,
        height: layout.contentRows
    )

    let statusBarRect = Rect(x: 0, y: rows - 1, width: columns, height: 1)

    // Build focus map
    if let r = tabRect {
        collector.register(.tabRibbon, rect: Rect(x: layout.editorStart, y: r.y, width: layout.editorWidth, height: 1))
    }
    if let r = activityBarRect { collector.register(.activityBar, rect: r) }
    if let r = sidebarRect {
        if state.activeSidebarPanel == .search {
            collector.register(.searchPanel, rect: r)
        } else {
            collector.register(.sidebar, rect: r)
        }
    }
    collector.register(.editor, rect: editorRect)
    collector.register(.statusBar, rect: statusBarRect)

    let rects = ShellLayoutRects(
        tabRibbon: tabRect,
        activityBar: activityBarRect,
        sidebar: sidebarRect,
        separator: separatorRect,
        editor: editorRect,
        statusBar: statusBarRect
    )

    return (rects: rects, focusMap: collector.build())
}

@MainActor
public func renderShellLayout(
    pipeline: RenderPipeline,
    state: EditorState,
    skipChromeSections: Bool = false
) {
    let cols = pipeline.columns
    let rows = pipeline.rows
    state.lastRenderColumns = cols
    state.lastRenderRows = rows
    let colorScheme = state.colorScheme
    guard cols > 0 && rows > 1 else { return }

    state.usesPixelChrome = pipeline.chrome != nil
    let (shellRects, focusMap) = computeShellLayout(state: state, columns: cols, rows: rows)
    state.focusMap = focusMap
    pipeline.chromeElements =
        state.usesPixelChrome
        ? pixelChromeLines(rects: shellRects, sidebarShown: shellRects.sidebar != nil, colorScheme: colorScheme)
            .map(ChromeElement.line)
        : []

    let layout = LayoutMetrics(state: state, columns: cols, rows: rows)
    guard layout.contentRows > 0 else { return }

    // Chrome repaints only when dirty; a content-only edit leaves the previous frame's chrome on screen.
    let renderChrome = !skipChromeSections
    // Search panel hosts the input cursor in the sidebar; if we're in that
    // mode, the sidebar must always paint so the cursor position is in sync.
    let mustRenderSidebar = state.activeSidebarPanel == .search && state.mode == .searchPanel

    if renderChrome, layout.showTabRibbon, let tabRect = shellRects.tabRibbon {
        renderTabRibbon(pipeline: pipeline, state: state, rect: tabRect, layout: layout)
    }

    // Activity bar
    if renderChrome, let abRect = shellRects.activityBar {
        renderActivityBar(
            pipeline: pipeline,
            state: state,
            rect: abRect,
            colorScheme: colorScheme
        )
    }

    // Sidebar panel
    var sidebarCursorPos: (row: Int, col: Int)?
    if renderChrome || mustRenderSidebar, let sidebarRect = shellRects.sidebar {
        sidebarCursorPos = renderSidebarPanel(pipeline: pipeline, state: state, rect: sidebarRect)
    }

    // Separator (decorative, only repainted with chrome)
    if renderChrome, let sepRect = shellRects.separator {
        for row in sepRect.y ..< sepRect.maxY {
            pipeline.buffer.write(
                "\u{2502}",
                row: row,
                col: sepRect.x,
                style: colorScheme.separator
            )
        }
    }

    // Editor
    let terminalCursorPos = renderEditorPanel(
        pipeline: pipeline,
        state: state,
        rect: shellRects.editor,
        colorScheme: colorScheme
    )

    // Status bar (chrome). Content-only edits leave it untouched.
    if renderChrome {
        let (left, right) =
            state.config.statusBar.show
            ? state.statusBarSegments(columns: cols, rows: rows) : ("", state.contextHintText ?? "")
        StatusBar(left: left, right: right, style: colorScheme.statusBar)
            .render(to: &pipeline.buffer, in: shellRects.statusBar)
    }

    let overlayCursorPos = renderOverlay(
        pipeline: pipeline,
        state: state,
        columns: cols,
        rows: rows,
        colorScheme: colorScheme
    )

    // The overlay's cursor, else the search panel's while it has the input, else the editor's.
    let cursor = overlayCursorPos ?? (state.mode == .searchPanel ? sidebarCursorPos : nil) ?? terminalCursorPos
    pipeline.cursorRow = cursor?.row
    pipeline.cursorCol = cursor?.col
}

/// The one-pixel lines drawn under the cells when pixel chrome is on: the pane separator along the editor's
/// left edge and the underline of the tab ribbon. Empty when the frame uses cell chrome.
@MainActor
func pixelChromeLines(rects: ShellLayoutRects, sidebarShown: Bool, colorScheme: EditorState.ColorScheme)
    -> [ChromeLine]
{
    let color = ColorRGB(colorScheme.separator.fg) ?? ColorRGB(r: 0x30, g: 0x36, b: 0x3d)
    var lines: [ChromeLine] = []
    if sidebarShown, rects.editor.width > 0, rects.editor.height > 0 {
        lines.append(
            ChromeLine(
                axis: .vertical,
                row: rects.editor.y,
                column: rects.editor.x,
                length: rects.editor.height,
                color: color
            )
        )
    }
    if let ribbon = rects.tabRibbon, rects.editor.height > 0 {
        lines.append(
            ChromeLine(
                axis: .horizontal,
                row: ribbon.maxY,
                column: rects.editor.x,
                length: rects.editor.width,
                color: color
            )
        )
    }
    if rects.statusBar.width > 0 {
        lines.append(
            ChromeLine(
                axis: .horizontal,
                row: rects.statusBar.y,
                column: 0,
                length: rects.statusBar.width,
                color: color
            )
        )
    }
    return lines
}

/// The tab ribbon across `rect`'s row, its tabs over the editor's columns, in the theme's tab colours.
@MainActor
private func renderTabRibbon(pipeline: RenderPipeline, state: EditorState, rect tabRect: Rect, layout: LayoutMetrics) {
    let theme = state.config.theme
    var tabStyle = TabRibbon.TabRibbonStyle()
    if let style = theme.resolvedStyle(theme.tabActiveForeground, bold: true) { tabStyle.activeStyle = style }
    if let style = theme.resolvedStyle(theme.tabInactiveForeground) { tabStyle.inactiveStyle = style }
    if let style = theme.resolvedStyle(theme.tabDirtyIndicator) { tabStyle.dirtyStyle = style }
    let ribbon = TabRibbon(
        tabs: state.tabRibbonTabs(),
        activeIndex: state.bufferManager.activeIndex,
        scrollOffset: state.tabScrollOffset,
        style: tabStyle
    )
    let tabBg = Cell(character: " ", style: tabStyle.inactiveStyle)
    pipeline.buffer.fill(row: tabRect.y, col: tabRect.x, width: pipeline.columns, height: 1, cell: tabBg)
    ribbon.render(
        to: &pipeline.buffer,
        in: Rect(x: layout.editorStart, y: tabRect.y, width: layout.editorWidth, height: 1)
    )
}

/// The sidebar's active panel in `rect`; the search panel's input cursor, when that panel is shown.
@MainActor
private func renderSidebarPanel(pipeline: RenderPipeline, state: EditorState, rect: Rect) -> (row: Int, col: Int)? {
    let colorScheme = state.colorScheme
    switch state.activeSidebarPanel {
        case .explorer:
            renderTreePanel(pipeline: pipeline, state: state, treeRect: rect, colorScheme: colorScheme)
            return nil
        case .openDocuments:
            renderOpenFilesPanel(pipeline: pipeline, state: state, rect: rect, colorScheme: colorScheme)
            return nil
        case .search:
            return renderSearchPanel(pipeline: pipeline, state: state, rect: rect, colorScheme: colorScheme)
    }
}
