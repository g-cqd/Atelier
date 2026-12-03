internal import AemiRegex
import Foundation
import os

/// Bounds `AemiRegex` matching against task cancellation and a cooperative file deadline.
enum RegexMatcher {
    private static let logger = Logger(subsystem: "com.kittytui.search", category: "regex")

    /// What one file's regex pass may spend before the remaining lines are skipped.
    static let fileBudget: Duration = .milliseconds(500)

    /// Converts a UTF-8 byte range in `text` to a `Range<String.Index>` aligned to valid scalar boundaries.
    /// Columns along one line, counted in characters as matches advance through it, from the previous match rather than the line
    /// start (measuring each from the start is quadratic in a line with many hits). A match that starts before the previous one
    /// ended has none.
    struct Columns {
        private let line: String
        private var cursor: String.Index
        private var column = 0

        init(_ line: String) {
            self.line = line
            cursor = line.startIndex
        }

        /// Where the next match search starts: the end of the previous one.
        var resume: String.Index { cursor }

        /// The columns `range` spans, or nil when it starts before the previous match ended.
        mutating func of(_ range: Range<String.Index>) -> (start: Int, end: Int)? {
            guard range.lowerBound >= cursor else { return nil }
            let start = column + line.distance(from: cursor, to: range.lowerBound)
            let end = start + line.distance(from: range.lowerBound, to: range.upperBound)
            cursor = range.upperBound
            column = end
            return (start, end)
        }
    }

    static func stringRange(_ byteRange: Range<Int>, in text: String) -> Range<String.Index>? {
        let utf8 = text.utf8
        guard byteRange.lowerBound >= 0, byteRange.upperBound <= utf8.count,
            let lo = utf8.index(utf8.startIndex, offsetBy: byteRange.lowerBound, limitedBy: utf8.endIndex),
            let hi = utf8.index(utf8.startIndex, offsetBy: byteRange.upperBound, limitedBy: utf8.endIndex),
            lo.samePosition(in: text) != nil,
            hi.samePosition(in: text) != nil
        else { return nil }
        return lo ..< hi
    }

    /// Enumerates matches until completion, cancellation, `deadline`, or a false callback result.
    /// `body` receives the matched UTF-8 byte range and an optional `AemiRegex.Match` for capture groups.
    @discardableResult
    static func enumerate(
        _ regex: SearchRegex,
        in text: String,
        deadline: ContinuousClock.Instant,
        body: (Range<Int>, Match?) -> Bool
    ) -> Bool {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
        var completed = true
        switch regex.engine {
            case .grapheme:
                var bytePos = 0
                for ch in text {
                    if Task.isCancelled || ContinuousClock.now >= deadline {
                        completed = false
                        break
                    }
                    let len = ch.utf8.count
                    let range = bytePos ..< (bytePos + len)
                    bytePos += len
                    if !body(range, nil) {
                        completed = false
                        break
                    }
                }
            case .linear(let pattern):
                pattern.forEachMatch(in: text) { match in
                    if Task.isCancelled {
                        completed = false
                        return false
                    }
                    if ContinuousClock.now >= deadline {
                        logger.warning("Regular expression exceeded its time budget; remaining matches skipped")
                        completed = false
                        return false
                    }
                    if !body(match.range, match) {
                        completed = false
                        return false
                    }
                    return true
                }
            case .backtracking(let pattern):
                let bytes = Array(text.utf8)
                var pos = 0
                var previousEnd = -1
                while pos <= bytes.count {
                    if Task.isCancelled || ContinuousClock.now >= deadline {
                        completed = false
                        break
                    }
                    guard let match = try? pattern.firstMatch(in: bytes, from: pos) else { break }
                    var accept = true
                    if match.range.upperBound == pos {
                        if match.range.lowerBound == previousEnd { accept = false }
                        pos += 1
                    } else {
                        pos = match.range.upperBound
                    }
                    previousEnd = match.range.upperBound
                    if accept, !body(match.range, match) {
                        completed = false
                        break
                    }
                }
        }
        return completed
    }
}
