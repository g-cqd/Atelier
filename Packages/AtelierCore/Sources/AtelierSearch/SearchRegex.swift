internal import AemiRegex

/// An immutable linear-time `AemiRegex` expression for bounded search (immune to ReDoS backtracking);
/// falls back to `BacktrackingPattern` only for patterns requiring lookarounds or backreferences.
public struct SearchRegex: Sendable {
    enum Engine: Sendable {
        case linear(Pattern)
        case backtracking(BacktrackingPattern)
        /// Pure Unicode UAX #29 extended grapheme cluster match (`\X`).
        case grapheme
    }

    let engine: Engine

    init(pattern: String, caseSensitive: Bool) throws {
        if pattern == "\\X" {
            self.engine = .grapheme
            return
        }
        let source = caseSensitive ? pattern : "(?i)\(pattern)"
        do {
            self.engine = .linear(try Pattern(source))
        } catch {
            self.engine = .backtracking(try BacktrackingPattern(source, dialect: .pcre2))
        }
    }

    /// Escapes regex metacharacters so literal text matches verbatim.
    static func escapeLiteral(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
                case "\\", ".", "+", "*", "?", "^", "$", "(", ")", "[", "]", "{", "}", "|":
                    out.append("\\")
                    out.append(ch)
                default:
                    out.append(ch)
            }
        }
        return out
    }
}
