import AemiCore
import Foundation
import KittyApp
public import KittySearch
import KittyWorkspace
public import TerminalKitCodecs
import TerminalKitInput
public import TerminalKitRender
import TerminalKitText

import class AemiRuntime.BlockingOffloadPool

public enum SearchStepDirection {
    case next
    case previous
}

@MainActor
public func openInFileSearch(state: EditorState) {
    var prefill = ""
    if let selection = state.selection, !selection.isCollapsed {
        let (start, end) = selection.ordered
        if start.row == end.row {
            let line = state.fileLine(at: start.row)
            let startIdx = line.index(line.startIndex, offsetBy: min(start.col, line.count))
            let endIdx = line.index(line.startIndex, offsetBy: min(end.col, line.count))
            if startIdx < endIdx {
                prefill = String(line[startIdx ..< endIdx])
            }
        }
    }

    var search = EditorState.InFileSearch(
        query: prefill,
        pattern: nil,
        matches: [],
        activeMatchIndex: -1,
        isCaseSensitive: state.config.search.caseSensitiveByDefault,
        isRegex: state.config.search.regexByDefault,
        isWholeWord: state.config.search.wholeWordByDefault
    )

    if !prefill.isEmpty {
        scheduleInFileSearch(&search, state: state, pipeline: nil)
    }

    state.inFileSearch = search
}

@MainActor
public func handleSearchKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch key.keyCode {
        case AsciiKey.escape:
            cancelInFileSearch(state: state)
            state.inFileSearch = nil
            return true

        case Key.enter.rawValue, Key.enterAlt.rawValue:
            if key.modifiers.contains(.shift) {
                stepSearchMatch(direction: .previous, state: state, pipeline: pipeline)
            } else {
                stepSearchMatch(direction: .next, state: state, pipeline: pipeline)
            }
            return true

        case Key.up.rawValue:
            stepSearchMatch(direction: .previous, state: state, pipeline: pipeline)
            return true

        case Key.down.rawValue:
            stepSearchMatch(direction: .next, state: state, pipeline: pipeline)
            return true

        case Key.backspace.rawValue, Key.backspaceAlt.rawValue:
            guard var search = state.inFileSearch else { return true }
            if search.query.isEmpty {
                cancelInFileSearch(state: state)
                state.inFileSearch = nil
            } else {
                search.query.removeLast()
                scheduleInFileSearch(&search, state: state, pipeline: pipeline)
                state.inFileSearch = search
            }
            return true

        default:
            guard let text = textInsertion(for: key, allowTab: false) else { return true }
            guard var search = state.inFileSearch else { return true }
            search.query.append(text)
            scheduleInFileSearch(&search, state: state, pipeline: pipeline)
            state.inFileSearch = search
            return true
    }
}

@MainActor
public func stepSearchMatch(
    direction: SearchStepDirection,
    state: EditorState,
    pipeline: RenderPipeline
) {
    guard var search = state.inFileSearch, !search.matches.isEmpty else { return }

    switch direction {
        case .next:
            search.activeMatchIndex = (search.activeMatchIndex + 1) % search.matches.count
        case .previous:
            search.activeMatchIndex =
                (search.activeMatchIndex - 1 + search.matches.count) % search.matches.count
    }

    state.inFileSearch = search
    if let match = search.activeMatch {
        jumpToMatch(match, state: state, pipeline: pipeline)
    }
}

@MainActor
public func jumpToMatch(
    _ match: SearchMatch,
    state: EditorState,
    pipeline: RenderPipeline
) {
    state.cursorRow = match.row
    state.cursorCol = match.colStart
    ensureEditorVisibleFull(state: state, pipeline: pipeline)
}

public func executeSearch(
    _ search: inout EditorState.InFileSearch,
    lines: [String],
    maxMatches: Int = 10_000
) {
    let query = SearchQuery(
        text: search.query,
        isCaseSensitive: search.isCaseSensitive,
        isRegex: search.isRegex,
        wholeWord: search.isWholeWord
    )
    search.pattern = compilePattern(query)
    if let pattern = search.pattern {
        let scan = scanMatches(in: lines, pattern: pattern, maxMatches: maxMatches)
        search.matches = scan.matches
        search.isComplete = scan.isComplete
        search.didHitLimit = scan.didHitLimit
    } else {
        search.matches = []
        search.isComplete = false
        search.didHitLimit = false
    }
    search.isSearching = false
}

struct InFileSearchRequest: Sendable, Equatable {
    let query: SearchQuery
    let bufferID: ObjectIdentifier?
    let documentVersion: Int
    let contentHash: Int
}

/// Cancels `state`'s in-file search, if one runs, so that its result never applies.
@MainActor
func cancelInFileSearch(state: EditorState) {
    state.inFileSearchGeneration &+= 1
    state.inFileSearchTask?.cancel()
    state.inFileSearchTask = nil
}

/// Starts the current query on the blocking search pool and leaves only its query visible until the result arrives.
@MainActor
func scheduleInFileSearch(
    _ search: inout EditorState.InFileSearch,
    state: EditorState,
    pipeline: RenderPipeline?,
    advanceToNext: Bool = false,
    moveCursorOnCompletion: Bool = true
) {
    cancelInFileSearch(state: state)
    search.pattern = nil
    search.matches = []
    search.activeMatchIndex = -1
    search.isSearching = false
    search.isComplete = false
    search.didHitLimit = false
    search.resultRequest = nil
    let query = SearchQuery(
        text: search.query,
        isCaseSensitive: search.isCaseSensitive,
        isRegex: search.isRegex,
        wholeWord: search.isWholeWord
    )
    guard !query.text.isEmpty else { return }
    search.isSearching = true

    let rope = state.textBuffer.ropeSnapshot
    let request = InFileSearchRequest(
        query: query,
        bufferID: state.bufferManager.activeBuffer.map(ObjectIdentifier.init),
        documentVersion: state.bufferManager.activeBuffer?.documentVersion ?? 0,
        contentHash: rope.contentHash
    )
    let maxMatches = max(0, state.config.search.maxResults)
    let pool = state.searchPool
    // The cancellation above advanced the generation, so this search's is its own.
    let generation = state.inFileSearchGeneration
    state.inFileSearchTask = state.taskProvider.task(role: .work) { @MainActor [weak state] in
        defer {
            if let state, state.inFileSearchGeneration == generation { state.inFileSearchTask = nil }
        }
        let result = await runInFileSearch(query: query, rope: rope, maxMatches: maxMatches, pool: pool)
        guard let state, !Task.isCancelled, state.inFileSearchGeneration == generation else { return }
        _ = applyInFileSearchResult(
            state: state,
            request: request,
            pattern: result.0,
            scan: result.1,
            pipeline: pipeline,
            advanceToNext: advanceToNext,
            moveCursorOnCompletion: moveCursorOnCompletion
        )
    }
}

private func runInFileSearch(
    query: SearchQuery,
    rope: Rope,
    maxMatches: Int,
    pool: BlockingOffloadPool
) async -> (SearchPattern?, SearchScanResult) {
    await withTaskExecutorPreference(pool) {
        let pattern = compilePattern(query)
        let scan =
            pattern.map { scanMatches(in: rope.allLines, pattern: $0, maxMatches: maxMatches) }
            ?? SearchScanResult(matches: [], isComplete: false, didHitLimit: false)
        return (pattern, scan)
    }
}

@MainActor
@discardableResult
func applyInFileSearchResult(
    state: EditorState,
    request: InFileSearchRequest,
    pattern: SearchPattern?,
    scan: SearchScanResult,
    pipeline: RenderPipeline?,
    advanceToNext: Bool = false,
    moveCursorOnCompletion: Bool = true
) -> Bool {
    guard state.bufferManager.activeBuffer.map(ObjectIdentifier.init) == request.bufferID,
        (state.bufferManager.activeBuffer?.documentVersion ?? 0) == request.documentVersion,
        state.textBuffer.contentHash == request.contentHash,
        var search = state.inFileSearch,
        SearchQuery(
            text: search.query,
            isCaseSensitive: search.isCaseSensitive,
            isRegex: search.isRegex,
            wholeWord: search.isWholeWord
        ) == request.query
    else { return false }
    search.pattern = pattern
    search.matches = scan.matches
    search.isSearching = false
    search.isComplete = scan.isComplete
    search.didHitLimit = scan.didHitLimit
    search.resultRequest = request
    let nearest = nearestMatchIndex(from: state.cursorRow, col: state.cursorCol, in: scan.matches)
    search.activeMatchIndex = advanceToNext && !scan.matches.isEmpty ? (nearest + 1) % scan.matches.count : nearest
    state.inFileSearch = search
    if moveCursorOnCompletion, let pipeline, let match = search.activeMatch {
        jumpToMatch(match, state: state, pipeline: pipeline)
    }
    state.renderRefreshSource?.invalidate()
    return true
}

public func nearestMatchIndex(
    from row: Int,
    col: Int,
    in matches: [SearchMatch]
) -> Int {
    guard !matches.isEmpty else { return -1 }

    var bestIndex = 0
    var bestDistance = Int.max

    for (index, match) in matches.enumerated() {
        let rowDist = abs(match.row - row)
        let colDist = match.row == row ? abs(match.colStart - col) : 0
        let distance = rowDist * 10000 + colDist
        if distance < bestDistance {
            bestDistance = distance
            bestIndex = index
        }
    }

    return bestIndex
}
