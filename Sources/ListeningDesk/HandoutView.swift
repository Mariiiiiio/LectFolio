import AppKit
import DeskCore
import SwiftUI
import UniformTypeIdentifiers

struct HandoutView: View {
    @ObservedObject var model: DeskModel
    var sample: Transcript?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Handout?
    @State private var working: String?
    @State private var message: String?
    @State private var showSource = false
    @State private var showPath = false
    @State private var filePath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("講義與詞彙").font(.title2.bold())
                Spacer()
                Menu("匯入講義") {
                    Button("選擇檔案…") { chooseFile() }
                    Button("輸入檔案路徑…") { filePath = ""; showPath = true }
                }.disabled(working != nil || model.isPreview)
                Button("完成") { dismiss() }.disabled(working != nil)
            }
            if showPath {
                HStack {
                    TextField("PDF 或文字檔的完整路徑", text: $filePath)
                        .onSubmit { importFromPath() }
                    Button("匯入") { importFromPath() }
                    Button("取消") { showPath = false }
                }
            }
            if let working {
                HStack { ProgressView().controlSize(.small); Text(working) }
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HSplitView {
                sidebar.frame(minWidth: 225, idealWidth: 235, maxWidth: 250)
                if let current = Binding($draft) {
                    editor(current).frame(minWidth: 465, maxWidth: .infinity)
                } else {
                    ContentUnavailableView("選擇講義或詞彙庫", systemImage: "books.vertical",
                                           description: Text("匯入 PDF 或文字講義，整理課程詞彙與重點。"))
                        .frame(minWidth: 465, maxWidth: .infinity)
                }
            }
        }
        .padding(24)
        .frame(width: 850, height: 670)
        .onAppear {
            if let sample {
                draft = model.classroomDraft(for: sample)
                message = "填入正確術語與原本聽錯的詞，儲存後即可在未來場次使用。"
            } else {
                let applied = model.session.handout
                draft = model.handouts.first { $0.id == applied?.id } ?? applied ?? model.classroomVocabulary
            }
        }
        .interactiveDismissDisabled(working != nil)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                libraryButton(model.classroomVocabulary, icon: "text.book.closed")
                Button("從本場擷取詞彙（用模型）") {
                    Task { await extractClassroom() }
                }
                .disabled(working != nil || !model.canOrganizeHandout || model.processing || model.session.transcripts.isEmpty)
                Text("擷取會將本場最近 60 段文字交給摘要模型。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("講義").font(.headline)
                ForEach(model.handouts.filter { $0.id != DeskModel.vocabularyID }) {
                    libraryButton($0, icon: "doc.text")
                }
                Divider()
                Text("本場套用").font(.headline)
                Text(model.session.handout?.title ?? "未套用講義").font(.callout)
                if model.session.handout != nil {
                    Button("移除本場講義") { model.applyHandout(nil) }
                        .disabled(!model.canApplyVocabulary || working != nil)
                }
                Toggle("使用課堂詞彙庫", isOn: Binding(
                    get: { model.session.classroomVocabulary != nil },
                    set: { model.applyClassroomVocabulary($0) }
                ))
                .disabled(!model.canApplyVocabulary || model.classroomVocabulary.terms.isEmpty || working != nil)
                if let count = model.session.classroomVocabulary?.terms.count {
                    Text("本場已套用 \(count) 個詞彙").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.trailing, 12).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func libraryButton(_ handout: Handout, icon: String) -> some View {
        Button {
            if let draft, draft.id == handout.id { return }
            draft = handout
            showSource = false
            message = nil
        } label: {
            HStack {
                Label(handout.title, systemImage: icon).lineLimit(1)
                Spacer()
                Text(handout.terms.count.formatted()).monospacedDigit()
            }.padding(7).frame(maxWidth: .infinity)
                .background(draft?.id == handout.id ? Color.accentColor.opacity(0.13) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).disabled(working != nil)
    }

    private func editor(_ handout: Binding<Handout>) -> some View {
        let isLibrary = handout.wrappedValue.id == DeskModel.vocabularyID
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                if isLibrary {
                    Text(handout.wrappedValue.title).font(.headline)
                } else {
                    TextField("講義名稱", text: handout.title)
                }
                Button("儲存") { persist(apply: false) }
                Button(isLibrary ? "更新本場詞彙" : "套用到本場") { persist(apply: true) }
                    .disabled(!model.canApplyVocabulary)
            }.disabled(working != nil)
            if let source = handout.wrappedValue.source, !isLibrary {
                HStack {
                    Button("查看擷取原文") { showSource.toggle() }
                    Button("用摘要模型整理") { Task { await organize(source) } }
                        .disabled(working != nil || !model.canOrganizeHandout || model.processing)
                    Text("將擷取文字傳給所選模型").font(.caption).foregroundStyle(.secondary)
                }
                if showSource {
                    ScrollView {
                        Text(source.pages.map { "第 \($0.number) 頁\n\($0.text)" }.joined(separator: "\n\n"))
                            .font(.caption).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 135)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("課程詞彙").font(.headline)
                        Spacer()
                        Button("新增詞彙") { handout.wrappedValue.terms.insert(HandoutTerm(english: ""), at: 0) }
                    }
                    Text("只會用你填寫的誤聽詞自動校正英文。請填完整、明確的詞或短語。")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(handout.terms) { term in
                        termFields(term, isLibrary: isLibrary) {
                            handout.wrappedValue.terms.removeAll { $0.id == term.wrappedValue.id }
                        }
                    }
                    if !isLibrary {
                        HStack {
                            Text("講義重點").font(.headline)
                            Spacer()
                            Button("新增重點") { handout.wrappedValue.keyPoints.insert(HandoutPoint(text: ""), at: 0) }
                        }
                        ForEach(handout.keyPoints) { point in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    TextField("重點", text: point.text, axis: .vertical).lineLimit(2...5)
                                    Button("移除") { handout.wrappedValue.keyPoints.removeAll { $0.id == point.wrappedValue.id } }
                                }
                                EditableListField(title: "來源頁碼（例如 2, 4）", values: point.pages, parse: { Int($0).flatMap { $0 > 0 ? $0 : nil } }, print: { String($0) })
                            }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.padding(.trailing, 4)
            }.disabled(working != nil)
        }.padding(.leading, 12)
    }

    private func termFields(_ term: Binding<HandoutTerm>, isLibrary: Bool, remove: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("英文術語", text: term.english)
                TextField("縮寫", text: term.acronym).frame(width: 95)
                Button("移除", action: remove)
            }
            TextField("繁中譯法", text: term.translation)
            TextField("用法", text: term.usage, axis: .vertical).lineLimit(1...4)
            EditableListField(title: "誤聽詞（以逗號分隔）", values: term.misheard, parse: { $0.isEmpty ? nil : $0 }, print: { $0 })
            if !isLibrary {
                EditableListField(title: "來源頁碼（例如 2, 4）", values: term.pages, parse: { Int($0).flatMap { $0 > 0 ? $0 : nil } }, print: { String($0) })
            }
            if let sample = term.wrappedValue.sample {
                Text("課堂原文 \(timestamp(sample.start)) · \(sample.original)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func importFromPath() {
        let path = (filePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { message = "請輸入完整的本機檔案路徑。"; return }
        showPath = false
        beginImport(URL(fileURLWithPath: path))
    }

    @MainActor
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "匯入課程講義"
        panel.allowedContentTypes = [.pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible)
        let parent = window?.attachedSheet ?? window
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                parent?.makeKeyAndOrderFront(nil)
                beginImport(url)
            }
        }
        if let parent { panel.beginSheetModal(for: parent, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    @MainActor
    private func beginImport(_ url: URL) {
        Task {
            do { try await importFile(url) }
            catch is CancellationError { }
            catch { message = error.localizedDescription }
        }
    }

    @MainActor
    private func importFile(_ url: URL) async throws {
        working = "正在 Mac 上擷取講義文字…"
        defer { working = nil }
        let imported = try await HandoutImport.read(url)
        draft = Handout(title: imported.title, source: imported)
        showSource = true
        message = "已擷取 \(imported.pages.count) 頁文字。可手動加入詞彙，或使用摘要模型整理。"
    }

    @MainActor
    private func organize(_ source: HandoutSource) async {
        working = "正在整理講義詞彙與重點…"
        defer { working = nil }
        do {
            let organized = try await model.organizeHandout(source)
            draft = Handout(id: draft?.id ?? organized.id, title: draft?.title ?? organized.title,
                            terms: organized.terms, keyPoints: organized.keyPoints, source: source)
            showSource = false
            message = "請核對術語、譯法與頁碼，再儲存或套用。"
        } catch { message = error.localizedDescription }
    }

    @MainActor
    private func extractClassroom() async {
        working = "正在擷取本場術語…"
        defer { working = nil }
        do {
            draft = try await model.extractClassroomTerms()
            showSource = false
            message = "請核對詞彙和課堂原文，再儲存到課堂詞彙庫。"
        } catch { message = error.localizedDescription }
    }

    @MainActor
    private func persist(apply: Bool) {
        guard let draft else { return }
        do {
            try model.saveHandout(draft)
            if apply {
                if draft.id == DeskModel.vocabularyID { model.applyClassroomVocabulary(true) }
                else { model.applyHandout(draft) }
            }
            message = apply ? "已儲存並套用到本場。" : "已儲存到本機。"
        } catch { message = error.localizedDescription }
    }
}


private struct EditableListField<Element: Equatable>: View {
    let title: String
    @Binding var values: [Element]
    let parse: (String) -> Element?
    let print: (Element) -> String
    @State private var text = ""

    var body: some View {
        TextField(title, text: $text)
            .onAppear { text = values.map(print).joined(separator: ", ") }
            .onChange(of: text) { _, value in
                values = value.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" })
                    .compactMap { parse($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
    }
}
