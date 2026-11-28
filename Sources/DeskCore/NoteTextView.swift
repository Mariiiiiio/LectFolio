import AppKit
import SwiftUI

public struct NoteTextView: NSViewRepresentable {
    private let source: String
    private let compact: Bool

    public init(_ source: String, compact: Bool = false) {
        self.source = source
        self.compact = compact
    }

    public func makeNSView(context: Context) -> NSTextView {
        let view = PreviewTextView(frame: .zero)
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    public func updateNSView(_ nsView: NSTextView, context: Context) {
        guard let view = nsView as? PreviewTextView else { return }
        view.update(source: source, compact: compact, width: view.frame.width > 0 ? view.frame.width : view.layoutWidth)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let view = nsView as? PreviewTextView else { return nil }
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? view.layoutWidth
        return CGSize(width: width, height: view.height(source: source, compact: compact, width: width))
    }
}

private final class PreviewTextView: NSTextView {
    private var source: String?
    private var compact: Bool?
    private(set) var layoutWidth: CGFloat = 480
    private var heights: [String: CGFloat] = [:]

    /// Measures on a separate layout, because SwiftUI may ask about several widths before it settles on the one it shows.
    func height(source: String, compact: Bool, width: CGFloat) -> CGFloat {
        let key = "\(compact) \(Int(width * 2)) \(source)"
        if let height = heights[key] { return height }
        let storage = NSTextStorage(attributedString: NoteTextLayout.attributed(source, width: width, surface: compact ? .compactPreview : .preview))
        let layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        if heights.count > 16 { heights.removeAll() }
        heights[key] = height
        return height
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let source, let compact, newSize.width > 0 { update(source: source, compact: compact, width: newSize.width) }
    }

    func update(source: String, compact: Bool, width: CGFloat) {
        guard self.source != source || self.compact != compact || abs(layoutWidth - width) > 0.5 else { return }
        let selection = selectedRange()
        let textChanged = self.source != source
        self.source = source
        self.compact = compact
        layoutWidth = width
        textContainer?.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        textStorage?.setAttributedString(NoteTextLayout.attributed(source, width: width,
                                                                   surface: compact ? .compactPreview : .preview))
        if !textChanged, selection.location != NSNotFound, NSMaxRange(selection) <= (textStorage?.length ?? 0) {
            setSelectedRange(selection)
        }
        invalidateIntrinsicContentSize()
    }
}
