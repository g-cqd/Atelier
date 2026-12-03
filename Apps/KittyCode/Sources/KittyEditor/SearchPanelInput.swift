import AemiCore
import Foundation
import KittyApp
import KittySearch
import KittyWorkspace
public import TerminalKitCodecs
import TerminalKitInput
public import TerminalKitRender
import TerminalKitText

import class AemiRuntime.BlockingOffloadPool

@MainActor
public func handleSearchPanelKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    // Tab key cycles focus / target
    if key.keyCode == AsciiKey.tab {
        if key.modifiers.contains(.shift) {
            // Shift+Tab: cycle search target
            state.searchTarget = state.searchTarget == .currentFile ? .workspace : .currentFile
            if state.searchTarget == .workspace {
                triggerWorkspaceSearch(state: state)
            }
        } else {
            // Tab: cycle focus between findField → replaceField (if visible) → resultsList
            switch state.searchPanelFocus {
                case .findField:
                    if state.inFileSearch?.showReplace == true {
                        state.searchPanelFocus = .replaceField
                    } else if let search = state.inFileSearch, !search.matches.isEmpty {
                        state.searchPanelFocus = .resultsList
                        state.searchPanelSelectedIndex = max(0, search.activeMatchIndex)
                        ensureSearchResultVisible(state: state)
                    }
                case .replaceField:
                    if let search = state.inFileSearch, !search.matches.isEmpty {
                        state.searchPanelFocus = .resultsList
                        state.searchPanelSelectedIndex = max(0, search.activeMatchIndex)
                        ensureSearchResultVisible(state: state)
                    } else {
                        state.searchPanelFocus = .findField
                        state.searchPanelSelectedIndex = -1
                    }
                case .resultsList:
                    state.searchPanelFocus = .findField
                    state.searchPanelSelectedIndex = -1
            }
        }
        return true
    }

    switch state.searchPanelFocus {
        case .findField:
            return handleSearchPanelFindFieldKey(key, state: state, pipeline: pipeline)
        case .replaceField:
            return handleSearchPanelReplaceFieldKey(key, state: state, pipeline: pipeline)
        case .resultsList:
            return handleSearchPanelResultsListKey(key, state: state, pipeline: pipeline)
    }
}

@MainActor
private func handleSearchPanelFindFieldKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch key.keyCode {
        case AsciiKey.escape:
            cancelInFileSearch(state: state)
            state.inFileSearch = nil
            state.workspaceSearchTask?.cancel()
            state.workspaceSearchTask = nil
            state.workspaceSearchResults = []
            state.isSearchingWorkspace = false
            state.mode = .editor
            return true

        case Key.enter.rawValue, Key.enterAlt.rawValue:
            if state.searchTarget == .currentFile {
                if let search = state.inFileSearch, !search.matches.isEmpty {
                    state.searchPanelFocus = .resultsList
                    state.searchPanelSelectedIndex = max(0, search.activeMatchIndex)
                    state.searchPanelScrollOffset = 0
                    ensureSearchResultVisible(state: state)
                }
            } else {
                if !state.workspaceSearchResults.isEmpty {
                    state.searchPanelFocus = .resultsList
                    state.searchPanelSelectedIndex = 0
                    state.searchPanelScrollOffset = 0
                }
            }
            return true

        case Key.down.rawValue:
            if state.searchTarget == .currentFile {
                if let search = state.inFileSearch, !search.matches.isEmpty {
                    state.searchPanelFocus = .resultsList
                    state.searchPanelSelectedIndex = max(0, search.activeMatchIndex)
                    state.searchPanelScrollOffset = 0
                    ensureSearchResultVisible(state: state)
                }
            } else {
                if !state.workspaceSearchResults.isEmpty {
                    state.searchPanelFocus = .resultsList
                    state.searchPanelSelectedIndex = 0
                    state.searchPanelScrollOffset = 0
                }
            }
            return true

        case Key.up.rawValue:
            return true

        case Key.backspace.rawValue, Key.backspaceAlt.rawValue:
            guard var search = state.inFileSearch else { return true }
            if !search.query.isEmpty {
                search.query.removeLast()
                scheduleInFileSearch(&search, state: state, pipeline: pipeline)
                state.inFileSearch = search
                state.searchPanelScrollOffset = 0
                if state.searchTarget == .workspace {
                    triggerWorkspaceSearchDebounced(state: state)
                }
            }
            return true

        default:
            guard let text = textInsertion(for: key, allowTab: false) else { return true }
            guard var search = state.inFileSearch else { return true }
            search.query.append(text)
            scheduleInFileSearch(&search, state: state, pipeline: pipeline)
            state.inFileSearch = search
            state.searchPanelScrollOffset = 0
            if state.searchTarget == .workspace {
                triggerWorkspaceSearchDebounced(state: state)
            }
            return true
    }
}

@MainActor
private func handleSearchPanelReplaceFieldKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    switch key.keyCode {
        case AsciiKey.escape:
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            return true

        case Key.enter.rawValue, Key.enterAlt.rawValue:
            // Enter in replace field: replace current match
            replaceCurrentMatch(state: state, pipeline: pipeline)
            return true

        case Key.up.rawValue:
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            return true

        case Key.down.rawValue:
            if let search = state.inFileSearch, !search.matches.isEmpty {
                state.searchPanelFocus = .resultsList
                state.searchPanelSelectedIndex = max(0, search.activeMatchIndex)
                ensureSearchResultVisible(state: state)
            }
            return true

        case Key.backspace.rawValue, Key.backspaceAlt.rawValue:
            if state.inFileSearch != nil, !(state.inFileSearch?.replaceText.isEmpty ?? true) {
                state.inFileSearch?.replaceText.removeLast()
            }
            return true

        default:
            guard let text = textInsertion(for: key, allowTab: false) else { return true }
            state.inFileSearch?.replaceText.append(text)
            return true
    }
}

@MainActor
private func handleSearchPanelResultsListKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    if state.searchTarget == .workspace {
        return handleWorkspaceResultsListKey(key, state: state, pipeline: pipeline)
    }

    switch key.keyCode {
        case AsciiKey.escape:
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            return true

        case Key.up.rawValue:
            if state.searchPanelSelectedIndex <= 0 {
                state.searchPanelFocus = .findField
                state.searchPanelSelectedIndex = -1
            } else {
                state.searchPanelSelectedIndex -= 1
                state.inFileSearch?.activeMatchIndex = state.searchPanelSelectedIndex
                ensureSearchResultVisible(state: state)
                if let match = state.inFileSearch?.activeMatch {
                    jumpToMatch(match, state: state, pipeline: pipeline)
                }
            }
            return true

        case Key.down.rawValue:
            let maxIdx = (state.inFileSearch?.matches.count ?? 1) - 1
            if state.searchPanelSelectedIndex < maxIdx {
                state.searchPanelSelectedIndex += 1
                state.inFileSearch?.activeMatchIndex = state.searchPanelSelectedIndex
                ensureSearchResultVisible(state: state)
                if let match = state.inFileSearch?.activeMatch {
                    jumpToMatch(match, state: state, pipeline: pipeline)
                }
            }
            return true

        case Key.enter.rawValue, Key.enterAlt.rawValue:
            if let search = state.inFileSearch,
                state.searchPanelSelectedIndex >= 0,
                state.searchPanelSelectedIndex < search.matches.count
            {
                let match = search.matches[state.searchPanelSelectedIndex]
                state.cursorRow = match.row
                state.cursorCol = match.colStart
                state.mode = .editor
                ensureEditorVisibleFull(state: state, pipeline: pipeline)
            }
            return true

        default:
            // Printable chars: return to query field and append
            guard let text = textInsertion(for: key, allowTab: false) else { return true }
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            guard var search = state.inFileSearch else { return true }
            search.query.append(text)
            scheduleInFileSearch(&search, state: state, pipeline: pipeline)
            state.inFileSearch = search
            state.searchPanelScrollOffset = 0
            if state.searchTarget == .workspace {
                triggerWorkspaceSearchDebounced(state: state)
            }
            return true
    }
}

@MainActor
private func handleWorkspaceResultsListKey(
    _ key: KeyEvent,
    state: EditorState,
    pipeline: RenderPipeline
) -> Bool {
    let flatCount = workspaceFlatResultCount(state: state)

    switch key.keyCode {
        case AsciiKey.escape:
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            return true

        case Key.up.rawValue:
            if state.searchPanelSelectedIndex <= 0 {
                state.searchPanelFocus = .findField
                state.searchPanelSelectedIndex = -1
            } else {
                state.searchPanelSelectedIndex -= 1
                ensureSearchResultVisible(state: state)
            }
            return true

        case Key.down.rawValue:
            if state.searchPanelSelectedIndex < flatCount - 1 {
                state.searchPanelSelectedIndex += 1
                ensureSearchResultVisible(state: state)
            }
            return true

        case Key.enter.rawValue, Key.enterAlt.rawValue:
            if let (filePath, match) = workspaceFlatResult(
                at: state.searchPanelSelectedIndex,
                state: state
            ) {
                openWorkspaceSearchResult(
                    filePath: filePath,
                    match: match,
                    state: state,
                    pipeline: pipeline
                )
            }
            return true

        default:
            guard let text = textInsertion(for: key, allowTab: false) else { return true }
            state.searchPanelFocus = .findField
            state.searchPanelSelectedIndex = -1
            guard var search = state.inFileSearch else { return true }
            search.query.append(text)
            scheduleInFileSearch(&search, state: state, pipeline: pipeline)
            state.inFileSearch = search
            state.searchPanelScrollOffset = 0
            triggerWorkspaceSearchDebounced(state: state)
            return true
    }
}
