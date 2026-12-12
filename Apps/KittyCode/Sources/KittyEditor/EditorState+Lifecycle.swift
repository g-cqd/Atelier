import AemiCore
import AemiRuntime
import AtelierGit
import Foundation
import KittyApp
import KittyFileTree
import KittySymbols
import KittyWorkspace
import System

extension EditorState {
    /// Marks every logical line in `range` as dirty.
    public func markLinesDirty(_ range: Range<Int>) {
        guard !dirtyContentAll else { return }
        let before = dirtyContentLines.count
        for line in range { dirtyContentLines.insert(line) }
        if dirtyContentLines.count != before {
            renderClock?.advance()
        }
    }

    /// Marks the entire editor content area as dirty. Supersedes per-line marks.
    public func markContentAllDirty() {
        let wasClean = !dirtyContentAll
        dirtyContentAll = true
        dirtyContentLines.removeAll(keepingCapacity: true)
        if wasClean {
            renderClock?.advance()
        }
    }

    /// Marks the chrome (sidebar, status bar, tabs) as dirty.
    public func markChromeDirty() {
        let wasClean = !dirtyChrome
        dirtyChrome = true
        if wasClean {
            renderClock?.advance()
        }
    }

    /// Marks both content and chrome as fully dirty (resize, theme change).
    public func markEverythingDirty() {
        markContentAllDirty()
        markChromeDirty()
    }

    /// Snapshots and clears the dirty markers. Called by the render frame
    /// once it has translated logical dirty state into pipeline rects.
    public func drainDirtyState() -> (contentAll: Bool, contentLines: Set<Int>, chrome: Bool) {
        let snapshot = (dirtyContentAll, dirtyContentLines, dirtyChrome)
        dirtyContentLines.removeAll(keepingCapacity: true)
        dirtyContentAll = false
        dirtyChrome = false
        return snapshot
    }

    func startFullHighlightConsumer() {
        guard fullHighlightTask == nil else { return }
        fullHighlightTask = taskProvider.task(role: .observation) { @MainActor [weak self, fullHighlightSignal] in
            for await _ in fullHighlightSignal {
                guard let self else { return }
                await self.performFullHighlight()
            }
        }
    }

    /// Starts `workspaceSearchDebounceTask`; each search it triggers keeps its own cancellable `workspaceSearchTask`.
    func startWorkspaceSearchDebounceConsumer() {
        guard workspaceSearchDebounceTask == nil else { return }
        let clock = clock
        workspaceSearchDebounceTask = taskProvider.task(role: .observation) {
            @MainActor [weak self, workspaceSearchDebounceSignal] in
            for await _ in workspaceSearchDebounceSignal {
                guard let strong = self else { return }
                let debounceMs = strong.config.search.debounceMilliseconds
                try? await clock.sleep(for: .milliseconds(debounceMs))
                // `try?` swallows the sleep's cancellation; no search may run on a state `shutdown()` tears down.
                if Task.isCancelled { return }
                guard let strong = self else { return }
                triggerWorkspaceSearch(state: strong)
            }
        }
    }

    /// Stops the full-highlight and search-debounce consumers, a full pass and an in-file search in flight and an owned
    /// search pool, so no task outlives the state; `AppMain` calls it alongside `GitDecorationManager.stop()`.
    public func shutdown() {
        fullHighlightContinuation.finish()
        fullHighlightTask?.cancel()
        fullHighlightWorkTask?.cancel()
        fullHighlightWorkTask = nil
        grammarReparseTask?.cancel()
        grammarReparseTask = nil
        retiredStorage.finish()
        workspaceSearchDebounceContinuation.finish()
        workspaceSearchDebounceTask?.cancel()
        workspaceSearchDebounceTask = nil
        fullHighlightTask = nil
        cancelInFileSearch(state: self)
        if ownsSearchPool { searchPool.shutdown() }
    }

    public func nextOpenRequestID() -> UInt64 {
        workspace.nextOpenRequestID()
    }

    public func replaceFileOpenTask(with task: Task<Void, Never>) {
        workspace.replaceFileOpenTask(with: task)
    }

    public func cancelPendingFileOpen() {
        workspace.cancelPendingFileOpen()
    }

    public func isCurrentOpenRequest(_ requestID: UInt64) -> Bool {
        workspace.isCurrentOpenRequest(requestID)
    }

    public func noteSelectedPath(_ path: String, isDirectory: Bool) {
        treeState.noteSelectedPath(path, isDirectory: isDirectory)
    }

    public func cycleFileVisibility() async {
        switch fileVisibility {
            case .defaultHidden:
                if isGitIgnoreFilterAvailable, let processRunner {
                    let ignored = await GitIgnoreChecker.ignoredPaths(in: rootPath, runner: processRunner)
                    fileVisibility = .gitFiltered(ignoredPaths: ignored)
                } else {
                    fileVisibility = .showAll
                }
            case .gitFiltered:
                fileVisibility = .showAll
            case .showAll:
                fileVisibility = .defaultHidden
        }
        await loadInitialTree()
    }

    public func applyConfig(_ newConfig: KittyConfig) {
        cancelPendingAcceleratedScroll(state: self, resetBurst: true)
        config = newConfig
        loadConfiguredSyntaxTheme(newConfig)
        colorScheme = Self.makeColorScheme(config: newConfig)
        treePanelWidth = newConfig.treeWidth
        symbolTheme = TerminalSymbolTheme.make(symbolsEnabled: newConfig.useSFSymbolsInTerminal) {
            SymbolCatalogLoader.loadOrDiscover()
        }
        refreshHighlights()
        // Theme / config / symbol-theme swap touches every visible cell.
        markEverythingDirty()
    }
}
