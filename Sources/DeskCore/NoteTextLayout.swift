import AppKit
import CoreText
import SwiftMath

enum NoteTextLayout {
    enum Surface {
        case preview, compactPreview, paper

        var bodySize: CGFloat {
            switch self {
            case .preview: return 14
            case .compactPreview: return 12
            case .paper: return 11
            }
        }

        var color: NSColor { self == .paper ? .black : .labelColor }
        var spacing: CGFloat { self == .compactPreview ? 4 : 7 }
    }

    static func attributed(_ source: String, width: CGFloat, surface: Surface) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for line in NoteSource.lines(in: source) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacing = surface.spacing
            let style: NoteSource.Style
            switch line {
            case .prose(_, let value): style = value
            case .formula: style = .body; paragraph.alignment = .center
            }
            let font = font(for: style, surface: surface)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: surface.color, .paragraphStyle: paragraph
            ]
            switch line {
            case .prose(let text, .code):
                result.append(NSAttributedString(string: text, attributes: attributes))
            case .prose(let text, _):
                appendProse(text, to: result, attributes: attributes, font: font, width: width, surface: surface)
            case .formula(let formula):
                result.append(render(formula, width: width, surface: surface, attributes: attributes))
            }
            result.append(NSAttributedString(string: "\n", attributes: attributes))
        }
        return result
    }

    private static func font(for style: NoteSource.Style, surface: Surface) -> NSFont {
        switch style {
        case .body: return .systemFont(ofSize: surface.bodySize)
        case .heading(let depth):
            return .systemFont(ofSize: surface.bodySize + (depth <= 2 ? 4 : 2), weight: .semibold)
        case .code: return .monospacedSystemFont(ofSize: surface.bodySize, weight: .regular)
        }
    }

    private static func appendProse(_ text: String, to result: NSMutableAttributedString,
                                    attributes: [NSAttributedString.Key: Any], font: NSFont,
                                    width: CGFloat, surface: Surface) {
        let fragments = NoteSource.fragments(in: text)
        let formulas = fragments.compactMap { fragment -> NoteSource.Formula? in
            if case .formula(let formula) = fragment { return formula }
            return nil
        }
        let textCharacters = Set(text)
        let marker = (0xE000...0xF8FF).lazy.compactMap(UnicodeScalar.init).map(Character.init)
            .first(where: { !textCharacters.contains($0) })
        if let marker, !formulas.isEmpty {
            let marked = fragments.map { fragment in
                switch fragment {
                case .text(let value): return value
                case .formula: return String(marker)
                }
            }.joined()
            let parsed = markdown(marked)
            if parsed.characters.filter({ $0 == marker }).count == formulas.count {
                var index = 0
                for run in parsed.runs {
                    let parts = String(parsed.characters[run.range]).split(separator: marker, omittingEmptySubsequences: false)
                    let runAttributes = styling(run.inlinePresentationIntent, base: attributes, font: font)
                    for (offset, part) in parts.enumerated() {
                        if offset > 0 {
                            result.append(render(formulas[index], width: width, surface: surface, attributes: runAttributes))
                            index += 1
                        }
                        result.append(NSAttributedString(string: String(part), attributes: runAttributes))
                    }
                }
                return
            }
        }
        for fragment in fragments {
            switch fragment {
            case .formula(let formula):
                result.append(render(formula, width: width, surface: surface, attributes: attributes))
            case .text(let value):
                let parsed = markdown(value)
                for run in parsed.runs {
                    result.append(NSAttributedString(string: String(parsed.characters[run.range]),
                                                     attributes: styling(run.inlinePresentationIntent, base: attributes, font: font)))
                }
            }
        }
    }

    private static func markdown(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(source)
    }

    private static func styling(_ intent: InlinePresentationIntent?, base: [NSAttributedString.Key: Any],
                                font: NSFont) -> [NSAttributedString.Key: Any] {
        guard let intent else { return base }
        var attributes = base
        var styledFont = font
        if intent.contains(.code) {
            styledFont = .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
        }
        if intent.contains(.stronglyEmphasized) {
            styledFont = NSFontManager.shared.convert(styledFont, toHaveTrait: .boldFontMask)
        }
        if intent.contains(.emphasized) {
            styledFont = NSFontManager.shared.convert(styledFont, toHaveTrait: .italicFontMask)
        }
        if intent.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        attributes[.font] = styledFont
        return attributes
    }

    private static func render(_ formula: NoteSource.Formula, width: CGFloat, surface: Surface,
                               attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        if let latex = formula.latex, let image = FormulaImage(latex, display: formula.display, width: width, surface: surface) {
            let rendered: NSMutableAttributedString
            if surface == .paper {
                rendered = NSMutableAttributedString(string: "\u{FFFC}", attributes: [
                    .formulaImage: image, .ctRunDelegate: image.runDelegate, .foregroundColor: NSColor.clear
                ])
                if let style = attributes[.paragraphStyle] {
                    rendered.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: rendered.length))
                }
            } else {
                let attachment = NSTextAttachment()
                attachment.image = image.image
                attachment.bounds = CGRect(x: 0, y: -image.descent, width: image.width, height: image.height)
                rendered = NSMutableAttributedString(attachment: attachment)
                rendered.addAttributes(attributes, range: NSRange(location: 0, length: rendered.length))
            }
            return rendered
        }
        var fallback = attributes
        fallback[.font] = NSFont.monospacedSystemFont(ofSize: surface.bodySize, weight: .regular)
        return NSAttributedString(string: "〔公式無法顯示〕" + formula.original, attributes: fallback)
    }

    static func drawFormulas(in frame: CTFrame, frameOrigin: CGPoint, context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let formula = attributes[NSAttributedString.Key.formulaImage.rawValue] as? FormulaImage,
                      CTRunGetGlyphCount(run) > 0 else { continue }
                var position = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
                formula.image.draw(in: CGRect(x: frameOrigin.x + origin.x + position.x,
                                              y: frameOrigin.y + origin.y + position.y - formula.descent,
                                              width: formula.width, height: formula.height))
            }
        }
    }
}

private extension NSAttributedString.Key {
    static let formulaImage = NSAttributedString.Key("ListeningDeskFormulaImage")
    static let ctRunDelegate = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
}

private final class FormulaImage: NSObject {
    let image: NSImage
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    var height: CGFloat { ascent + descent }

    init?(_ latex: String, display: Bool, width availableWidth: CGFloat, surface: NoteTextLayout.Surface) {
        let latex = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latex.isEmpty, latex.utf8.count <= 4096 else { return nil }
        var typesetter = MathImage(latex: latex, fontSize: surface.bodySize + (display ? 4 : 0),
                                   textColor: surface.color, labelMode: display ? .display : .text)
        typesetter.contentInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        let (error, image, layout) = typesetter.asImage()
        guard error == nil, let image, let layout, image.size.width > 0, image.size.height > 0,
              image.size.width.isFinite, image.size.height.isFinite else { return nil }
        let scale = min(1, max(availableWidth - 2, 1) / image.size.width, 360 / image.size.height)
        guard scale >= 0.45 else { return nil }
        image.cacheMode = .never
        self.image = image
        self.width = image.size.width * scale
        self.descent = (layout.descent + typesetter.contentInsets.bottom) * scale
        self.ascent = image.size.height * scale - descent
    }

    var runDelegate: CTRunDelegate {
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateCurrentVersion,
            dealloc: { Unmanaged<FormulaImage>.fromOpaque($0).release() },
            getAscent: { Unmanaged<FormulaImage>.fromOpaque($0).takeUnretainedValue().ascent },
            getDescent: { Unmanaged<FormulaImage>.fromOpaque($0).takeUnretainedValue().descent },
            getWidth: { Unmanaged<FormulaImage>.fromOpaque($0).takeUnretainedValue().width }
        )
        return CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(self).toOpaque())!
    }
}
