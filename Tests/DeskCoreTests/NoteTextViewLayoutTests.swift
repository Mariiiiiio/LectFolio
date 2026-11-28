import AppKit
import DeskCore
import SwiftUI
import XCTest

final class NoteTextViewLayoutTests: XCTestCase {
    @MainActor
    func testLongNoteReportsItsFullHeight() throws {
        let markdown = (1...12).map { "## \($0). 章節\n**複習提問**：為什麼？\n" + String(repeating: "- 一段很長的中文說明 (English term) 會換行好幾次。\n", count: 6) }
            .joined(separator: "\n")
        func page(_ width: CGFloat) -> some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) { NoteTextView(markdown); Text("after"); Divider() }
                    Text("note")
                }.padding(30)
            }.frame(width: width, height: 900)
        }
        let host = NSHostingView(rootView: page(860))
        host.frame.size = CGSize(width: 860, height: 900)
        host.layoutSubtreeIfNeeded()
        for width in [420.0, 1200.0, 860.0] {
            host.rootView = page(width)
            host.frame.size = CGSize(width: width, height: 900)
            host.layoutSubtreeIfNeeded()
            let text = try XCTUnwrap(Self.find(NSTextView.self, in: host))
            let layout = try XCTUnwrap(text.layoutManager), container = try XCTUnwrap(text.textContainer)
            layout.ensureLayout(for: container)
            XCTAssertEqual(container.containerSize.width, text.frame.width, accuracy: 1, "laid out at the width shown, \(width)")
            XCTAssertGreaterThanOrEqual(text.frame.height + 1, layout.usedRect(for: container).height, "text fits its frame at \(width)")
        }
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews { if let match = find(type, in: child) { return match } }
        return nil
    }
}
