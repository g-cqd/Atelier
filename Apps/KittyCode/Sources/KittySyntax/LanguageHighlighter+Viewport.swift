public import AemiCore
import AtelierGrammar
import AtelierGrammarCorpus
import AtelierLexers
import AtelierSyntaxModel
import Foundation
import TerminalKitStyle

extension LanguageHighlighter.Session {
    /// Highlights only the visible lines, querying the tree over their byte range; without a usable parse the
    /// lexical engine scans them instead.
    public func highlightViewport(source: String, visibleLineRange: Range<Int>) -> [[StyledSpan]] {
        guard !source.isEmpty else {
            return [[StyledSpan(text: "", style: theme.defaultStyle)]]
        }
        guard case .grammar(let gs) = strategy,
            source.utf8.count <= LanguageHighlighter.maxGrammarSourceBytes,
            let tree = try? gs.parseTree(for: source),
            gs.passesQualityGate
        else {
            return viewportFallback(source: source, visibleLineRange: visibleLineRange)
        }

        let byteRange = lineRangeToByteRange(source: source, lineRange: visibleLineRange)
        let tokens = gs.engine.tokens(in: tree, byteRange: byteRange)
        guard !tokens.isEmpty else {
            return viewportFallback(source: source, visibleLineRange: visibleLineRange)
        }

        let viewportSource = extractViewportSource(source: source, byteRange: byteRange)
        let localTokens = Self.localizeTokens(tokens, relativeTo: byteRange, maxLength: viewportSource.utf8.count)
        let merged = HighlightMerger.merge(localTokens, sourceByteCount: viewportSource.utf8.count)
        let spans = HighlightMerger.resolveToSpans(
            tokens: merged,
            source: viewportSource,
            resolver: resolver,
            defaultStyle: theme.defaultStyle
        )
        var scratch = splitScratch
        return splitDocumentSpans(spans, source: viewportSource, defaultStyle: theme.defaultStyle, scratch: &scratch)
    }

    /// The three-layer merge restricted to the visible lines, for a first render ahead of
    /// `highlightDocumentMerged(source:)`.
    public func highlightViewportMerged(
        source: String,
        visibleLineRange: Range<Int>
    ) async -> [[StyledSpan]] {
        guard !source.isEmpty else {
            return [[StyledSpan(text: "", style: theme.defaultStyle)]]
        }

        let byteRange = lineRangeToByteRange(source: source, lineRange: visibleLineRange)
        let viewportSource = extractViewportSource(source: source, byteRange: byteRange)
        let vpCount = viewportSource.utf8.count

        let lexicalTokens = LexicalHighlightEngine()
            .highlight(utf8: Array(viewportSource.utf8), language: lexicalLanguage)

        var structuralTokens: [HighlightToken] = []
        if case .grammar(let gs) = strategy,
            source.utf8.count <= LanguageHighlighter.maxGrammarSourceBytes,
            let tree = try? gs.parseTree(for: source),
            gs.passesQualityGate
        {
            let raw = gs.engine.tokens(in: tree, byteRange: byteRange)
            structuralTokens = Self.localizeTokens(raw, relativeTo: byteRange, maxLength: vpCount)
        }

        var semanticTokens: [HighlightToken] = []
        if let provider = semanticProvider, let uri = documentURI {
            let allSemantic = (try? await provider.semanticTokens(for: uri)) ?? []
            semanticTokens = Self.localizeTokens(allSemantic, relativeTo: byteRange, maxLength: vpCount)
        }

        let allTokens = lexicalTokens + structuralTokens + semanticTokens
        guard !allTokens.isEmpty else {
            return lexicalLines(source: viewportSource)
        }

        let merged = HighlightMerger.merge(allTokens, sourceByteCount: vpCount)
        let spans = HighlightMerger.resolveToSpans(
            tokens: merged,
            source: viewportSource,
            resolver: resolver,
            defaultStyle: theme.defaultStyle
        )
        var scratch = splitScratch
        return splitDocumentSpans(spans, source: viewportSource, defaultStyle: theme.defaultStyle, scratch: &scratch)
    }

    public func highlightLines<C: Collection>(_ lines: C) -> [[StyledSpan]]
    where C.Element == String {
        highlightJoinedLines(lines.joined(separator: "\n"))
    }

    public func highlightJoinedLines(_ text: String) -> [[StyledSpan]] {
        switch strategy {
            case .fallback:
                return lexicalLines(source: text)
            case .grammar:
                return highlightDocument(source: text)
        }
    }

    private static func localizeTokens(
        _ tokens: [HighlightToken],
        relativeTo byteRange: Range<Int>,
        maxLength: Int
    ) -> [HighlightToken] {
        tokens.compactMap { token in
            let start = token.byteRange.lowerBound - byteRange.lowerBound
            let end = token.byteRange.upperBound - byteRange.lowerBound
            guard start >= 0, end <= maxLength, start < end else { return nil }
            return HighlightToken(
                byteRange: start ..< end,
                role: token.role,
                modifiers: token.modifiers,
                layer: token.layer,
                priority: token.priority
            )
        }
    }

    private func lineRangeToByteRange(source: String, lineRange: Range<Int>) -> Range<Int> {
        let utf8 = source.utf8
        var lineStarts: [Int] = [0]
        for (i, byte) in utf8.enumerated() where byte == 0x0A {
            lineStarts.append(i + 1)
        }
        let startLine = min(lineRange.lowerBound, lineStarts.count - 1)
        let endLine = min(lineRange.upperBound, lineStarts.count)
        let startByte = lineStarts[max(startLine, 0)]
        let endByte = endLine < lineStarts.count ? lineStarts[endLine] : utf8.count
        return startByte ..< endByte
    }

    private func extractViewportSource(source: String, byteRange: Range<Int>) -> String {
        let utf8 = Array(source.utf8)
        let start = max(byteRange.lowerBound, 0)
        let end = min(byteRange.upperBound, utf8.count)
        guard start < end else { return "" }
        return String(decoding: utf8[start ..< end], as: UTF8.self)
    }

    private func extractVisibleLines(source: String, visibleLineRange: Range<Int>) -> [String] {
        let allLines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let start = max(visibleLineRange.lowerBound, 0)
        let end = min(visibleLineRange.upperBound, allLines.count)
        guard start < end else { return [""] }
        return Array(allLines[start ..< end])
    }

    private func viewportFallback(source: String, visibleLineRange: Range<Int>) -> [[StyledSpan]] {
        let lines = extractVisibleLines(source: source, visibleLineRange: visibleLineRange)
        return lexicalLines(source: lines.joined(separator: "\n"))
    }
}

extension LanguageHighlighter {
    public static func highlightDocument(
        source: String,
        language: String?,
        theme: Theme = .monokai
    ) -> [[StyledSpan]] {
        let useGrammar = source.utf8.count <= maxGrammarSourceBytes
        return Session(language: language, theme: theme, preferGrammar: useGrammar)
            .highlightDocument(source: source)
    }

    public static func highlightLine(
        _ line: String,
        language: String?,
        theme: Theme = .monokai
    ) -> [StyledSpan] {
        let utf8 = Array(line.utf8)
        let lexicalLanguage = language.flatMap(Language.init(name:)) ?? .plain
        return HighlightMerger.resolveToSpans(
            tokens: LexicalHighlightEngine().highlight(utf8: utf8, language: lexicalLanguage),
            utf8: utf8[...],
            resolver: RoleBasedThemeResolver(theme: theme),
            defaultStyle: theme.defaultStyle
        )
    }

    public static func makeSession(
        language: String?,
        theme: Theme = .monokai,
        preferGrammar: Bool = true
    ) -> Session {
        Session(language: language, theme: theme, preferGrammar: preferGrammar)
    }

    public static func detectLanguage(for filename: String) -> String? {
        if let registered = GrammarRegistry.shared.entry(forFilename: filename) {
            return registered.name
        }
        return BundledLanguageManifest.entry(forFilename: filename)?.name
    }

    public static var bundledLanguageNames: [String] {
        let bundled = BundledLanguageManifest.entries.map(\.name)
        let runtime = GrammarRegistry.shared.languageNames
        return Array(Set(bundled).union(runtime)).sorted()
    }

    public static func hasBundledResources(for language: String) -> Bool {
        if GrammarRegistry.shared.entry(forLanguage: language) != nil {
            return true
        }
        guard let entry = BundledLanguageManifest.entry(forLanguage: language) else {
            return false
        }
        return KittySyntaxResources.hasResource("grammar.json", for: entry)
            && KittySyntaxResources.hasResource("highlights.scm", for: entry)
    }

    public static func ensureArtifacts(
        for language: String,
        taskProvider: any TaskProvider = .default
    ) async -> Bool {
        await taskProvider.detachedTask(role: .work, priority: .userInitiated) {
            await SyntaxArtifactsCache.shared.loadIfNeeded(for: language)
            return SyntaxArtifactsCache.shared.artifacts(for: language) != nil
        }
        .value
    }

    @discardableResult
    public static func prewarmArtifacts<S: Sequence>(for languages: S) async -> Set<String>
    where S.Element == String {
        await SyntaxArtifactsCache.shared.prewarm(languages: languages)
    }
}
