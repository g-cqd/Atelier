import AemiCore
import AtelierGrammar
public import AtelierGrammarCorpus
import AtelierLexers
import AtelierParser
import AtelierQuery
public import AtelierSyntaxModel
import Foundation
import Synchronization
import TerminalKitStyle
import os

/// Highlighter signposts, so Instruments can attribute frame time to parsing, merging and each kind of highlight.
let highlighterSignposter = OSSignposter(
    subsystem: "com.kittytui.syntax",
    category: "highlight"
)

public enum LanguageHighlighter: Sendable {
    /// Maximum source size in bytes for grammar-backed highlighting, the grammar tier's (`GrammarEngine`).
    public static let maxGrammarSourceBytes = GrammarEngine.maxSourceBytes

    /// The share of a document's bytes, in percent, under ERROR nodes at which the document is highlighted lexically
    /// rather than from its grammar.
    public static let maxErrorBytePercent = GrammarEngine.maxErrorBytePercent

    static func passesQualityGate(_ tree: SyntaxTree) -> Bool {
        GrammarEngine.passesQualityGate(tree)
    }

    public static func grammarTier(
        record: GrammarTierRecord = GrammarTierRecord(),
        deadline: Duration = GrammarTier.defaultDeadline
    ) -> GrammarTier {
        GrammarTier(artifacts: .shared, record: record, deadline: deadline)
    }

    public final class Session {
        enum Strategy {
            case grammar(GrammarSession)
            case fallback
        }

        final class GrammarSession {
            let engine: GrammarEngine
            let scanner: (any GrammarExternalScanner)?
            var query: Query { engine.query }
            let highlighter: Highlighter
            let scratch = HighlightScratch()
            var lastParsedSourceHash: Int?
            var lastParsedTree: SyntaxTree?
            private(set) var passesQualityGate = true

            init(engine: GrammarEngine, theme: Theme) {
                self.engine = engine
                scanner = engine.makeScanner()
                highlighter = Highlighter(theme: theme)
            }

            func parseTree(for source: String) throws(ParseError) -> SyntaxTree {
                let sourceHash = source.hashValue
                if let cached = lastParsedTree,
                    let cachedHash = lastParsedSourceHash,
                    cachedHash == sourceHash,
                    cached.source.utf8.count == source.utf8.count,
                    cached.source == source
                {
                    return cached
                }
                let tree: SyntaxTree
                do {
                    tree = try engine.parse(source, externalScanner: scanner)
                } catch {
                    lastParsedSourceHash = nil
                    lastParsedTree = nil
                    passesQualityGate = false
                    throw error
                }
                lastParsedSourceHash = sourceHash
                lastParsedTree = tree
                passesQualityGate = LanguageHighlighter.passesQualityGate(tree)
                return tree
            }
        }

        let language: String?
        let lexicalLanguage: Language
        let theme: Theme
        var strategy: Strategy
        var splitScratch = SplitLinesScratch()
        lazy var resolver = RoleBasedThemeResolver(precomputingStylesOf: theme)

        /// Optional semantic token provider (e.g. LSP) for `.semantic` layer merging.
        public var semanticProvider: (any SemanticTokenProvider)?

        /// URI used when requesting semantic tokens from the provider.
        public var documentURI: String?

        public var prefersLineInput: Bool {
            if case .fallback = strategy {
                return true
            }
            return false
        }

        public var isGrammarBacked: Bool {
            if case .grammar(let grammarSession) = strategy {
                return grammarSession.passesQualityGate
            }
            return false
        }

        public init(
            language: String?,
            theme: Theme = .monokai,
            preferGrammar: Bool = true
        ) {
            self.language = language
            self.lexicalLanguage = language.flatMap(Language.init(name:)) ?? .plain
            self.theme = theme
            if preferGrammar,
                let language,
                let artifacts = SyntaxArtifactsCache.shared.artifacts(for: language),
                let engine = GrammarEngine(artifacts)
            {
                strategy = .grammar(GrammarSession(engine: engine, theme: theme))
            } else {
                strategy = .fallback
            }
        }

        public func highlightDocument(source: String) -> [[StyledSpan]] {
            let interval = highlighterSignposter.beginInterval("highlightDocument")
            defer { highlighterSignposter.endInterval("highlightDocument", interval) }
            return grammarHighlightedDocument(source: source) ?? lexicalLines(source: source)
        }

        public func grammarHighlightedDocument(source: String) -> [[StyledSpan]]? {
            guard case .grammar(let grammarSession) = strategy,
                source.utf8.count <= LanguageHighlighter.maxGrammarSourceBytes,
                let tree = try? grammarSession.parseTree(for: source),
                grammarSession.passesQualityGate
            else { return nil }
            let spans = grammarSession.highlighter.highlight(
                source: source,
                tree: tree,
                query: grammarSession.query,
                scratch: grammarSession.scratch
            )
            return splitDocumentSpans(
                spans,
                source: source,
                defaultStyle: theme.defaultStyle,
                scratch: &splitScratch
            )
        }

        public func highlightDocumentTokens(source: String) -> [HighlightToken] {
            switch strategy {
                case .grammar(let gs):
                    guard source.utf8.count <= LanguageHighlighter.maxGrammarSourceBytes else {
                        return []
                    }
                    do {
                        let tree = try gs.parseTree(for: source)
                        guard gs.passesQualityGate else { return [] }
                        return gs.engine.tokens(in: tree)
                    } catch {
                        return []
                    }
                case .fallback:
                    return []
            }
        }

        public func highlightDocumentMerged(source: String) async -> [[StyledSpan]] {
            let lexicalTokens = buildLexicalTokens(source: source)
            let structuralTokens = highlightDocumentTokens(source: source)
            var semanticTokens: [HighlightToken] = []
            if let provider = semanticProvider, let uri = documentURI {
                semanticTokens = (try? await provider.semanticTokens(for: uri)) ?? []
            }
            let allTokens = lexicalTokens + structuralTokens + semanticTokens
            guard !allTokens.isEmpty else {
                return highlightDocument(source: source)
            }
            let merged = HighlightMerger.merge(allTokens, sourceByteCount: source.utf8.count)
            let spans = HighlightMerger.resolveToSpans(
                tokens: merged,
                source: source,
                resolver: resolver,
                defaultStyle: theme.defaultStyle
            )
            var scratch = splitScratch
            return splitDocumentSpans(
                spans,
                source: source,
                defaultStyle: theme.defaultStyle,
                scratch: &scratch
            )
        }

        func buildLexicalTokens(source: String) -> [HighlightToken] {
            LexicalHighlightEngine().highlight(utf8: Array(source.utf8), language: lexicalLanguage)
        }

        func lexicalLines(source: String) -> [[StyledSpan]] {
            let utf8 = Array(source.utf8)
            return HighlightMerger.resolveToLines(
                tokens: LexicalHighlightEngine().highlight(utf8: utf8, language: lexicalLanguage),
                utf8: utf8,
                resolver: resolver,
                defaultStyle: theme.defaultStyle
            )
        }
    }
}

struct SplitLinesScratch {
    var lines: [[StyledSpan]] = []
}

func splitDocumentSpans(
    _ spans: [StyledSpan],
    source: String,
    defaultStyle: Style,
    scratch: inout SplitLinesScratch
) -> [[StyledSpan]] {
    if source.isEmpty {
        return [[StyledSpan(text: "", style: defaultStyle)]]
    }
    scratch.lines.removeAll(keepingCapacity: true)
    scratch.lines.append([])

    for span in spans {
        let text = span.text
        var searchStart = text.startIndex
        while searchStart < text.endIndex {
            guard let nlIndex = text[searchStart...].firstIndex(of: "\n") else {
                scratch.lines[scratch.lines.count - 1]
                    .append(StyledSpan(text: String(text[searchStart...]), style: span.style))
                break
            }
            if nlIndex > searchStart {
                scratch.lines[scratch.lines.count - 1]
                    .append(StyledSpan(text: String(text[searchStart ..< nlIndex]), style: span.style))
            }
            scratch.lines.append([])
            searchStart = text.index(after: nlIndex)
        }
    }

    if source.last == "\n" {
        scratch.lines.append([])
    }
    return scratch.lines.isEmpty ? [[StyledSpan(text: "", style: defaultStyle)]] : scratch.lines
}
