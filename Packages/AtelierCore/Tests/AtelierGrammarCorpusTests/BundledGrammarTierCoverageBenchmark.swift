import AtelierHighlighting
import AtelierSyntaxModel
import Foundation
import Synchronization
import Testing

@testable import AtelierGrammarCorpus

/// Atelier#2: each grammar the issue named highlights a small real document from its grammar, external scanners
/// included, not through the lexical tier. Opt-in with `GDV_BENCH`: the first run compiles five tables (minutes for
/// Python and JavaScript), which later runs read from the table cache.
@Suite
struct BundledGrammarTierCoverageBenchmark {
    private static let samples: [(Language, String)] = [
        (.json, "{\"a\": 1, \"b\": [true, null, \"x\"]}"),
        (.python, "def f(x):\n    return x + 1\n\nclass A:\n    pass\n"),
        (.swift, "struct S {\n    let x = 1\n    func f() -> Int { x }\n}\n"),
        (.yaml, "a: 1\nb:\n  - x\n  - y\n"),
        (.javascript, "function f(a) {\n  return a.b + `t${a}`;\n}\n")
    ]

    private static func request(_ text: String, language: Language) -> TierRequest {
        var lines: [Range<Int>] = []
        var start = 0
        for (offset, byte) in text.utf8.enumerated() where byte == UInt8(ascii: "\n") {
            lines.append(start ..< offset)
            start = offset + 1
        }
        lines.append(start ..< text.utf8.count)
        return TierRequest(
            revision: SourceRevision(documentID: "sample", language: language, key: .content(UUID().uuidString)),
            text: text,
            lineRanges: lines,
            visibleLines: 0 ..< lines.count
        )
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GDV_BENCH"] != nil))
    func `json, python, swift, yaml and javascript highlight from their grammars`() async throws {
        let corpus = try GrammarCorpus.bundled()
        let artifacts = SyntaxArtifactsCache(
            registry: GrammarRegistry(
                cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "atelier-bench-grammar-tables"),
                bundledManifest: try corpus.manifest()
            ),
            grammarsDirectory: corpus.grammarsDirectory
        )
        for (language, text) in Self.samples {
            let updates = Mutex<[TierUpdate]>([])
            try await GrammarTier(artifacts: artifacts)
                .run(Self.request(text, language: language)) { update in updates.withLock { $0.append(update) } }
            let all = updates.withLock { $0 }
            let roles = Set(all.flatMap { $0.tokens.flatMap { $0.map(\.role) } })
            #expect(!all.isEmpty, "\(language.name): no update")
            #expect(all.allSatisfy { $0.layer == .structural && $0.coverage == .complete }, "\(language.name)")
            #expect(roles.count >= 3, "\(language.name): \(roles)")
        }
    }
}
