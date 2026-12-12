import AemiCore
import AtelierTheme
import Foundation
import KittyApp
public import KittySyntax
public import KittyWorkspace
import TerminalKitCodecs
public import TerminalKitText

extension EditorState {
    // MARK: - Highlighted document

    public func highlightedLine(at index: Int) -> [StyledSpan] {
        guard index >= 0 && index < highlightedLines.count else {
            return [StyledSpan(text: "", style: syntaxTheme.defaultStyle)]
        }
        return highlightedLines[index]
    }

    public var syntaxTheme: Theme {
        if let cached = cachedSyntaxTheme { return cached }
        let theme = configuredSyntaxTheme ?? Self.makeSyntaxTheme(from: colorScheme)
        cachedSyntaxTheme = theme
        return theme
    }

    /// Loads the configured Xcode theme, if any, else the terminal-derived one when asked for and the palette
    /// has arrived, and reports a failure in the status bar.
    func loadConfiguredSyntaxTheme(_ config: KittyConfig) {
        do {
            configuredSyntaxTheme = try Self.resolveConfiguredSyntaxTheme(config: config, palette: terminalPalette)
        } catch {
            configuredSyntaxTheme = nil
            statusMessage = "Could not load syntax.xcodeTheme: \(error.localizedDescription)"
        }
    }

    /// Replaces the configured syntax theme and re-highlights every open buffer with it.
    func replaceConfiguredSyntaxTheme(_ theme: Theme?) {
        configuredSyntaxTheme = theme
        cachedSyntaxTheme = nil
        highlightSession = nil
        for buffer in bufferManager.buffers {
            buffer.highlightSession = nil
        }
        refreshHighlights()
        markEverythingDirty()
    }

    private static func makeSyntaxTheme(from colorScheme: ColorScheme) -> Theme {
        var theme = Theme(defaultStyle: colorScheme.editorText)
        theme.setStyle(colorScheme.syntaxKeyword, for: "keyword")
        theme.setStyle(colorScheme.syntaxType, for: "type")
        theme.setStyle(colorScheme.syntaxComment, for: "comment")
        theme.setStyle(colorScheme.syntaxString, for: "string")
        theme.setStyle(colorScheme.syntaxNumber, for: "number")
        theme.setStyle(colorScheme.syntaxAttribute, for: "attribute")
        theme.setStyle(colorScheme.syntaxAttribute, for: "string.special")
        theme.setStyle(colorScheme.syntaxKeyword, for: "constant")
        theme.setStyle(colorScheme.syntaxKeyword, for: "constant.builtin")
        theme.setStyle(colorScheme.syntaxKeyword, for: "operator")
        theme.setStyle(colorScheme.syntaxKeyword, for: "keyword.operator")
        theme.setStyle(colorScheme.editorText, for: "variable")
        theme.setStyle(colorScheme.editorText, for: "variable.parameter")
        theme.setStyle(colorScheme.editorText, for: "delimiter")
        theme.setStyle(colorScheme.editorText, for: "punctuation")
        theme.setStyle(colorScheme.editorText, for: "punctuation.delimiter")
        theme.setStyle(colorScheme.editorText, for: "punctuation.bracket")
        theme.setStyle(colorScheme.syntaxString, for: "escape")
        theme.setStyle(colorScheme.syntaxAttribute, for: "property")
        theme.setStyle(colorScheme.syntaxAttribute, for: "function")
        theme.setStyle(colorScheme.syntaxAttribute, for: "label")
        theme.setStyle(colorScheme.syntaxType, for: "module")
        theme.setStyle(colorScheme.syntaxType, for: "namespace")
        theme.setStyle(colorScheme.syntaxKeyword, for: "tag")
        theme.setStyle(colorScheme.syntaxAttribute, for: "constructor")
        return theme
    }

    private var syntaxHighlightingEnabled: Bool {
        guard config.syntax.enabled else { return false }
        if let lang = currentLanguage, config.syntax.disabledLanguages.contains(lang) {
            return false
        }
        return true
    }

    /// The lines below the screen that a refresh also highlights at once, so a short scroll finds them styled.
    private static let viewportHighlightMargin = 20

    /// Highlights the lines on screen from the rope, reading no other line, and hands the rest of the document to the
    /// background full pass. Until that pass lands, every other line holds no spans, which the editor draws as plain
    /// text, so the text itself never waits for highlighting. Lines in a qualified grammar's color for the text as it
    /// is stay as they are until the full pass restyles them, so a refresh never trades them for the lexer's.
    /// - Complexity: O(bytes on screen); the lines off screen are not stored.
    public func refreshHighlights() {
        highlightGeneration &+= 1
        if showsGrammarHighlightsOfCurrentText {
            requestFullHighlight()
            return
        }
        bufferManager.activeBuffer?.grammarHighlightedText = nil
        let lineCount = fileLineCount
        let viewport = highlightViewportRange(lineCount: lineCount)
        var lines = LineHighlights(unhighlightedLineCount: lineCount)
        let viewportHighlights = highlightViewport(of: textBuffer, in: viewport)
        if viewportHighlights.count == viewport.count {
            lines.replaceSubrange(viewport, with: viewportHighlights)
        }
        replaceHighlightedLines(with: lines)
        // Plain text needs no highlighting pass, as a line without spans draws plain; an unknown width needs measuring.
        let leavesLinesUnhighlighted = syntaxHighlightingEnabled && viewport != 0 ..< lineCount
        if leavesLinesUnhighlighted || cachedMaxLineWidth == nil {
            requestFullHighlight()
        }
    }

    /// The lines on screen and a margin below them.
    private func highlightViewportRange(lineCount: Int) -> Range<Int> {
        let start = min(max(0, scrollOffset), lineCount - 1)
        return start ..< min(lineCount, start + lastRenderRows + Self.viewportHighlightMargin)
    }

    /// The spans of `viewport`'s lines, read from `document` alone: a comment or string opened above the viewport
    /// is not seen, so the full pass restyles those lines. A rope's lines are read as one run of text, not split
    /// into a string per line that the highlighter joins again.
    /// - Complexity: O(bytes of the viewport's lines), plus an O(log n) seek in a rope.
    func highlightViewport(of document: some DocumentSource, in viewport: Range<Int>) -> [[StyledSpan]] {
        guard syntaxHighlightingEnabled else {
            let style = colorScheme.editorText
            return document.lines(in: viewport).map { [StyledSpan(text: $0, style: style)] }
        }
        let text =
            (document as? any JoinedLineText)?.joinedText(ofLines: viewport)
            ?? document.lines(in: viewport).joined(separator: "\n")
        return currentHighlightSession().highlightJoinedLines(text)
    }

    /// The language whose grammar colors the active buffer: the one that qualified when the buffer opened, while it is
    /// still the buffer's language and syntax highlighting is on for it.
    private var qualifiedGrammarLanguage: String? {
        guard syntaxHighlightingEnabled, let qualified = bufferManager.activeBuffer?.qualifiedGrammarLanguage,
            qualified == currentLanguage
        else { return nil }
        return qualified
    }

    /// Whether every line holds the qualified grammar's color for the text as it is now.
    /// - Complexity: O(1).
    private var showsGrammarHighlightsOfCurrentText: Bool {
        guard qualifiedGrammarLanguage != nil, let buffer = bufferManager.activeBuffer else { return false }
        return buffer.grammarHighlightedText
            == HighlightedText(documentVersion: buffer.documentVersion, contentHash: textBuffer.contentHash)
            && highlightedLines.count == fileLineCount
    }

    private func currentHighlightSession() -> LanguageHighlighter.Session {
        if let highlightSession {
            return highlightSession
        }

        let newSession = LanguageHighlighter.makeSession(
            language: currentLanguage,
            theme: syntaxTheme,
            preferGrammar: false
        )
        highlightSession = newSession
        return newSession
    }

    func refreshHighlights(after mutation: TextMutation) {
        if !syntaxHighlightingEnabled {
            refreshPlainHighlights(after: mutation)
            return
        }
        let session = currentHighlightSession()
        guard session.prefersLineInput else {
            refreshHighlights()
            return
        }

        // Lines come straight from the buffer: `fileContent` would materialise the whole document per keystroke.
        let lineCount = fileLineCount
        guard isMutationApplicable(mutation, lineCount: lineCount) else {
            refreshHighlights()
            return
        }

        let updatedHighlights = session.highlightLines(textBuffer.lines(in: mutation.updatedLineRange))
        highlightedLines.replaceSubrange(mutation.originalLineRange, with: updatedHighlights)

        // Under a qualified grammar the other lines keep its color, and the reparse after a pause replaces the edited
        // lines' lexer color and restyles whatever a comment or string the edit opened reaches (book D36).
        if qualifiedGrammarLanguage != nil {
            scheduleGrammarReparse()
            return
        }

        // A comment or string the edit opened or closed restyles what follows it: re-scan the visible window with
        // some lookback so the screen is right at once, and hand the rest of the document to the full pass when the
        // window's last line changed style, which is the sign of a construct running past it.
        let window = highlightWindow(around: mutation.updatedLineRange, lineCount: lineCount)
        guard window != mutation.updatedLineRange, window.upperBound <= highlightedLines.count else { return }
        let before = highlightedLines[window.upperBound - 1]
        let windowHighlights = session.highlightLines(textBuffer.lines(in: window))
        guard windowHighlights.count == window.count else { return }
        highlightedLines.replaceSubrange(window, with: windowHighlights)
        if windowHighlights[windowHighlights.count - 1] != before, window.upperBound < lineCount {
            requestFullHighlight()
        }
    }

    /// Asks for a full pass, which reparses with the qualified grammar, once no keystroke has come for
    /// `grammarReparseDelay`; each keystroke cancels the pause before it.
    private func scheduleGrammarReparse() {
        grammarReparseTask?.cancel()
        let clock = clock
        grammarReparseTask = taskProvider.task(role: .work) { @MainActor [weak self] in
            do {
                try await clock.sleep(for: EditorState.grammarReparseDelay)
            } catch {
                return
            }
            self?.requestFullHighlight()
        }
    }

    /// The visible lines with lookback, widened to include `edited`; `edited` alone when it lies off screen.
    private func highlightWindow(around edited: Range<Int>, lineCount: Int) -> Range<Int> {
        let visible = max(0, scrollOffset - 200) ..< min(lineCount, max(scrollOffset, 0) + lastRenderRows + 50)
        guard visible.overlaps(edited) || visible.contains(edited.lowerBound) else { return edited }
        return min(visible.lowerBound, edited.lowerBound) ..< max(visible.upperBound, edited.upperBound)
    }

    /// Restyles only the lines `mutation` covers as plain text, for when syntax highlighting is off.
    private func refreshPlainHighlights(after mutation: TextMutation) {
        guard isMutationApplicable(mutation, lineCount: fileLineCount) else {
            refreshHighlights()
            return
        }
        let style = colorScheme.editorText
        let replacement = textBuffer.lines(in: mutation.updatedLineRange)
            .map { line in
                [StyledSpan(text: line, style: style)]
            }
        highlightedLines.replaceSubrange(mutation.originalLineRange, with: replacement)
    }

    private func isMutationApplicable(_ mutation: TextMutation, lineCount: Int) -> Bool {
        mutation.originalLineRange.lowerBound >= 0
            && mutation.originalLineRange.upperBound <= highlightedLines.count
            && mutation.updatedLineRange.lowerBound >= 0
            && mutation.updatedLineRange.upperBound <= lineCount
    }

    /// Runs one full pass over a snapshot of the document on a detached task, which installs the result on the main
    /// actor, and waits for it. A buffer whose post-load pass is still running is left to that pass, which highlights
    /// and measures it too.
    func performFullHighlight() async {
        let highlightsSyntax = syntaxHighlightingEnabled
        guard highlightsSyntax || cachedMaxLineWidth == nil,
            bufferManager.activeBuffer?.postOpenProcessingTask == nil
        else { return }
        let request = currentHighlightRequest
        let input = FullHighlightInput(
            textBuffer: textBuffer,
            language: currentLanguage,
            grammarLanguage: qualifiedGrammarLanguage,
            theme: syntaxTheme,
            highlightsSyntax: highlightsSyntax,
            tabSize: config.editor.tabSize,
            clock: clock
        )
        let compute = fullHighlightCompute
        let work = taskProvider.detachedTask(role: .work) { [weak self] in
            let result = await compute(input)
            guard !Task.isCancelled else { return }
            await self?.installFullHighlight(result, for: request)
        }
        fullHighlightWorkTask = work
        await work.value
        if fullHighlightWorkTask == work { fullHighlightWorkTask = nil }
    }

    /// Installs a finished pass while the buffer, its version, its text and the refresh the pass followed are still
    /// the ones it read. A pass its own document has outrun asks for another, since the edits that outran it may not.
    private func installFullHighlight(_ result: FullHighlightResult, for request: HighlightRequest) {
        let current = currentHighlightRequest
        guard request == current, result.highlightedLines.map({ $0.count == fileLineCount }) ?? true else {
            if request.bufferID == current.bufferID { requestFullHighlight() }
            return
        }
        if let highlightedLines = result.highlightedLines {
            replaceHighlightedLines(with: LineHighlights(highlightedLines))
            bufferManager.activeBuffer?.grammarHighlightedText =
                result.isFromGrammar
                ? HighlightedText(documentVersion: request.documentVersion, contentHash: request.contentHash) : nil
        }
        cachedMaxLineWidth = result.maxLineWidth
        markContentAllDirty()
        renderRefreshSource?.invalidate()
    }

    /// Installs `lines` and retires the previous highlights: freeing a large document's spans one heap object at a
    /// time held the main actor for 75 ms at a million lines.
    private func replaceHighlightedLines(with lines: LineHighlights) {
        let previous = RetiredStorage(highlights: highlightedLines)
        highlightedLines = lines
        retire(consume previous)
    }

    /// The active document's highlights, rope and line and text caches, `closedBuffer` and what a reload's buffer let
    /// go of, to hand to `retire` once the state has replaced them, so that the last reference to each goes with the
    /// consumer.
    func activeDocumentStorage(
        closing closedBuffer: DocumentBuffer? = nil,
        replaced: consuming DocumentBuffer.ReplacedContents? = nil
    ) -> RetiredStorage {
        RetiredStorage(
            highlights: highlightedLines,
            textBuffer: textBuffer,
            fileLines: cachedFileLines,
            documentText: cachedDocumentText,
            buffer: closedBuffer,
            replaced: replaced
        )
    }

    /// The preview buffer an open in preview mode replaces, and the active document's storage when it is that buffer.
    func replacedPreviewStorage() -> RetiredStorage {
        guard config.tabRibbon.persistence == .preview, let index = bufferManager.previewIndex else {
            return RetiredStorage()
        }
        let preview = bufferManager.buffers[index]
        return index == bufferManager.activeIndex
            ? activeDocumentStorage(closing: preview) : RetiredStorage(buffer: preview)
    }

    private var currentHighlightRequest: HighlightRequest {
        let buffer = bufferManager.activeBuffer
        return HighlightRequest(
            bufferID: buffer.map(ObjectIdentifier.init),
            documentVersion: buffer?.documentVersion ?? 0,
            contentHash: textBuffer.contentHash,
            generation: highlightGeneration
        )
    }

    /// Asks the consumer for a full pass; the requests of a burst make one pass.
    func requestFullHighlight() {
        fullHighlightContinuation.yield(())
    }
}

// MARK: - Full-document highlighting

extension EditorState {
    /// What a full pass reads: a snapshot of the rope, O(1) to take, and the settings to highlight and measure with.
    struct FullHighlightInput: Sendable {
        let textBuffer: TextBuffer
        let language: String?
        /// The language whose grammar the pass tries first, when the buffer's grammar qualified (book D36).
        let grammarLanguage: String?
        let theme: Theme
        /// False when syntax highlighting is off: the pass then only measures, as a line without spans draws plain.
        let highlightsSyntax: Bool
        let tabSize: Int
        /// The clock `grammarPassDeadline` runs on.
        let clock: any Clock<Duration>
    }

    /// A full pass's product: the spans of every line, unless it only measured, and the widest line's display width.
    struct FullHighlightResult: Sendable {
        let highlightedLines: [[StyledSpan]]?
        let maxLineWidth: Int
        /// Whether `highlightedLines` hold the grammar's color, not the lexer's.
        var isFromGrammar = false
    }

    /// Storage the state has let go of, which the consumer `init` starts frees off the main actor. A large document's
    /// storage frees one heap object at a time: a million lines of spans held the main actor for 70-110 ms when a
    /// close or a reload let go of them there.
    struct RetiredStorage: Sendable {
        var highlights = LineHighlights()
        var textBuffer: TextBuffer?
        var fileLines: [String]?
        var documentText: String?
        /// A closed tab's buffer, with its undo history and its own copy of the highlights.
        var buffer: DocumentBuffer?
        /// What a reload's buffer let go of: an inactive tab's highlights are held there alone.
        var replaced: DocumentBuffer.ReplacedContents?
    }

    /// The state a full pass starts from; its result is installed only while the state is unchanged.
    struct HighlightRequest: Equatable, Sendable {
        /// The active buffer, so a pass started in another tab never lands in this one.
        let bufferID: ObjectIdentifier?
        /// The buffer's version, which every edit, undo and redo advances.
        let documentVersion: Int
        /// The rope's O(1) hash, for text replaced without a buffer or a version.
        let contentHash: Int
        /// The refresh the pass follows, for a theme, language or setting changed since.
        let generation: UInt64
    }

    /// The widest line of the document, and the document highlighted in one scan, so that a comment or string spanning
    /// lines is styled as one: from the qualified grammar when the input names one and its parse passes the quality gate
    /// within `grammarPassDeadline`, lexically otherwise. Reads the rope's bytes without caching its text, since the
    /// live buffer and the undo history share the storage.
    /// - Complexity: O(document bytes), plus the grammar's parse.
    nonisolated static func computeFullHighlight(_ input: FullHighlightInput) async -> FullHighlightResult {
        let maxLineWidth = TextDocument.computeMaxLineWidth(in: input.textBuffer, tabSize: input.tabSize)
        guard input.highlightsSyntax else {
            return FullHighlightResult(highlightedLines: nil, maxLineWidth: maxLineWidth)
        }
        let rope = input.textBuffer.ropeSnapshot
        let source = String(decoding: rope.bytes(in: 0 ..< rope.byteCount), as: UTF8.self)
        if let grammarLanguage = input.grammarLanguage,
            let lines = await grammarHighlight(
                of: source,
                language: grammarLanguage,
                theme: input.theme,
                clock: input.clock
            )
        {
            return FullHighlightResult(highlightedLines: lines, maxLineWidth: maxLineWidth, isFromGrammar: true)
        }
        let session = LanguageHighlighter.makeSession(
            language: input.language,
            theme: input.theme,
            preferGrammar: false
        )
        return FullHighlightResult(
            highlightedLines: session.highlightDocument(source: source),
            maxLineWidth: maxLineWidth
        )
    }

    /// `source` highlighted from `language`'s grammar; nil when the parse fails the quality gate, or when it outlasts
    /// `grammarPassDeadline` on `clock`, which cancels it.
    nonisolated private static func grammarHighlight(
        of source: String,
        language: String,
        theme: Theme,
        clock: any Clock<Duration>
    ) async -> [[StyledSpan]]? {
        await withTaskGroup(of: [[StyledSpan]]?.self) { group in
            group.addTask {
                LanguageHighlighter.makeSession(language: language, theme: theme)
                    .grammarHighlightedDocument(source: source)
            }
            group.addTask {
                try? await clock.sleep(for: grammarPassDeadline)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
