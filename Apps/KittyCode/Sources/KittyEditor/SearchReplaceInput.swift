import AemiCore
import Foundation
import KittyApp
public import KittySearch
import KittyWorkspace
import TerminalKitCodecs
import TerminalKitInput
public import TerminalKitRender
import TerminalKitText

import class AemiRuntime.BlockingOffloadPool

// MARK: - Search scroll visibility

@MainActor
public func ensureSearchResultVisible(state: EditorState) {
    let idx = state.searchPanelSelectedIndex
    guard idx >= 0 else { return }

    // An estimate from the last render size and about five header rows; the real viewport is `availRows` in
    // `renderSearchPanel`.
    let headerRows = 5
    let panelHeight = state.lastRenderRows - 2  // minus status bar and title bar
    let availRows = max(1, panelHeight - headerRows)

    if idx < state.searchPanelScrollOffset {
        state.searchPanelScrollOffset = idx
    } else if idx >= state.searchPanelScrollOffset + availRows {
        state.searchPanelScrollOffset = idx - availRows + 1
    }
}

// MARK: - Workspace search helpers

@MainActor
public func workspaceFlatResultCount(state: EditorState) -> Int {
    var count = 0
    for fileResult in state.workspaceSearchResults {
        count += 1  // file header
        count += fileResult.matches.count
    }
    return count
}

@MainActor
public func workspaceFlatResult(
    at index: Int,
    state: EditorState
) -> (filePath: String, match: SearchMatch)? {
    var current = 0
    for fileResult in state.workspaceSearchResults {
        if current == index {
            // File header row - treat as first match
            if let first = fileResult.matches.first {
                return (fileResult.filePath, first)
            }
            return nil
        }
        current += 1
        for match in fileResult.matches {
            if current == index {
                return (fileResult.filePath, match)
            }
            current += 1
        }
    }
    return nil
}

@MainActor
public func openWorkspaceSearchResult(
    filePath: String,
    match: SearchMatch,
    state: EditorState,
    pipeline: RenderPipeline
) {
    // Open file if not already open
    state.openFileByPath(filePath)
    state.cursorRow = match.row
    state.cursorCol = match.colStart
    state.mode = .editor
    ensureEditorVisibleFull(state: state, pipeline: pipeline)
}

@MainActor
public func triggerWorkspaceSearch(state: EditorState) {
    guard let search = state.inFileSearch, !search.query.isEmpty else {
        state.workspaceSearchResults = []
        state.workspaceSearchSummary = ""
        state.isSearchingWorkspace = false
        return
    }

    let query = SearchQuery(
        text: search.query,
        isCaseSensitive: search.isCaseSensitive,
        isRegex: search.isRegex,
        wholeWord: search.isWholeWord
    )
    guard compilePattern(query) != nil else {
        state.workspaceSearchResults = []
        state.workspaceSearchSummary = search.isRegex ? "Invalid regex" : ""
        state.isSearchingWorkspace = false
        return
    }

    // Cancel previous workspace search
    state.workspaceSearchTask?.cancel()
    state.workspaceSearchResults = []
    state.isSearchingWorkspace = true
    state.workspaceSearchSummary = "Searching..."

    // Retain persistent snapshots; line materialization runs on the search pool.
    var openRopes: [String: Rope] = [:]
    for buffer in state.bufferManager.buffers where !buffer.filePath.isEmpty {
        openRopes[buffer.filePath] = buffer.textBuffer.ropeSnapshot
    }
    let ropeSnapshots = openRopes

    let rootPath = state.rootPath
    let maxResults = state.config.search.maxResults
    let taskProvider = state.taskProvider
    let searchPool = state.searchPool

    state.workspaceSearchTask = taskProvider.task(role: .work) { @MainActor in
        // The walk blocks on the file system, so it runs on the pool, off the main actor and the cooperative pool.
        let files = (try? await searchPool.run { enumerateSearchableFiles(rootPath: rootPath) }) ?? []

        guard !Task.isCancelled else { return }

        if files.isEmpty {
            state.workspaceSearchSummary = "No files to search"
            state.isSearchingWorkspace = false
            state.renderRefreshSource?.invalidate()
            return
        }

        let openBuffers: [String: [String]]
        do {
            openBuffers = try await searchPool.run { ropeSnapshots.mapValues(\.allLines) }
        } catch is CancellationError {
            return
        } catch {
            state.workspaceSearchSummary = "Search failed: \(error.localizedDescription)"
            state.isSearchingWorkspace = false
            return
        }
        guard !Task.isCancelled else { return }

        let result =
            await taskProvider.detachedTask(role: .work) { [openBuffers, searchPool] in
                await searchWorkspace(
                    query: query,
                    files: files,
                    openBuffers: openBuffers,
                    pool: searchPool,
                    maxResults: maxResults,
                    onProgress: { _ in }
                )
            }
            .value

        guard !Task.isCancelled else { return }

        state.workspaceSearchResults = result.results
        state.isSearchingWorkspace = false
        if result.totalMatchCount == 0 {
            state.workspaceSearchSummary = "No results"
        } else {
            state.workspaceSearchSummary =
                "\(result.totalMatchCount) matches in \(result.filesMatched) files"
        }
        state.renderRefreshSource?.invalidate()
    }
}

@MainActor
public func triggerWorkspaceSearchDebounced(state: EditorState) {
    // Provide immediate UI feedback so the user sees the search panel
    // acknowledged the keystroke even before the debounce window elapses.
    state.isSearchingWorkspace = true
    state.workspaceSearchSummary = "Searching..."
    // `workspaceSearchDebounceTask` debounces the burst into one search.
    state.workspaceSearchDebounceContinuation.yield(())
}

// MARK: - Replace operations

@MainActor
public func replaceCurrentMatch(state: EditorState, pipeline: RenderPipeline) {
    guard let search = state.inFileSearch,
        let match = search.activeMatch,
        !state.readOnly
    else { return }

    guard
        let replacement = buildReplacementText(
            for: match,
            in: state.fileLine(at: match.row),
            pattern: search.pattern,
            replacement: search.replaceText
        )
    else {
        // The text under the match changed since the search, or the expression ran out of time: search again
        // rather than write an unexpanded template.
        reExecuteSearch(state: state, pipeline: pipeline)
        state.statusMessage = "The match changed; nothing replaced"
        return
    }

    let previousSnapshot = state.activeBufferSnapshot()

    // Delete match range
    let startPos = TextPosition(row: match.row, col: match.colStart)
    let endPos = TextPosition(row: match.row, col: match.colEnd)
    let selection = TextSelection(anchor: startPos, head: endPos)
    let mutation = TextOperations.deleteRange(
        in: &state.textBuffer,
        at: &state.textCursor,
        selection: selection
    )
    state.textDidChange(mutation, previousSnapshot: previousSnapshot)

    // Insert replacement
    if !replacement.isEmpty {
        let previousSnapshot2 = state.activeBufferSnapshot()
        let mutation2 = TextOperations.insert(
            replacement,
            into: &state.textBuffer,
            at: &state.textCursor
        )
        state.textDidChange(mutation2, previousSnapshot: previousSnapshot2)
    }

    // Re-execute search and jump to next
    reExecuteSearch(state: state, pipeline: pipeline, advanceToNext: true)
    state.statusMessage = "Replaced 1 match"
}

@MainActor
public func replaceAllInFile(state: EditorState, pipeline: RenderPipeline) {
    guard let search = state.inFileSearch, !state.readOnly else { return }
    let currentRequest = InFileSearchRequest(
        query: SearchQuery(
            text: search.query,
            isCaseSensitive: search.isCaseSensitive,
            isRegex: search.isRegex,
            wholeWord: search.isWholeWord
        ),
        bufferID: state.bufferManager.activeBuffer.map(ObjectIdentifier.init),
        documentVersion: state.bufferManager.activeBuffer?.documentVersion ?? 0,
        contentHash: state.textBuffer.contentHash
    )
    guard search.isComplete, !search.isSearching, search.resultRequest == currentRequest else {
        state.statusMessage = "Search incomplete or outdated; search again before replacing all"
        return
    }
    guard let pattern = search.pattern, !search.matches.isEmpty else { return }

    let previousSnapshot = state.activeBufferSnapshot()
    // Every replacement is expanded from the lines as they were searched, never from a line already rewritten.
    let (lines, replaceCount) = applyReplacements(
        to: state.fileContent,
        matches: search.matches,
        pattern: pattern,
        replacement: search.replaceText
    )

    state.fileContent = lines
    state.textDidChange(previousSnapshot: previousSnapshot)

    reExecuteSearch(state: state, pipeline: pipeline)
    state.statusMessage = "Replaced \(replaceCount) occurrences"
}

@MainActor
public func reExecuteSearch(state: EditorState, pipeline: RenderPipeline, advanceToNext: Bool = false) {
    guard var search = state.inFileSearch else { return }
    scheduleInFileSearch(&search, state: state, pipeline: pipeline, advanceToNext: advanceToNext)
    state.inFileSearch = search
    if state.searchTarget == .workspace {
        triggerWorkspaceSearchDebounced(state: state)
    }
}

private func buildReplacementText(
    for match: SearchMatch,
    in line: String,
    pattern: SearchPattern?,
    replacement: String
) -> String? {
    guard let pattern else { return replacement }
    return buildReplacement(for: match, in: line, pattern: pattern, replacement: replacement)
}
