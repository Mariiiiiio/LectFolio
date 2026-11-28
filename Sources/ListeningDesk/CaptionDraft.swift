import DeskCore
import Foundation

struct CaptionDraft {
    let id = UUID()
    let start: Double
    var end: Double
    var english: String
    var translation: CaptionTranslation?
    var translations: [CaptionTranslation] = []

    static func stablePrefix(before: String, after: String) -> String {
        zip(before.split(whereSeparator: \.isWhitespace), after.split(whereSeparator: \.isWhitespace))
            .prefix(while: { $0.0 == $0.1 }).map(\.0).joined(separator: " ")
    }

    static func isPhrase(_ text: String) -> Bool {
        let count = text.split(whereSeparator: \.isWhitespace).count
        return count >= 3 || (count >= 2 && text.last.map { ".?!".contains($0) } == true)
    }

    func contains(_ prefix: String) -> Bool {
        english == prefix || english.hasPrefix(prefix + " ")
    }
}
