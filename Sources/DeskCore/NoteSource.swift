import Foundation

struct NoteSource {
    enum Style {
        case body, heading(Int), code
    }

    struct Formula: Equatable {
        let latex: String?
        let original: String
        let display: Bool
    }

    enum Line {
        case prose(String, Style)
        case formula(Formula)
    }

    enum Fragment {
        case text(String)
        case formula(Formula)
    }

    static func lines(in source: String) -> [Line] {
        let rows = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Line] = []
        var row = 0
        var fence: String?
        while row < rows.count {
            let line = rows[row]
            let content = line.drop(while: \.isWhitespace)
            let marker = String(content.prefix(while: { $0 == content.first && ($0 == "\u{60}" || $0 == "~") }))
            if let open = fence {
                if marker.hasPrefix(open), content.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
                    fence = nil
                } else {
                    result.append(.prose(line, .code))
                }
            } else if marker.count >= 3 {
                fence = marker
            } else if let pair = displayDelimiters.first(where: { content.hasPrefix($0.open) }) {
                let rest = String(content.dropFirst(pair.open.count))
                var closingRow = row
                var end = closingDelimiter(pair.close, in: rest)
                while end == nil, closingRow + 1 < rows.count {
                    closingRow += 1
                    let candidate = rows[closingRow].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(pair.open), !candidate.hasPrefix(pair.close) { break }
                    end = closingDelimiter(pair.close, in: rows[closingRow])
                }
                if let end {
                    let closingLine = closingRow == row ? rest : rows[closingRow]
                    let latex = closingRow == row ? String(rest[..<end.lowerBound])
                        : ([rest] + Array(rows[(row + 1)..<closingRow]) + [String(closingLine[..<end.lowerBound])]).joined(separator: "\n")
                    result.append(.formula(Formula(latex: latex, original: pair.open + latex + pair.close, display: true)))
                    let after = String(closingLine[end.upperBound...])
                    if !after.trimmingCharacters(in: .whitespaces).isEmpty {
                        result.append(.prose(after, .body))
                    }
                    row = closingRow
                } else {
                    result.append(.formula(Formula(latex: nil, original: line, display: true)))
                }
            } else {
                let heading = content.prefix(while: { $0 == "#" })
                let title = content.dropFirst(heading.count)
                if !heading.isEmpty, heading.count <= 6, title.first?.isWhitespace == true {
                    result.append(.prose(String(title.drop(while: \.isWhitespace)), .heading(heading.count)))
                } else {
                    result.append(.prose(line, .body))
                }
            }
            row += 1
        }
        return result
    }

    static func fragments(in text: String) -> [Fragment] {
        var result: [Fragment] = []
        var cursor = text.startIndex
        var pending = cursor
        while cursor < text.endIndex {
            let char = text[cursor]
            if char == "\u{60}" {
                let marker = text[cursor...].prefix(while: { $0 == "\u{60}" })
                let after = marker.endIndex
                cursor = closingCodeSpan(String(marker), in: text, from: after)?.upperBound ?? after
                continue
            }
            let explicit = text[cursor...].hasPrefix(#"\("#)
            let after = text.index(cursor, offsetBy: explicit ? 2 : 1)
            if explicit || (char == "$" && text[cursor...].hasPrefix("$$") == false
                            && (cursor == text.startIndex || text[text.index(before: cursor)] != "$")
                            && after < text.endIndex && !text[after].isWhitespace) {
                let closing = explicit ? #"\)"# : "$"
                var end = closingDelimiter(closing, in: text, from: after)
                if !explicit, let found = end,
                   (found.lowerBound == after || text[text.index(before: found.lowerBound)].isWhitespace
                    || (found.upperBound < text.endIndex && (text[found.upperBound].isNumber || text[found.upperBound] == "$"))) {
                    end = nil
                }
                if let end {
                    if pending < cursor { result.append(.text(String(text[pending..<cursor]))) }
                    result.append(.formula(Formula(latex: String(text[after..<end.lowerBound]),
                                                  original: String(text[cursor..<end.upperBound]), display: false)))
                    cursor = end.upperBound
                    pending = cursor
                    continue
                }
                if explicit {
                    if pending < cursor { result.append(.text(String(text[pending..<cursor]))) }
                    result.append(.formula(Formula(latex: nil, original: String(text[cursor...]), display: false)))
                    return result
                }
            }
            // A backslash escapes the next character unless it is an explicit math opener.
            cursor = char == "\\" && after < text.endIndex ? text.index(after: after) : after
        }
        if pending < cursor { result.append(.text(String(text[pending..<cursor]))) }
        return result
    }

    private static let displayDelimiters = [(open: #"\["#, close: #"\]"#), (open: "$$", close: "$$")]

    private static func closingDelimiter(_ delimiter: String, in source: String,
                                         from start: String.Index? = nil) -> Range<String.Index>? {
        var index = start ?? source.startIndex
        while index < source.endIndex {
            if source[index...].hasPrefix(delimiter) {
                return index..<source.index(index, offsetBy: delimiter.count)
            }
            let next = source.index(after: index)
            index = source[index] == "\\" && next < source.endIndex ? source.index(after: next) : next
        }
        return nil
    }

    private static func closingCodeSpan(_ marker: String, in source: String,
                                        from start: String.Index) -> Range<String.Index>? {
        var index = start
        while index < source.endIndex {
            if source[index] == "\u{60}" {
                let run = source[index...].prefix(while: { $0 == "\u{60}" })
                if run.count == marker.count { return index..<run.endIndex }
                index = run.endIndex
            } else {
                index = source.index(after: index)
            }
        }
        return nil
    }
}
