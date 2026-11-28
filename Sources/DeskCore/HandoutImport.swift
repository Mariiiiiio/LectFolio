import AppKit
import PDFKit
import Vision

public enum HandoutImport {
    private static let maximumPages = 120
    private static let maximumFileBytes = 100_000_000
    private static let maximumTextBytes = 60_000

    public static func read(_ url: URL) async throws -> HandoutSource {
        let worker = Task.detached(priority: .userInitiated) { try extract(url) }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func extract(_ url: URL) throws -> HandoutSource {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw DeskError.message("請選擇 PDF 或純文字講義檔案。") }
        guard let fileBytes = info.fileSize, fileBytes <= maximumFileBytes else {
            throw DeskError.message("講義檔案超過 100 MB，請分開匯入。")
        }

        let title = url.deletingPathExtension().lastPathComponent
        let pages: [HandoutPage]
        switch url.pathExtension.lowercased() {
        case "pdf":
            pages = try readPDF(url)
        case "txt", "text", "md":
            guard fileBytes <= maximumTextBytes * 2 else { throw textLimitError() }
            let data = try Data(contentsOf: url)
            let utf16 = data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE])
            guard let decoded = String(data: data, encoding: utf16 ? .utf16 : .utf8) else {
                throw DeskError.message("無法讀取文字編碼，請將講義儲存成 UTF-8。")
            }
            let text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.utf8.count <= maximumTextBytes else { throw textLimitError() }
            pages = text.isEmpty ? [] : [HandoutPage(number: 1, text: text)]
        default:
            throw DeskError.message("講義格式需為 PDF、TXT 或 Markdown。")
        }

        try Task.checkCancellation()
        guard !pages.isEmpty else { throw DeskError.message("講義中沒有讀到文字。") }
        return HandoutSource(title: title, pages: pages)
    }

    private static func readPDF(_ url: URL) throws -> [HandoutPage] {
        guard let document = PDFDocument(url: url) else {
            throw DeskError.message("無法開啟 PDF，請確認檔案未損毀。")
        }
        guard !document.isLocked else { throw DeskError.message("PDF 需要密碼，請先解鎖再匯入。") }
        guard document.pageCount <= maximumPages else {
            throw DeskError.message("講義超過 120 頁，請分開匯入。")
        }
        var bytes = 0
        var pages: [HandoutPage] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else {
                throw DeskError.message("無法讀取 PDF 第 \(index + 1) 頁。")
            }
            let extracted = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasLetters = extracted.unicodeScalars.contains(where: CharacterSet.letters.contains)
            let text = hasLetters ? extracted : try recognize(page, number: index + 1)
            let readable = text.isEmpty ? extracted : text
            if !readable.isEmpty {
                bytes += readable.utf8.count
                guard bytes <= maximumTextBytes else { throw textLimitError() }
                pages.append(HandoutPage(number: index + 1, text: readable))
            }
        }
        return pages
    }

    private static func recognize(_ page: PDFPage, number: Int) throws -> String {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0 else { return "" }
        let scale = 1800 / max(bounds.width, bounds.height)
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let thumbnail = page.thumbnail(of: size, for: .cropBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DeskError.message("無法轉換 PDF 第 \(number) 頁以辨識掃描文字。")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "zh-Hant"]
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            throw DeskError.message("無法辨識 PDF 第 \(number) 頁的掃描文字。")
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func textLimitError() -> DeskError {
        .message("講義擷取文字超過 60 KB，請分開匯入。")
    }
}
