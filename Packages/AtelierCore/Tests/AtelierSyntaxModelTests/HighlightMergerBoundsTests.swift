import Testing

@testable import AtelierSyntaxModel

/// The merger paints only the source's bytes: a token is clipped to them, and one with none of them is left out.
struct HighlightMergerBoundsTests {
    /// A grammar's query, run over one chunk of a file, captures the children of a node that overlaps the chunk even when
    /// they lie past its end; GitDiffViewer trapped on such a token, which starts past the bytes it merges.
    @Test
    func `a token that starts past the end of the source is left out`() {
        let tokens = [
            HighlightToken(byteRange: 2 ..< 6, role: .string, layer: .structural),
            HighlightToken(byteRange: 14 ..< 20, role: .keyword, layer: .structural)
        ]
        #expect(
            HighlightMerger.merge(tokens, sourceByteCount: 10) == [
                HighlightToken(byteRange: 2 ..< 6, role: .string, layer: .structural)
            ]
        )
    }

    @Test
    func `a token that starts at the end of the source is left out`() {
        let tokens = [HighlightToken(byteRange: 10 ..< 12, role: .keyword, layer: .structural)]
        #expect(HighlightMerger.merge(tokens, sourceByteCount: 10).isEmpty)
    }

    @Test
    func `a token that ends before the start of the source is left out`() {
        let tokens = [
            HighlightToken(byteRange: -6 ..< -2, role: .keyword, layer: .structural),
            HighlightToken(byteRange: 0 ..< 3, role: .string, layer: .structural)
        ]
        #expect(
            HighlightMerger.merge(tokens, sourceByteCount: 10) == [
                HighlightToken(byteRange: 0 ..< 3, role: .string, layer: .structural)
            ]
        )
    }

    @Test
    func `a token that crosses the end of the source keeps the bytes within it`() {
        let tokens = [HighlightToken(byteRange: 7 ..< 15, role: .comment, layer: .structural)]
        #expect(
            HighlightMerger.merge(tokens, sourceByteCount: 10) == [
                HighlightToken(byteRange: 7 ..< 10, role: .comment, layer: .structural)
            ]
        )
    }
}
