import Foundation
import KittySearch
public import KittyWidgets
import TerminalKitCodecs
public import TerminalKitRender

@MainActor
public func renderSearchPanel(
    pipeline: RenderPipeline,
    state: EditorState,
    rect: Rect,
    colorScheme: EditorState.ColorScheme
) -> (row: Int, col: Int)? {
    guard rect.width > 0, rect.height > 0 else { return nil }

    let bgCell = Cell(character: " ", style: colorScheme.treeBg)
    pipeline.buffer.fill(
        row: rect.y,
        col: rect.x,
        width: rect.width,
        height: rect.height,
        cell: bgCell
    )

    var currentRow = rect.y
    var cursorPosition: (row: Int, col: Int)?

    // Row 0: Header with scope indicator
    let scopeLabel = state.searchTarget == .workspace ? "SEARCH (WORKSPACE)" : "SEARCH"
    pipeline.buffer.write(scopeLabel, row: currentRow, col: rect.x + 1, style: colorScheme.lineNumber)
    currentRow += 1

    // Row 1: Query input field; row 2 (optional): replace input field
    if currentRow < rect.y + rect.height {
        let focused = state.mode == .searchPanel && state.searchPanelFocus == .findField
        let field = InputField(prefix: "> ", text: state.inFileSearch?.query ?? "", focused: focused)
        cursorPosition = field.draw(at: currentRow, in: rect, pipeline: pipeline, colorScheme: colorScheme)
        currentRow += 1
    }
    if state.inFileSearch?.showReplace == true, currentRow < rect.y + rect.height {
        let focused = state.mode == .searchPanel && state.searchPanelFocus == .replaceField
        let field = InputField(prefix: "↳ ", text: state.inFileSearch?.replaceText ?? "", focused: focused)
        cursorPosition =
            field.draw(at: currentRow, in: rect, pipeline: pipeline, colorScheme: colorScheme) ?? cursorPosition
        currentRow += 1
    }

    // Toggle indicators
    if currentRow < rect.y + rect.height {
        let labels = [
            state.inFileSearch?.isCaseSensitive == true ? "[Aa]" : " Aa ",
            state.inFileSearch?.isRegex == true ? "[.*]" : " .* ",
            state.searchTarget == .workspace ? "[WS]" : "[F] "
        ]
        for (index, label) in labels.enumerated() {
            pipeline.buffer.write(label, row: currentRow, col: rect.x + 1 + 5 * index, style: colorScheme.lineNumber)
        }
        currentRow += 1
    }

    // Summary line
    if currentRow < rect.y + rect.height {
        let summary =
            state.searchTarget == .workspace ? state.workspaceSearchSummary : inFileSearchSummary(state.inFileSearch)
        pipeline.buffer.write(summary, row: currentRow, col: rect.x + 1, style: colorScheme.lineNumber)
        currentRow += 1
    }

    // Results
    let resultsStartRow = currentRow
    let availRows = max(0, rect.y + rect.height - resultsStartRow)

    if availRows > 0 {
        if state.searchTarget == .workspace {
            renderWorkspaceResults(
                pipeline: pipeline,
                state: state,
                rect: rect,
                startRow: resultsStartRow,
                availRows: availRows,
                colorScheme: colorScheme
            )
        } else {
            renderInFileResults(
                pipeline: pipeline,
                state: state,
                rect: rect,
                startRow: resultsStartRow,
                availRows: availRows,
                colorScheme: colorScheme
            )
        }
    }

    return cursorPosition
}

@MainActor
func inFileSearchSummary(_ search: EditorState.InFileSearch?) -> String {
    guard let search, !search.query.isEmpty else { return "" }
    if search.isSearching { return "Searching…" }
    if search.didHitLimit { return "\(search.matches.count)+ matches (limit)" }
    if !search.isComplete { return "Search incomplete" }
    if search.matches.isEmpty { return "No results" }
    if search.matches.count == 1 { return "1 match" }
    return "\(search.matches.count) matches"
}

@MainActor
private func renderInFileResults(
    pipeline: RenderPipeline,
    state: EditorState,
    rect: Rect,
    startRow: Int,
    availRows: Int,
    colorScheme: EditorState.ColorScheme
) {
    guard let search = state.inFileSearch, !search.matches.isEmpty else { return }
    let matches = search.matches
    for offset in 0 ..< availRows {
        let matchIdx = state.searchPanelScrollOffset + offset
        guard matchIdx < matches.count else { break }
        let match = matches[matchIdx]
        let label = "\(match.row + 1):"
        let inFile = match.row >= 0 && match.row < state.fileLineCount
        let line = inFile ? state.fileLine(at: match.row) : ""
        let snippetWidth = max(0, rect.width - label.count - 2)
        let isSelected = state.searchPanelFocus == .resultsList && matchIdx == state.searchPanelSelectedIndex
        let isActive = matchIdx == search.activeMatchIndex
        ResultRow(
            row: startRow + offset,
            label: label,
            snippet: inFile ? String(line.trimmingCharacters(in: .whitespaces).prefix(snippetWidth)) : "",
            source: inFile ? line : nil,
            columns: (match.colStart, match.colEnd),
            style: isSelected
                ? colorScheme.treeSelected : isActive ? colorScheme.activeSearchMatch : colorScheme.treeBg,
            filled: isSelected || isActive,
            matchStyle: isActive ? colorScheme.activeSearchMatch : colorScheme.searchMatch
        )
        .draw(in: rect, pipeline: pipeline, colorScheme: colorScheme)
    }
}

@MainActor
private func renderWorkspaceResults(
    pipeline: RenderPipeline,
    state: EditorState,
    rect: Rect,
    startRow: Int,
    availRows: Int,
    colorScheme: EditorState.ColorScheme
) {
    guard !state.workspaceSearchResults.isEmpty else {
        if state.isSearchingWorkspace {
            pipeline.buffer.write("Searching...", row: startRow, col: rect.x + 1, style: colorScheme.lineNumber)
        }
        return
    }
    let scrollOffset = state.searchPanelScrollOffset
    var flatIndex = 0
    var displayedRows = 0
    func isSelected(_ index: Int) -> Bool {
        state.searchPanelFocus == .resultsList && index == state.searchPanelSelectedIndex
    }
    for fileResult in state.workspaceSearchResults {
        guard displayedRows < availRows else { break }
        // File header row
        if flatIndex >= scrollOffset {
            let selected = isSelected(flatIndex)
            let style = selected ? colorScheme.treeSelected : colorScheme.treeDir
            let row = startRow + displayedRows
            if selected {
                pipeline.buffer.fill(
                    row: row,
                    col: rect.x,
                    width: rect.width,
                    height: 1,
                    cell: Cell(character: " ", style: style)
                )
            }
            let header = "\(fileResult.fileName) (\(fileResult.matches.count))"
            pipeline.buffer.write(header, row: row, col: rect.x + 1, style: style)
            displayedRows += 1
        }
        flatIndex += 1
        // Match rows
        for match in fileResult.matches {
            guard displayedRows < availRows else { break }
            if flatIndex >= scrollOffset {
                let label = "  \(match.row + 1):"
                let source =
                    fileResult.contextSnippets.indices.contains(match.row) ? fileResult.contextSnippets[match.row] : nil
                let selected = isSelected(flatIndex)
                ResultRow(
                    row: startRow + displayedRows,
                    label: label,
                    snippet: source.map { String($0.prefix(max(0, rect.width - label.count - 2))) } ?? "",
                    source: source,
                    columns: (match.colStart, match.colEnd),
                    style: selected ? colorScheme.treeSelected : colorScheme.treeBg,
                    filled: selected,
                    matchStyle: selected ? colorScheme.activeSearchMatch : colorScheme.searchMatch
                )
                .draw(in: rect, pipeline: pipeline, colorScheme: colorScheme)
                displayedRows += 1
            }
            flatIndex += 1
        }
    }
}

/// A search input on one row: its prefix, then as much of the end of its text as fits.
private struct InputField {
    let prefix: String
    let text: String
    let focused: Bool

    /// Draws the field on `row`; the input cursor after its text when focused, nil otherwise.
    @MainActor
    func draw(at row: Int, in rect: Rect, pipeline: RenderPipeline, colorScheme: EditorState.ColorScheme) -> (
        row: Int, col: Int
    )? {
        let availWidth = max(0, rect.width - prefix.count - 1)
        pipeline.buffer.write(prefix, row: row, col: rect.x, style: colorScheme.treeBg)
        pipeline.buffer.write(
            String(text.suffix(availWidth)),
            row: row,
            col: rect.x + prefix.count,
            style: colorScheme.editorText
        )
        guard focused else { return nil }
        let cursorCol = rect.x + prefix.count + min(text.count, availWidth)
        return (row: row, col: min(cursorCol, rect.x + rect.width - 1))
    }
}

/// One search result row: its background when it stands out, its line label in the line-number colour, its snippet,
/// and the match drawn over the snippet. The match's columns count in `source`, whose leading whitespace the snippet
/// left out.
private struct ResultRow {
    let row: Int
    let label: String
    let snippet: String
    let source: String?
    let columns: (start: Int, end: Int)
    let style: Style
    let filled: Bool
    let matchStyle: Style

    @MainActor
    func draw(in rect: Rect, pipeline: RenderPipeline, colorScheme: EditorState.ColorScheme) {
        if filled {
            pipeline.buffer.fill(
                row: row,
                col: rect.x,
                width: rect.width,
                height: 1,
                cell: Cell(character: " ", style: style)
            )
        }
        pipeline.buffer.write(label, row: row, col: rect.x + 1, style: colorScheme.lineNumber)
        let snippetCol = rect.x + 1 + label.count
        pipeline.buffer.write(snippet, row: row, col: snippetCol, style: style)
        guard let source else { return }
        let trimmed = Array(source.trimmingCharacters(in: .whitespaces))
        let leading = source.count - trimmed.count
        let snippetWidth = max(0, rect.width - label.count - 2)
        let start = max(0, columns.start - leading)
        let end = min(snippetWidth, max(0, columns.end - leading))
        guard start < snippetWidth, start < end else { return }
        let text = String(trimmed[min(start, trimmed.count) ..< min(end, trimmed.count)])
        pipeline.buffer.write(text, row: row, col: snippetCol + start, style: matchStyle)
    }
}
