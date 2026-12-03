import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittySyntax
import KittyWorkspace
import System
import TerminalKitIO
import TerminalKitStyle
import TerminalKitText

import class AemiRuntime.BlockingOffloadPool

extension EditorState {
    /// Runs a file's blocking read on ``searchPool``, the app's pool, never on a cooperative thread.
    var offloadFileRead: BlockingFileRead {
        let pool = searchPool
        return { read in try await pool.run(read) }
    }

    public func loadInitialTree(validateHistory: Bool = true) async {
        let expandedPaths = collectExpandedPaths(treeNodes)
        // A scan cancelled or refused by the pool keeps the tree shown.
        guard
            let scanned = try? await DirectoryScanner.scanAsync(
                rootPath,
                maxDepth: 1,
                visibility: fileVisibility,
                withinRoot: rootPath,
                pool: searchPool
            )
        else { return }
        treeNodes = scanned
        if !expandedPaths.isEmpty {
            restoreExpandedPaths(expandedPaths, in: &treeNodes)
        }
        refreshFlatTree()
        if validateHistory, fileTreeHistory.validateRefresh(with: treeNodes) {
            statusMessage = "File history cleared after tree refresh"
        }

        // Clamp scroll/selection to valid range after rescan
        let maxIndex = max(0, cachedFlatTree.count - 1)
        treeScrollOffset = min(treeScrollOffset, maxIndex)
        selectedTreeIndex = min(selectedTreeIndex, maxIndex)
    }

    private func collectExpandedPaths(_ nodes: [FileNode]) -> Set<String> {
        var paths = Set<String>()
        for node in nodes where node.isDirectory && node.isExpanded {
            paths.insert(node.path)
            paths.formUnion(collectExpandedPaths(node.children))
        }
        return paths
    }

    private func restoreExpandedPaths(_ paths: Set<String>, in nodes: inout [FileNode]) {
        for i in nodes.indices where nodes[i].isDirectory && paths.contains(nodes[i].path) {
            if !nodes[i].isExpanded {
                FileTreeNavigator.toggleExpand(
                    in: &nodes,
                    at: nodes[i].path,
                    visibility: fileVisibility,
                    rootPath: rootPath
                )
            }
            if !nodes[i].children.isEmpty {
                restoreExpandedPaths(paths, in: &nodes[i].children)
            }
        }
    }

    public func refreshFlatTree() {
        cachedFlatTree = FileTreeNavigator.flatten(treeNodes)
        // Clamp scroll/selection to valid range
        let maxIndex = max(0, cachedFlatTree.count - 1)
        treeScrollOffset = min(treeScrollOffset, maxIndex)
        selectedTreeIndex = min(selectedTreeIndex, maxIndex)
        prewarmVisibleSyntaxArtifacts()
    }

    public func toggleExpand(at index: Int) {
        let flat = cachedFlatTree
        guard index < flat.count else { return }
        let node = flat[index].node
        guard node.isDirectory else { return }
        FileTreeNavigator.toggleExpand(
            in: &treeNodes,
            at: node.path,
            visibility: fileVisibility,
            rootPath: rootPath
        )
        refreshFlatTree()
    }

    public func openFile(at index: Int) {
        let flat = cachedFlatTree
        guard index < flat.count else { return }
        let node = flat[index].node
        guard !node.isDirectory else { return }

        noteSelectedPath(node.path, isDirectory: false)
        openFilePath(node.path, name: node.name)
    }

    public func openFileByPath(_ path: String) {
        let name = FilePath(path).lastComponent?.string ?? path
        openFilePath(path, name: name)
    }

    public func openFilePath(_ path: String, name: String) {
        // Path traversal protection
        guard SecurePath.isValid(path, root: rootPath) else {
            statusMessage = "Access denied: path outside project root"
            return
        }

        let requestID = nextOpenRequestID()
        cancelPendingFileOpen()

        // If already open, just switch to it
        if let existingIndex = bufferManager.bufferIndex(forPath: path) {
            if existingIndex != bufferManager.activeIndex {
                switchToTab(existingIndex)
            }
            gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
            mode = .editor
            let resolver = KeymapResolver(config: config)
            statusMessage = "Opened \(name) | \(resolver.openedStatusHints())"
            if config.keybindingMode == .vim {
                vimMode = .normal
                statusMessage = "-- NORMAL -- [\(name)] :w=Save, :q=Quit"
            }
            return
        }

        let fileManager = FileManager.default
        let attributes = try? fileManager.attributesOfItem(atPath: path)
        if let fileSize = attributes?[.size] as? Int,
            fileSize > WorkspaceFileLoading.maxFileSize
        {
            statusMessage =
                "File too large (\(fileSize / 1_000_000)MB, limit \(WorkspaceFileLoading.maxFileSize / 1_000_000)MB)"
            return
        }

        // Save current buffer state before switching
        saveStateToActiveBuffer()

        let language = Self.detectLanguage(for: name)
        // Read before the text, so a change landing between the two reads as newer than the buffer, never older.
        let modDate = WorkspaceFileLoading.modificationDate(ofFileAt: path)
        statusMessage = "Opening \(name)..."
        renderRefreshSource?.invalidate()

        let task = taskProvider.task(role: .work) { [weak self, offloadFileRead] in
            guard let self else { return }

            do {
                let loadedFile = try await WorkspaceFileLoading.readUTF8File(at: path, offload: offloadFileRead)
                guard !Task.isCancelled else { return }
                guard self.isCurrentOpenRequest(requestID) else { return }

                self.finishOpeningFile(
                    requestID: requestID,
                    path: path,
                    name: name,
                    loadedFile: loadedFile,
                    language: language,
                    modificationDate: modDate
                )
            } catch {
                guard self.isCurrentOpenRequest(requestID) else { return }
                self.statusMessage = "Cannot read: \(name)"
                self.renderRefreshSource?.invalidate()
            }
        }
        replaceFileOpenTask(with: task)
    }

    /// Detect language name from file extension.
    public static func detectLanguage(for filename: String) -> String? {
        LanguageHighlighter.detectLanguage(for: filename)
    }

    /// Saves the active buffer over its file, or opens the Save As prompt for a buffer with no file yet.
    /// - Parameter overwritingDiskChanges: Saves even when the file changed on disk since the buffer last read or
    ///   wrote it, which is otherwise refused.
    /// - Returns: Whether the buffer was written.
    @discardableResult
    public func saveFile(overwritingDiskChanges: Bool = false) -> Bool {
        if bufferManager.activeBuffer == nil {
            beginNewFile()
        }

        if filePath.isEmpty {
            beginSavePrompt()
            return false
        }

        return writeBufferToDisk(at: filePath, overwritingDiskChanges: overwritingDiskChanges)
    }

    /// Saves the active buffer over its file even when the file changed on disk since the buffer last read or wrote
    /// it: `:w!` and the force-save command.
    /// - Returns: Whether the buffer was written.
    @discardableResult
    public func forceSaveFile() -> Bool {
        saveFile(overwritingDiskChanges: true)
    }

    /// Writes the active buffer to `destinationPath`, in the buffer's line ending, and makes that path the buffer's
    /// file. Saving over the buffer's own file is refused while that file changed on disk since the buffer last read
    /// or wrote it, unless `overwritingDiskChanges`; a Save As over another existing file is never refused.
    /// - Returns: Whether the buffer was written; a refusal or failure explains itself in the status bar.
    @discardableResult
    public func writeBufferToDisk(at destinationPath: String, overwritingDiskChanges: Bool = false) -> Bool {
        guard !readOnly else {
            statusMessage = "Read-only mode"
            return false
        }
        guard !destinationPath.isEmpty else {
            statusMessage = "Path required"
            return false
        }

        guard let activeBuffer = bufferManager.activeBuffer else {
            statusMessage = "No active buffer"
            return false
        }
        if let refusal = saveRefusal(
            of: activeBuffer,
            to: destinationPath,
            overwritingDiskChanges: overwritingDiskChanges
        ) {
            statusMessage = refusal
            return false
        }

        let targetURL = URL(fileURLWithPath: destinationPath)
        let targetDirectory = targetURL.deletingLastPathComponent()
        let previousPath = activeBuffer.filePath
        let previousName = activeBuffer.fileName
        let previousLanguage = activeBuffer.language
        let content = TextDocument.serializedText(from: documentText, lineEnding: currentLineEnding)

        do {
            try FileManager.default.createDirectory(
                at: targetDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
            fileWatcherIntegration?.suppressForSave(destinationPath)
            try content.write(to: targetURL, atomically: true, encoding: .utf8)

            let savedName = targetURL.lastPathComponent
            let savedLanguage = Self.detectLanguage(for: savedName)

            filePath = destinationPath
            fileName = savedName
            currentLanguage = savedLanguage
            noteSelectedPath(targetDirectory.path, isDirectory: true)

            if previousLanguage != savedLanguage {
                invalidateHighlightSession()
                refreshHighlights()
            }

            markSaved(activeBuffer, at: destinationPath, name: savedName, language: savedLanguage)

            if !previousPath.isEmpty && previousPath != destinationPath {
                fileWatcherIntegration?.unwatchClosedFile(previousPath)
            }
            fileWatcherIntegration?.watchOpenedFile(destinationPath)

            if previousPath != destinationPath {
                taskProvider.task(role: .work) { [weak self] in
                    await self?.loadInitialTree()
                    await MainActor.run {
                        self?.renderRefreshSource?.invalidate()
                    }
                }
            }

            gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
            statusMessage = "Saved: \(savedName)"
            refreshGitStatusAfterSave()
            return true
        } catch {
            activeBuffer.filePath = previousPath
            activeBuffer.fileName = previousName
            activeBuffer.language = previousLanguage
            statusMessage = "Error saving: \(error.localizedDescription)"
            TerminalLogger.error("Saving \(destinationPath) failed: \(error)")
            return false
        }
    }

    /// Why `buffer` may not be saved to `destinationPath`, or nil when it may: the path is outside the project, another
    /// buffer has it open, or, for the buffer's own file, an autosave is still writing it or it changed on disk.
    private func saveRefusal(
        of buffer: DocumentBuffer,
        to destinationPath: String,
        overwritingDiskChanges: Bool
    ) -> String? {
        guard SecurePath.isValid(destinationPath, root: rootPath) else {
            return "Access denied: cannot save outside project root"
        }
        if let existingIndex = bufferManager.bufferIndex(forPath: destinationPath),
            existingIndex != bufferManager.activeIndex
        {
            return "Already open: \(URL(fileURLWithPath: destinationPath).lastPathComponent)"
        }
        guard buffer.isFile(at: destinationPath) else { return nil }
        // An autosave still writing this file would land after this save and bring back the older text.
        if buffer.isSavingInBackground {
            return "\(buffer.fileName) is being autosaved: save again in a moment"
        }
        if !overwritingDiskChanges, buffer.conflictsWithDisk() {
            return KeymapResolver(config: config)
                .diskConflictHint(for: buffer.fileName, keybindingMode: config.keybindingMode)
        }
        return nil
    }

    /// Records in `buffer` that it was just written to `path`: its name, language and line ending, the file's own
    /// date read back (so the next comparison with the disk sees this save as the buffer's), and a clean history mark.
    private func markSaved(_ buffer: DocumentBuffer, at path: String, name: String, language: String?) {
        buffer.filePath = path
        buffer.fileName = name
        buffer.language = language
        buffer.lineEnding = currentLineEnding
        buffer.lastModifiedDate = WorkspaceFileLoading.modificationDate(ofFileAt: path)
        buffer.externallyModified = false
        buffer.didInvalidateHistoryOnLastRefresh = false
        if let currentSnapshot = activeBufferSnapshot() {
            buffer.editHistory.markSaved(currentSnapshot)
            buffer.isDirty = buffer.editHistory.isDirty(current: currentSnapshot)
        } else {
            buffer.isDirty = false
        }
    }

    public func writeBufferToDisk() {
        guard !filePath.isEmpty else { return }
        _ = writeBufferToDisk(at: filePath)
    }

    public func closeCurrentTab() {
        guard bufferManager.count > 0 else { return }
        let index = bufferManager.activeIndex
        let closed = bufferManager.buffers[index]
        let closedPath = closed.filePath
        let result = bufferManager.close(at: index)
        switch result {
            case .promptSave:
                statusMessage = "Buffer has unsaved changes. Save first (^O) or force close."
            case .closed:
                // Taken before the state lets go of the closed document, and retired once it has, below.
                let retired = activeDocumentStorage(closing: consume closed)
                if !closedPath.isEmpty {
                    fileWatcherIntegration?.unwatchClosedFile(closedPath)
                }
                // Clamp open files scroll offset after removing a buffer
                if openFilesScrollOffset > 0 {
                    openFilesScrollOffset = min(openFilesScrollOffset, max(0, bufferManager.count - 1))
                }
                if bufferManager.isEmpty {
                    // Reset to empty editor state
                    fileName = ""
                    filePath = ""
                    currentLanguage = nil
                    replaceDocumentText(with: "")
                    textCursor = TextCursor()
                    highlightedLines = [[StyledSpan(text: "", style: .default)]]
                    invalidateHighlightSession()
                    prompt = nil
                    mode = .tree
                    statusMessage = "All buffers closed"
                } else {
                    // As a switch does, the restore refreshes a tab brought back without its highlights or width, and
                    // only such a tab: a second refresh would build and highlight them all over again.
                    restoreStateFromActiveBuffer()
                    gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
                }
                retire(consume retired)
        }
    }

    private func prewarmVisibleSyntaxArtifacts(limit: Int = 16) {
        let languages = visibleLanguagesForSyntaxPrewarm(limit: limit)
        guard !languages.isEmpty else { return }

        Task(priority: .userInitiated) {
            await LanguageHighlighter.prewarmArtifacts(for: languages)
        }
    }

    private func visibleLanguagesForSyntaxPrewarm(limit: Int) -> [String] {
        var languages: [String] = []
        var seenLanguages = Set<String>()

        for (_, node) in cachedFlatTree where !node.isDirectory {
            guard let language = Self.detectLanguage(for: node.name),
                seenLanguages.insert(language).inserted
            else {
                continue
            }

            languages.append(language)
            if languages.count == limit {
                break
            }
        }

        return languages
    }

    private func refreshGitStatusAfterSave() {
        guard let provider = fileStatusProvider else { return }

        taskProvider.task(role: .work) { [weak self] in
            await provider.refresh()
            await MainActor.run {
                self?.gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
                self?.renderRefreshSource?.invalidate()
            }
        }
    }

    /// Shows the file `loadedFile` read as the active buffer, installing the rope its read built rather than splitting
    /// its text again on the main actor; the whole-document highlight and the width come from the post-load pass.
    func finishOpeningFile(
        requestID: UInt64,
        path: String,
        name: String,
        loadedFile: LoadedFile,
        language: String?,
        modificationDate: Date?
    ) {
        guard isCurrentOpenRequest(requestID) else { return }

        // A buffer that is already open keeps its own text, as opening it again never replaced it.
        let isAlreadyOpen = bufferManager.bufferIndex(forPath: path) != nil
        let newIndex: Int
        // The preview this open replaces, with the workspace's copy of its document when it is the active one: taken
        // before the state lets go of them, and retired once it has, below.
        let retired = isAlreadyOpen ? RetiredStorage() : replacedPreviewStorage()
        if config.tabRibbon.persistence == .preview {
            newIndex = bufferManager.openPreview(
                filePath: path,
                fileName: name,
                content: "",
                language: language,
                lineEnding: loadedFile.lineEnding,
                maxUndoSteps: config.editor.maxUndoSteps
            )
        } else {
            newIndex = bufferManager.open(
                filePath: path,
                fileName: name,
                content: "",
                language: language,
                lineEnding: loadedFile.lineEnding,
                maxUndoSteps: config.editor.maxUndoSteps
            )
        }

        let buffer = bufferManager.buffers[newIndex]
        if !isAlreadyOpen { buffer.textBuffer = loadedFile.textBuffer }
        buffer.lastModifiedDate = modificationDate
        buffer.selection = nil
        buffer.highlightedLines = []
        buffer.highlightSession = nil
        buffer.cachedMaxLineWidth = nil
        buffer.lineEnding = loadedFile.lineEnding
        buffer.didInvalidateHistoryOnLastRefresh = false
        buffer.editHistory.reset(
            to: BufferEditSnapshot(
                textBuffer: buffer.textBuffer,
                textCursor: buffer.textCursor,
                lineEnding: buffer.lineEnding
            )
        )

        // The workspace's restore, not the state's: the post-load pass below highlights and measures the new buffer.
        workspace.restoreStateFromActiveBuffer()
        prompt = nil
        highlightedLines = []
        highlightSession = nil
        cachedMaxLineWidth = nil
        currentLineEnding = loadedFile.lineEnding
        noteSelectedPath(path, isDirectory: false)

        gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
        mode = .editor
        let resolver = KeymapResolver(config: config)
        statusMessage = "Opened \(name) | \(resolver.openedStatusHints())"
        if config.keybindingMode == .vim {
            vimMode = .normal
            statusMessage = "-- NORMAL -- [\(name)] :w=Save, :q=Quit"
        }

        fileWatcherIntegration?.watchOpenedFile(path)
        renderRefreshSource?.invalidate()
        schedulePostLoadProcessing(for: buffer, content: loadedFile.content)
        retire(consume retired)
    }
}
