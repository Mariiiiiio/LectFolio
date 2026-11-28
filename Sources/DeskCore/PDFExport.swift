import AppKit
import CoreText

public enum PDFExport {
    private static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    private static let body = CGRect(x: 56, y: 60, width: page.width - 112, height: page.height - 120)
    private static let teal = NSColor(red: 0.05, green: 0.43, blue: 0.46, alpha: 1)
    private static let muted = NSColor(white: 0.38, alpha: 1)

    /// Writes the session as a study guide when the final review produced one, otherwise as the live notes.
    public static func write(_ session: Session, to url: URL) throws {
        let sections = bodyContent(session)
        let guided = session.studyGuide != nil
        // The contents page lists page numbers, so lay the body out once to learn where each section lands.
        let draftContents = contents(sections.marks.map { ($0.title, 0) })
        let firstBodyPage = guided ? 1 + pages(of: draftContents).count + 1 : 1
        let bodyPages = pages(of: sections.text)
        let starts = sections.marks.map { mark in
            firstBodyPage + (bodyPages.firstIndex { $0.location + $0.length > mark.offset } ?? 0)
        }
        let contentsPage = contents(zip(sections.marks, starts).map { ($0.title, $1) })

        let data = NSMutableData()
        var box = page
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw DeskError.message("無法建立 PDF。") }
        var number = 1
        for part in guided ? [coverPage(session), contentsPage, sections.text] : [sections.text] {
            for range in pages(of: part) {
                context.beginPDFPage(nil)
                let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(part), range, CGPath(rect: body, transform: nil), nil)
                CTFrameDraw(frame, context)
                NoteTextLayout.drawFormulas(in: frame, frameOrigin: body.origin, context: context)
                if number > 1 || !guided { footer(session.title, page: number, in: context) }
                context.endPDFPage(); number += 1
            }
        }
        context.closePDF()
        try (data as Data).write(to: url, options: .atomic)
    }

    private static func pages(of text: NSAttributedString) -> [CFRange] {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: body, transform: nil)
        var ranges: [CFRange] = [], offset = 0
        repeat {
            let visible = CTFrameGetVisibleStringRange(CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil))
            guard visible.length > 0 else { break }
            ranges.append(visible); offset += visible.length
        } while offset < text.length
        return ranges.isEmpty ? [CFRange(location: 0, length: 0)] : ranges
    }

    private static func footer(_ title: String, page: Int, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5), .foregroundColor: muted]
        context.textPosition = CGPoint(x: body.minX, y: 32)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "\(AppBrand.name) · \(title)", attributes: attributes)), context)
        let number = CTLineCreateWithAttributedString(NSAttributedString(string: "\(page)", attributes: attributes))
        context.textPosition = CGPoint(x: body.maxX - CTLineGetTypographicBounds(number, nil, nil, nil), y: 32)
        CTLineDraw(number, context)
    }

    // MARK: Building blocks

    private struct Writer {
        let text = NSMutableAttributedString()

        mutating func line(_ value: String, size: CGFloat = 11, weight: NSFont.Weight = .regular, color: NSColor = .black,
                           indent: CGFloat = 0, before: CGFloat = 0, after: CGFloat = 6, alignment: NSTextAlignment = .left) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3; paragraph.paragraphSpacingBefore = before; paragraph.paragraphSpacing = after
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent; paragraph.alignment = alignment
            text.append(NSAttributedString(string: value + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph
            ]))
        }

        /// A labelled block such as 定義 or 例子, set off by a coloured label and an indent. The value may use Markdown.
        mutating func block(_ label: String, _ value: String, color: NSColor) {
            let rendered = NSMutableAttributedString(attributedString:
                NoteTextLayout.attributed(value, width: PDFExport.body.width - 12, surface: .paper))
            rendered.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: rendered.length)) { style, range, _ in
                let paragraph = ((style as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                paragraph.firstLineHeadIndent = 12; paragraph.headIndent = 12; paragraph.paragraphSpacingBefore = 2
                rendered.addAttribute(.paragraphStyle, value: paragraph, range: range)
            }
            var labelAttributes = rendered.length > 0 ? rendered.attributes(at: 0, effectiveRange: nil) : [:]
            labelAttributes[.font] = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            labelAttributes[.foregroundColor] = color
            rendered.insert(NSAttributedString(string: label + "｜", attributes: labelAttributes), at: 0)
            text.append(rendered)
        }

        mutating func markdown(_ value: String) {
            text.append(NoteTextLayout.attributed(value, width: PDFExport.body.width, surface: .paper))
        }
    }

    private static func coverPage(_ session: Session) -> NSAttributedString {
        var writer = Writer()
        writer.line("學習筆記", size: 12, weight: .semibold, color: teal, before: 150, after: 10)
        writer.line(session.title, size: 26, weight: .bold, after: 14)
        var facts = [session.created.formatted(date: .long, time: .shortened), "錄音 \(timestamp(session.elapsed))"]
        if let handout = session.handout { facts.append("講義：\(handout.title)") }
        writer.line(facts.joined(separator: " · "), size: 10, color: muted, after: 40)
        writer.line("學習目標", size: 13, weight: .semibold, color: teal, after: 8)
        for (index, objective) in (session.studyGuide?.objectives ?? []).enumerated() { writer.line("\(index + 1). \(objective)", indent: 4) }
        writer.line("依課堂逐字稿整理。標示「課外補充」的內容並非老師所說。", size: 9, color: muted, before: 60)
        return writer.text
    }

    private static func contents(_ entries: [(String, Int)]) -> NSAttributedString {
        var writer = Writer()
        writer.line("目錄", size: 18, weight: .bold, after: 16)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3; paragraph.paragraphSpacing = 7
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: body.width)]
        for (title, page) in entries {
            writer.text.append(NSAttributedString(string: "\(title)\t\(page > 0 ? String(page) : "")\n", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black, .paragraphStyle: paragraph
            ]))
        }
        return writer.text
    }

    private struct Mark { let title: String; let offset: Int }

    private static func bodyContent(_ session: Session) -> (text: NSAttributedString, marks: [Mark]) {
        var writer = Writer()
        var marks: [Mark] = []
        func heading(_ title: String, inContents: String? = nil) {
            marks.append(Mark(title: inContents ?? title, offset: writer.text.length))
            writer.line(title, size: 17, weight: .bold, before: marks.count == 1 ? 0 : 18, after: 8)
        }
        let transcripts = session.transcripts
        if let guide = session.studyGuide {
            heading("概念地圖")
            writer.line("依理解順序排列。後面的章節建立在標示的前面章節之上。", size: 9.5, color: muted, after: 8)
            for (index, concept) in guide.concepts.enumerated() {
                let links = concept.buildsOn.compactMap { guide.number(of: $0) }.map { "第 \($0) 節" }
                writer.line("\(index + 1)　\(concept.title)" + (links.isEmpty ? "　（基礎）" : "　← 承接\(links.joined(separator: "、"))"),
                            size: 11, indent: 4, after: 4)
            }
            for (index, concept) in guide.concepts.enumerated() {
                heading("\(index + 1)　\(concept.title)")
                var meta: [String] = []
                let links = concept.buildsOn.compactMap { guide.number(of: $0) }.map { "第 \($0) 節" }
                if !links.isEmpty { meta.append("承接\(links.joined(separator: "、"))") }
                if let time = guide.firstHeard(concept, in: transcripts) { meta.append("課堂 \(timestamp(time)) 首次提到") }
                if !meta.isEmpty { writer.line(meta.joined(separator: " · "), size: 9, color: muted, after: 6) }
                writer.block("複習提問", guide.readable(concept.cue), color: teal)
                if let definition = concept.definition { writer.block("定義", guide.readable(definition), color: teal) }
                writer.markdown(guide.readable(concept.explanation))
                for formula in concept.formulas { writer.markdown("\\[\(formula)\\]") }
                for example in concept.examples { writer.block("例子", guide.readable(example), color: NSColor(red: 0.55, green: 0.35, blue: 0.05, alpha: 1)) }
                if !concept.questions.isEmpty {
                    writer.line("課堂提問", size: 10.5, weight: .semibold, color: teal, before: 4, after: 4)
                    for question in concept.questions { writer.markdown(guide.readable(question)) }
                }
                if let supplement = concept.supplement { writer.block("課外補充", guide.readable(supplement), color: .systemOrange) }
            }
            if !guide.misconceptions.isEmpty {
                heading("常見誤解")
                for item in guide.misconceptions {
                    writer.block("誤解", guide.readable(item.mistaken), color: .systemRed)
                    writer.block("正解", guide.readable(item.correct) + "（第 \(guide.number(of: item.conceptID) ?? 0) 節）", color: teal)
                }
            }
            if !guide.terms.isEmpty {
                heading("重要名詞")
                for term in guide.terms {
                    writer.line("\(term.english)　\(term.chinese)　第 \(guide.number(of: term.conceptID) ?? 0) 節", indent: 4, after: 4)
                }
            }
            heading("總結")
            writer.markdown(guide.readable(guide.summary))
            let edited = session.notes.filter(\.protected)
            if !edited.isEmpty {
                heading("我的筆記", inContents: "我的筆記（手動修改）")
                writer.line("以下段落經你手動修改，原樣保留。", size: 9.5, color: muted, after: 8)
                for note in edited { writer.markdown(note.text) }
            }
        } else {
            writer.line(session.title, size: 23, weight: .bold, after: 6)
            writer.line("\(AppBrand.name) · \(session.created.formatted(date: .abbreviated, time: .shortened)) · \(timestamp(session.elapsed))",
                        size: 9, color: muted, after: 10)
            if session.summarizedCount < session.transcripts.count {
                writer.line("尚有 \(session.transcripts.count - session.summarizedCount) 段原文未整理；本文件為目前已完成的筆記。", size: 10)
            }
            if session.needsFinalReview { writer.line("最終整理尚未完成。", size: 10) }
            if session.notes.isEmpty { writer.line("目前尚無已完成的筆記。") }
            for note in session.notes {
                writer.markdown(note.text)
                let sources = Set(note.sourceIDs)
                let times = transcripts.filter { sources.contains($0.id) }.map { timestamp($0.start) }
                if !times.isEmpty { writer.line("來源時間：" + times.joined(separator: "、"), size: 9, color: muted) }
            }
        }
        if let handout = session.handout, !handout.keyPoints.isEmpty {
            heading("講義重點｜\(handout.title)", inContents: "講義重點")
            for point in handout.keyPoints {
                writer.markdown(point.text)
                writer.line(handoutPageLabel(point.pages), size: 9, color: muted)
            }
        }
        return (writer.text, marks)
    }
}
