import AemiCore
import Foundation
import KittyApp
import KittyFileTree
import KittySyntax
public import KittyWorkspace
import System
import TerminalKitIO
import TerminalKitStyle
import TerminalKitText

import class AemiRuntime.BlockingOffloadPool

/// The pass after a file opens: its widest line, and its whole-document highlights.
extension EditorState {
    public func schedulePostLoadProcessing(for buffer: DocumentBuffer, content: String) {
        buffer.postOpenProcessingTask?.cancel()

        let version = buffer.documentVersion
        let language = buffer.language
        let theme = syntaxTheme
        let textBuffer = buffer.textBuffer
        let shouldHighlight =
            config.syntax.enabled
            && !(language.map(config.syntax.disabledLanguages.contains) ?? false)
        let showGrammarLoading = shouldHighlight && language != nil
        let tabSize = config.editor.tabSize
        let taskProvider = self.taskProvider

        if bufferManager.activeBuffer === buffer {
            isLoadingGrammar = showGrammarLoading
        }

        buffer.postOpenProcessingTask = taskProvider.task(role: .work) { [weak self, weak buffer] in
            let result = await withTaskGroup(of: PostLoad.self, returning: PostLoad.self) { group in
                group.addTask(priority: .utility) {
                    PostLoad(maxLineWidth: TextDocument.computeMaxLineWidth(in: textBuffer, tabSize: tabSize))
                }
                if shouldHighlight {
                    group.addTask(priority: .userInitiated) {
                        await Self.highlightLoaded(
                            content,
                            language: language,
                            theme: theme,
                            taskProvider: taskProvider
                        )
                    }
                }
                var result = PostLoad()
                for await part in group { result.merge(part) }
                return result
            }

            // A cancelled pass was replaced, and whoever cancelled it cleared the handle.
            guard !Task.isCancelled else { return }
            guard let self, let buffer else { return }
            self.finishPostLoad(
                result,
                for: buffer,
                version: version,
                language: language,
                contentHash: textBuffer.contentHash
            )
        }
    }

    /// What the post-load pass found: the widest line, and the whole document's highlights with whether its grammar
    /// made them.
    struct PostLoad: Sendable {
        var maxLineWidth = 0
        var highlightedLines: [[StyledSpan]]?
        var fromGrammar = false

        mutating func merge(_ other: Self) {
            maxLineWidth = max(maxLineWidth, other.maxLineWidth)
            if let lines = other.highlightedLines {
                highlightedLines = lines
                fromGrammar = other.fromGrammar
            }
        }
    }

    /// The whole document's highlights: from its grammar when that colors it whole, else from the lexical tier.
    nonisolated private static func highlightLoaded(
        _ content: String,
        language: String?,
        theme: Theme,
        taskProvider: any TaskProvider
    ) async -> PostLoad {
        if let language {
            _ = await LanguageHighlighter.ensureArtifacts(for: language, taskProvider: taskProvider)
        }
        if let grammarLines = LanguageHighlighter.makeSession(language: language, theme: theme)
            .grammarHighlightedDocument(source: content)
        {
            return PostLoad(highlightedLines: grammarLines, fromGrammar: true)
        }
        let lexical = LanguageHighlighter.makeSession(language: language, theme: theme, preferGrammar: false)
            .highlightDocument(source: content)
        return PostLoad(highlightedLines: lexical, fromGrammar: false)
    }

    /// Records a finished post-load pass in `buffer`, and on screen when it is the active one. A pass whose buffer
    /// changed since it started asks for a full highlight instead.
    private func finishPostLoad(
        _ result: PostLoad,
        for buffer: DocumentBuffer,
        version: Int,
        language: String?,
        contentHash: Int
    ) {
        // Cleared on every other way out too: while it is set, the state's full pass leaves the buffer to this one.
        buffer.postOpenProcessingTask = nil
        guard buffer.documentVersion == version else {
            // The text changed without cancelling this pass, so nothing else will highlight and measure it.
            if bufferManager.activeBuffer === buffer { requestFullHighlight() }
            return
        }
        buffer.cachedMaxLineWidth = result.maxLineWidth
        if let highlightedLines = result.highlightedLines {
            buffer.highlightedLines = LineHighlights(highlightedLines)
            buffer.highlightSession = nil
            // A grammar that colored the file whole qualifies it: later passes keep coloring from it (book D36).
            buffer.qualifiedGrammarLanguage = result.fromGrammar ? language : nil
            buffer.grammarHighlightedText =
                result.fromGrammar ? HighlightedText(documentVersion: version, contentHash: contentHash) : nil
        }
        guard bufferManager.activeBuffer === buffer else { return }
        cachedMaxLineWidth = result.maxLineWidth
        if result.highlightedLines != nil {
            highlightedLines = buffer.highlightedLines
            markContentAllDirty()
        }
        isLoadingGrammar = false
        renderRefreshSource?.invalidate()
    }
}
