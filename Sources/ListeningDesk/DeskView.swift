import SwiftUI
import UniformTypeIdentifiers
import DeskCore

enum Ink {
    static let navy = Color(red: 0.12, green: 0.20, blue: 0.29)
    static let teal = Color(red: 0.05, green: 0.43, blue: 0.46)
    static let pale = Color(red: 0.94, green: 0.97, blue: 0.98)
    static let muted = Color(red: 0.42, green: 0.49, blue: 0.55)
    static let line = Color(red: 0.85, green: 0.89, blue: 0.91)
}

struct DeskView: View {
    private static let appIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    @ObservedObject var model: DeskModel
    @ObservedObject var cloud: ChatGPT
    @ObservedObject var api: APIProviders
    @State private var showSettings = false
    @State private var showAudioInput = false
    @State private var showHistory = false
    @State private var showUsage = false
    @State private var historicalUsage: Session?
    @State private var showHandouts = false
    @State private var vocabularySample: Transcript?
    @State private var editing: Set<String> = []
    @State private var focusedTranscript: UUID?
    @State private var captionToEdit: Transcript?
    @State private var captionEdit = ""
    @State private var exportMessage = ""
    @State private var questionDraft = ""
    @State private var keyDrafts: [TextProvider: String] = [:]
    @AppStorage("questionPaneExpanded") private var questionsExpanded = true
    @AppStorage("onboardingCompleted") private var onboarded = false
    /// `--preview --show <screen>` opens one screen at launch so `scripts/screenshots.sh` can capture it.
    private static let previewScreen = CommandLine.arguments.firstIndex(of: "--show")
        .flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
    @State private var showOnboarding = false
    @State private var settingsAfterOnboarding = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Ink.line).frame(height: 1)
            if let error = model.error {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                    Text(error).font(.system(size: 12)).textSelection(.enabled)
                    Spacer()
                    Button("重試待處理") { model.retry() }
                        .disabled(cloud.email == nil && api.hasKey.isEmpty)
                    Button { model.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .foregroundStyle(Ink.navy).padding(12).background(Color.orange.opacity(0.10))
            }
            HSplitView {
                transcriptPane.frame(minWidth: 365, idealWidth: 490)
                notesPane.frame(minWidth: 480)
            }
            footer
        }
        .background(.white).foregroundStyle(Ink.navy)
        .tint(Ink.teal)
        .preferredColorScheme(.light)
        .sheet(isPresented: $showOnboarding, onDismiss: { if settingsAfterOnboarding { showSettings = true } }) {
            Onboarding(model: model, startOnSetup: Self.previewScreen == "setup") { openSettings in
                settingsAfterOnboarding = openSettings
                showOnboarding = false
                if !model.isPreview { onboarded = true }
            }
        }
        .sheet(isPresented: $showSettings) { settings }
        .onAppear {
            // A sheet presented before the window exists can keep the window from appearing, so it waits for onAppear.
            guard model.isPreview else { showOnboarding = !onboarded; return }
            switch Self.previewScreen {
            case "welcome", "setup": showOnboarding = true
            case "settings": showSettings = true
            case "usage": showUsage = true
            case "handouts": showHandouts = true
            case "history": showHistory = true
            default: break
            }
        }
        .sheet(isPresented: $showAudioInput) { audioInputSettings }
        .sheet(isPresented: $showHistory) { history }
        .sheet(isPresented: $showUsage) { usageView(for: model.session.id) }
        .sheet(isPresented: $showHandouts, onDismiss: { vocabularySample = nil }) {
            HandoutView(model: model, sample: vocabularySample)
        }
        .sheet(item: $captionToEdit) { row in
            VStack(alignment: .leading, spacing: 14) {
                Text("修改繁中字幕").font(.headline)
                Text(row.english).foregroundStyle(Ink.muted).textSelection(.enabled)
                TextField("繁中字幕", text: $captionEdit, axis: .vertical).lineLimit(3...8)
                HStack {
                    Button("取消") { captionToEdit = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("儲存") {
                        model.editCaption(row.id, chinese: captionEdit)
                        captionToEdit = nil
                    }.keyboardShortcut(.defaultAction)
                        .disabled(captionEdit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(24).frame(width: 450)
        }
        .onChange(of: model.partialTranslation) { _, text in model.observePartialCaption(text) }
        .onChange(of: model.session.id) { _, _ in editing = []; focusedTranscript = nil }
    }

    private var header: some View {
        HStack(spacing: 18) {
            HStack(spacing: 10) {
                if let icon = Self.appIcon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 38, height: 38).accessibilityHidden(true)
                } else {
                    Image(systemName: "waveform.and.mic").font(.system(size: 23, weight: .medium)).foregroundStyle(Ink.teal)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppBrand.name).font(.system(size: 18, weight: .semibold, design: .rounded))
                    Text("聽懂當下，留下重點").font(.system(size: 10)).foregroundStyle(Ink.muted)
                }
            }
            Spacer()
            if model.isPreview { Label("示範預覽", systemImage: "eye").font(.caption).foregroundStyle(Ink.teal) }
            Button { showHistory = true } label: { Label("場次", systemImage: "clock.arrow.circlepath") }
                .disabled(!model.canSwitch).buttonStyle(.borderless)
            Button { showHandouts = true } label: { Label("講義與詞彙", systemImage: "books.vertical") }
                .buttonStyle(.borderless)
            Button { showUsage = true } label: { Label("用量分析", systemImage: "chart.bar") }
                .buttonStyle(.borderless)
            Button { showSettings = true } label: {
                Label("模型與帳號", systemImage: "slider.horizontal.3")
            }.buttonStyle(.bordered)
        }.padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 20)
    }

    private var transcriptPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIVE TRANSCRIPT").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2).foregroundStyle(Ink.teal)
                    Text("即時翻譯").font(.system(size: 22, weight: .semibold))
                }
                Spacer()
                Text("EN → 繁中").font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white, in: Capsule())
            }.padding(24)
            if model.usesLocalCaptions {
                CaptionAssetStatus(translator: model.localCaptions, ready: model.localAssetsUpdated,
                                   retry: model.checkCaptionAssets)
                    .padding(.horizontal, 24).padding(.bottom, 10)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        if model.session.transcripts.isEmpty && model.partial.isEmpty { transcriptEmpty }
                        ForEach(model.session.transcripts) { row in
                            transcriptRow(row).id(row.id)
                        }
                        if !model.partial.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("辨識中 · 內容可能修正", systemImage: "waveform").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.teal)
                                Text(model.partial).font(.system(size: 14)).foregroundStyle(Ink.muted)
                                Text(model.partialTranslation.isEmpty ? "正在等待翻譯…" : model.partialTranslation)
                                    .font(.system(size: 16)).lineSpacing(6)
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                        }
                        Color.clear.frame(height: 1).id("live-bottom")
                    }.padding(.horizontal, 24).padding(.bottom, 24)
                }
                .onChange(of: model.session.transcripts.count) { _, _ in if model.followLive { reader.scrollTo("live-bottom", anchor: .bottom) } }
                .onChange(of: model.partial) { _, _ in if model.followLive { reader.scrollTo("live-bottom", anchor: .bottom) } }
                .onChange(of: focusedTranscript) { _, id in if let id { model.followLive = false; reader.scrollTo(id, anchor: .center) } }
            }
            HStack {
                Circle().fill(model.recording == .recording ? Ink.teal : Ink.muted).frame(width: 6, height: 6)
                Text(model.status).font(.system(size: 10)).lineLimit(2)
                Spacer()
                Toggle("跟隨最新", isOn: $model.followLive).toggleStyle(.checkbox).font(.system(size: 10))
            }.foregroundStyle(Ink.muted).padding(16)
        }.background(Ink.pale)
    }

    private var transcriptEmpty: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "mic.badge.plus").font(.system(size: 35, weight: .ultraLight)).foregroundStyle(Ink.teal)
            Text("讓聲音，成為讀得懂的內容。").font(.system(size: 21, weight: .medium))
            Text("從「音訊輸入」選擇麥克風。英文逐字稿會先出現，繁中翻譯隨後更新。")
                .font(.system(size: 13)).foregroundStyle(Ink.muted).lineSpacing(6)
            Divider().padding(.vertical, 8)
            Label("音訊在本機辨識，不保存完整錄音", systemImage: "laptopcomputer")
            Label(model.usesLocalCaptions ? "首譯在本機，校訂與摘要只使用文字" : "只將文字交給選定的模型翻譯與整理", systemImage: "text.bubble")
            Label("暫停或關閉後，筆記仍保存在 Mac", systemImage: "externaldrive")
        }.font(.system(size: 11)).padding(.top, 55).padding(.bottom, 40)
    }

    private func transcriptRow(_ row: Transcript) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(timestamp(row.start)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.teal).padding(.top, 4)
            VStack(alignment: .leading, spacing: 10) {
                Text(row.effectiveEnglish).font(.system(size: 13)).foregroundStyle(Ink.muted).lineSpacing(4)
                if row.correctedEnglish != nil {
                    DisclosureGroup("查看辨識原文") {
                        Text(row.english).frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.caption).foregroundStyle(Ink.muted)
                }
                Text(row.chinese ?? "翻譯等待處理…").font(.system(size: 16)).lineSpacing(6)
                    .foregroundStyle(row.chinese == nil ? Ink.muted : Ink.navy)
                if let audit = row.captionAudit {
                    if (!audit.drafts.isEmpty || audit.localFinal != nil || audit.review != nil) && !model.isReplayingCaptions {
                        DisclosureGroup("首譯與校訂紀錄") { captionHistory(audit) }
                            .font(.caption).foregroundStyle(Ink.muted)
                    } else if let review = audit.review, model.isReplayingCaptions {
                        Text(review.chinese).font(.system(size: 16))
                    }
                }
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(12)
            .background(focusedTranscript == row.id ? Ink.teal.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .onAppear { model.observeCaption(row) }
            .onChange(of: row) { _, value in model.observeCaption(value) }
            .contextMenu {
                if row.captionAudit != nil {
                    Button("修改繁中字幕…") {
                        captionEdit = row.chinese ?? ""
                        captionToEdit = row
                    }.disabled(model.isPreview || model.isReplayingCaptions)
                }
                Button("加入課堂詞彙庫…") {
                    vocabularySample = row
                    showHandouts = true
                }.disabled(model.isPreview)
            }
    }

    private func captionHistory(_ audit: CaptionAudit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(audit.drafts.enumerated()), id: \.offset) { _, draft in
                Text("辨識中首譯 · \(draft.chinese)")
                Text(draft.english)
            }
            if let local = audit.localFinal { Text("定稿首譯 · \(local.chinese)") }
            if let review = audit.review {
                Text("Agent 校訂 · \(review.chinese)")
                if !review.reason.isEmpty { Text(review.reason) }
            }
            ForEach(Array(audit.manualEdits.enumerated()), id: \.offset) { _, edit in Text("手動修改 · \(edit)") }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("YOUR LIVING NOTES").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2).foregroundStyle(Ink.teal)
                    Text(model.session.ended && model.session.finalReviewPending == false ? "最終筆記" : "重點筆記")
                        .font(.system(size: 22, weight: .semibold))
                }
                Spacer()
                Button { model.requestSummary() } label: { Label("立即整理", systemImage: "text.badge.plus") }
                    .disabled(model.session.transcripts.count == model.session.summarizedCount || model.isPreview)
            }.padding(24)
            Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 24)
            VSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text(model.session.created.formatted(date: .abbreviated, time: .omitted))
                        Spacer()
                        Label(model.isPreview ? "示範資料" : "本機自動儲存", systemImage: "internaldrive")
                    }.font(.system(size: 10)).foregroundStyle(Ink.muted)
                    TextField("筆記標題", text: Binding(get: { model.session.title }, set: { model.titleChanged($0) }))
                        .textFieldStyle(.plain).font(.system(size: 27, weight: .medium, design: .serif))
                    if model.session.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 20) {
                            Text("專心聽，重點會留在這裡。").font(.system(size: 18, weight: .medium))
                            Text("每兩分鐘，將已確認的原文整理成摘要、主題重點與重要名詞。你可以隨時編輯，修改過的段落會受到保護。")
                                .font(.system(size: 14)).lineSpacing(8).foregroundStyle(Ink.muted)
                            ForEach(["整場摘要", "依主題整理的重點", "重要名詞與來源時間"], id: \.self) { label in
                                HStack { Image(systemName: "text.alignleft"); Text(label) }.font(.system(size: 12)).foregroundStyle(Ink.muted)
                            }
                        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Ink.pale.opacity(0.6), in: RoundedRectangle(cornerRadius: 12)).padding(.top, 20)
                    }
                    if let guide = model.session.studyGuide {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("最終學習筆記", systemImage: "book.closed").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.teal)
                            NoteTextView(guide.markdown(in: model.session.transcripts))
                            Text("匯出 PDF 時會依學習筆記模板排版。以下為錄音中的筆記，你的修改原樣保留。")
                                .font(.system(size: 11)).foregroundStyle(Ink.muted)
                            Divider()
                        }
                    }
                    ForEach(model.session.notes) { note in noteView(note) }
                    if let handout = model.session.handout, !handout.keyPoints.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("講義補充").font(.headline)
                            Text(handout.title).font(.caption).foregroundStyle(Ink.muted)
                            ForEach(handout.keyPoints) { point in
                                NoteTextView(point.text, compact: true)
                                Text(handoutPageLabel(point.pages)).font(.caption).foregroundStyle(Ink.muted)
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Ink.pale, in: RoundedRectangle(cornerRadius: 8))
                    }
                }.padding(30)
            }.frame(minHeight: 160)
            questionPane
            }
            HStack(spacing: 8) {
                if model.processing { ProgressView().controlSize(.small) }
                Text(model.cloudStatus).font(.system(size: 10))
                Spacer()
                if model.pending > 0 { Text("待翻譯 \(model.session.pendingTranslations) · 待整理 \(model.session.transcripts.count - model.session.summarizedCount)").font(.system(size: 10)) }
            }.foregroundStyle(Ink.muted).padding(16)
        }.background(.white)
    }

    private var questionPane: some View {
        let provider = cloud.routing.provider(for: .question)
        let shared = provider != .gpt && provider == cloud.routing.provider(for: .translation)
        return VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { questionsExpanded.toggle() } } label: {
                HStack {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(questionsExpanded ? 90 : 0))
                    Label("課堂提問 · \(provider.title)", systemImage: "bubble.left.and.text.bubble.right").font(.system(size: 12, weight: .semibold))
                    if !model.asking.isEmpty { ProgressView().controlSize(.mini) }
                    Spacer()
                    Text(questionsExpanded ? "依最近 3 分鐘內容回答" : "\(model.session.askedQuestions.count) 則提問")
                        .font(.system(size: 10)).foregroundStyle(Ink.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityLabel(questionsExpanded ? "收合課堂提問" : "展開課堂提問")
            if questionsExpanded {
            if shared {
                Text("提問與即時翻譯都使用 \(provider.title)，兩者會同時執行。改用另一家供應商通常回答較快。")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            }
            if !model.session.askedQuestions.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model.session.askedQuestions.reversed()) { questionView($0) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: .infinity)
            }
            HStack {
                TextField("向 AI 提問剛剛的內容…", text: $questionDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.ask(questionDraft); questionDraft = "" }
                Button("送出") { model.ask(questionDraft); questionDraft = "" }
                    .disabled(questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isPreview)
            }
            }
        }.padding(.horizontal, 24).padding(.vertical, 12)
            .frame(minHeight: questionsExpanded ? 140 : 44, alignment: .top)
            .background(Ink.pale.opacity(0.5))
            .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func questionView(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(timestamp(question.askedAt)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.muted)
                Text(question.text).font(.system(size: 13, weight: .medium))
            }
            switch question.reply {
            case .waiting:
                HStack { ProgressView().controlSize(.small); Text("等待 \(question.provider.title) 回答…") }
                    .font(.system(size: 11)).foregroundStyle(Ink.muted)
            case .failed(let reason):
                Text(reason).font(.system(size: 11)).foregroundStyle(.red)
            case .answered(let answer):
                if !answer.lecture.isEmpty {
                    NoteTextView(answer.lecture, compact: true)
                    HStack(spacing: 6) {
                        ForEach(model.session.transcripts.filter { answer.sourceIDs.contains($0.id) }) { source in
                            Button { focusedTranscript = source.id } label: {
                                Text(timestamp(source.start)).font(.system(size: 10, design: .monospaced))
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(.white, in: Capsule())
                            }.buttonStyle(.plain).foregroundStyle(Ink.teal).help("查看來源逐字稿")
                        }
                    }
                }
                if !answer.supplement.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("課外補充 · 非課堂內容").font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
                        NoteTextView(answer.supplement, compact: true)
                    }
                }
            }
        }
    }

    private func noteView(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if note.protected { Label("已保護你的修改", systemImage: "lock").font(.system(size: 10)).foregroundStyle(Ink.teal) }
                Spacer()
                Button(editing.contains(note.id) ? "完成編輯" : "編輯") {
                    if editing.contains(note.id) { editing.remove(note.id); model.save() } else { editing.insert(note.id) }
                }.font(.system(size: 11)).buttonStyle(.borderless)
            }
            if editing.contains(note.id) {
                TextEditor(text: Binding(get: { model.session.notes.first(where: { $0.id == note.id })?.text ?? "" }, set: { model.edit(note, text: $0) }))
                    .font(.system(size: 14)).frame(height: 200).padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.line))
            } else {
                NoteTextView(note.text)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.session.transcripts.filter { note.sourceIDs.contains($0.id) }) { source in
                        Button { focusedTranscript = source.id } label: {
                            Text(timestamp(source.start)).font(.system(size: 10, design: .monospaced))
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Ink.pale, in: Capsule())
                        }.buttonStyle(.plain).foregroundStyle(Ink.teal).help("查看來源逐字稿")
                    }
                }
            }
            if let suggestion = note.suggestion {
                VStack(alignment: .leading, spacing: 10) {
                    Label("AI 更新建議 · 尚未套用", systemImage: "text.bubble").font(.system(size: 11, weight: .semibold))
                    NoteTextView(suggestion, compact: true)
                    HStack {
                        Button("套用建議") { model.accept(note) }
                        Button("保留我的版本") { model.dismiss(note) }.buttonStyle(.borderless)
                    }
                }.padding(14).background(Ink.pale, in: RoundedRectangle(cornerRadius: 8))
            }
            Divider().padding(.top, 8)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if model.busyRecording {
                ProgressView().controlSize(.small)
                Text(model.recording == .preparing ? "準備收音…" : "完成最後一段…").font(.system(size: 12))
            } else if model.recording == .recording {
                Button { Task { await model.pause() } } label: { Label("暫停", systemImage: "pause.fill") }.buttonStyle(.borderedProminent)
            } else if model.recording == .ended {
                Button { model.newSession() } label: { Label("新增場次", systemImage: "plus") }.buttonStyle(.borderedProminent)
            } else {
                Button { Task { await model.start() } } label: { Label(model.recording == .paused ? "繼續聆聽" : "開始聆聽", systemImage: "mic.fill") }
                    .buttonStyle(.borderedProminent).disabled(model.isPreview)
            }
            if model.recording == .recording || model.recording == .paused {
                Button("結束") { Task { await model.end() } }.disabled(model.isPreview)
            }
            Button {
                model.refreshAudioInputs()
                showAudioInput = true
            } label: {
                Label("音訊輸入", systemImage: "mic")
            }
            .help("目前選擇：\(model.inputName)")
            if let handout = model.session.handout {
                Label(handout.title, systemImage: "doc.text").font(.caption).lineLimit(1)
                    .frame(maxWidth: 145).help("本場套用的講義")
            }
            Text(timestamp(model.session.elapsed)).font(.system(size: 16, weight: .medium, design: .monospaced))
            HStack(spacing: 3) {
                ForEach(0..<12) { index in
                    Capsule().fill(Float(index) / 12 < model.level ? Ink.teal : Ink.line)
                        .frame(width: 3, height: CGFloat(8 + (index % 4) * 4))
                }
            }.accessibilityLabel("麥克風音量 \(Int(model.level * 100))%")
            if model.pickup == .far {
                Label("聲音偏遠，請把麥克風靠近講者", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .help("近距離收音的辨識錯誤明顯較少。可改用 iPhone 放在講者附近。")
            }
            Spacer()
            if model.recording == .recording {
                Text("\(model.secondsToSummary) 秒後整理").font(.system(size: 11)).foregroundStyle(Ink.muted)
            }
            Button { exportPDF() } label: { Label("匯出 PDF", systemImage: "square.and.arrow.up") }
                .disabled(model.session.transcripts.isEmpty && model.session.notes.isEmpty)
        }.padding(.horizontal, 24).padding(.vertical, 18)
            .background(.white).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
            .alert("PDF 已匯出", isPresented: Binding(get: { !exportMessage.isEmpty }, set: { if !$0 { exportMessage = "" } })) {
                Button("完成") { exportMessage = "" }
            } message: { Text(exportMessage) }
    }

    private var audioInputSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("音訊輸入").font(.title2.bold())
                Spacer()
                Button("完成") { showAudioInput = false }
            }
            Picker("麥克風", selection: Binding(get: { model.inputUID }, set: model.selectAudioInput)) {
                Text("系統預設").tag(nil as String?)
                ForEach(model.audioInputs) { input in
                    Text(input.isContinuity ? "\(input.name)（接續互通）" : input.name).tag(Optional(input.id))
                }
                if let uid = model.inputUID, !model.audioInputs.contains(where: { $0.id == uid }) {
                    Text("已選裝置未連接").tag(Optional(uid))
                }
            }
            .disabled(model.busyRecording || model.recording == .recording)

            if model.busyRecording || model.recording == .recording {
                Text("暫停收音後可切換麥克風。").font(.callout).foregroundStyle(Ink.muted)
            }
            Divider()
            Label("使用 iPhone 麥克風", systemImage: "iphone").font(.headline)
            Text("在 iPhone 開啟「接續互通相機」，將它放在 Mac 附近，並確認兩台裝置登入同一個 Apple 帳號。iPhone 出現在清單後即可選取。也可以用 USB 連接。")
                .font(.callout).foregroundStyle(Ink.muted)
            Link("Apple 的 iPhone 麥克風設定說明", destination: URL(string: "https://support.apple.com/en-gb/102546")!)
                .font(.callout)
        }
        .padding(24).frame(width: 430)
        .foregroundStyle(Ink.navy)
    }

    private var settings: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 22) {
            HStack { Text("準備你的 \(AppBrand.name)").font(.title2.bold()); Spacer(); Button("完成") { showSettings = false } }
            Text("一次準備，之後專心聆聽。音訊留在 Mac，文字才會傳送至你選定的供應商。").foregroundStyle(Ink.muted)
            Divider()
            Label("本機英文語音模型", systemImage: "laptopcomputer").font(.headline)
            Text("使用 Apple 的裝置端語音辨識。首次準備可能需要下載模型。不會保存完整錄音。")
                .font(.callout).foregroundStyle(Ink.muted)
            HStack {
                Button("準備語音模型") { Task { await model.prepareModel() } }.disabled(model.busyRecording || model.recording == .recording || model.isPreview)
                Text(model.status).font(.caption).foregroundStyle(Ink.muted)
            }
            Divider()
            if ChatGPT.available {
                Label("ChatGPT 訂閱", systemImage: "person.crop.circle").font(.headline)
                Text("透過瀏覽器登入並授權使用訂閱額度，不需要 API key。帳號資格與可用額度由 ChatGPT 決定；無法使用時，英文逐字稿仍可繼續。")
                    .font(.callout).foregroundStyle(Ink.muted)
                if let email = cloud.email {
                    Text(email).font(.callout)
                    HStack {
                        Button("重新連接") { Task { await model.connect() } }.disabled(cloud.signingIn || cloud.signingOut || model.processing)
                        Button("登出此 App") { Task { await model.disconnect() } }.disabled(cloud.signingIn || cloud.signingOut)
                    }
                } else {
                    Button(cloud.signingIn ? "等待瀏覽器登入…" : "Continue with ChatGPT") { Task { await model.connect() } }
                        .buttonStyle(.borderedProminent).tint(.black).disabled(cloud.signingIn || cloud.signingOut || model.isPreview)
                }
                if cloud.signingIn { Button("取消登入") { cloud.cancelSignIn() } }
                if let error = model.error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Text("離線或額度不足時，內容會保存在本機等待處理。不會自動產生 API 費用。")
                    .font(.caption).foregroundStyle(Ink.muted)
                Link("管理訂閱用量（請關閉額度用罄後使用付費 credits）", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                    .font(.caption)
            } else {
                Label("ChatGPT", systemImage: "clock").font(.headline)
                Text("ChatGPT 登入等待 OpenAI 核准後開放。目前請使用 Claude 或 Gemini 的 API key；不輸入 key 時，英文逐字稿與本機翻譯仍可使用。")
                    .font(.callout).foregroundStyle(Ink.muted)
                if let error = model.error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            }
            Divider()
            Label("模型分工 · 品質優先", systemImage: "slider.horizontal.3").font(.headline)
            ForEach(TextTask.allCases) { task in
                let provider = cloud.routing.provider(for: task)
                VStack(alignment: .leading, spacing: 8) {
                    Picker(task.title, selection: Binding(
                        get: { cloud.routing.provider(for: task) },
                        set: { cloud.routing.select($0, for: task); model.retry() }
                    )) {
                        ForEach(TextProvider.allCases.filter { $0 != .gpt || ChatGPT.available || $0 == provider }) { provider in Text(provider.title).tag(provider) }
                    }
                    if provider == .gpt {
                        Picker("模型", selection: Binding(
                            get: { cloud.routing[task] },
                            set: { cloud.routing[task] = $0; model.retry() }
                        )) {
                            if !cloud.models.contains(where: { $0.slug == cloud.routing[task] }) {
                                Text(cloud.routing[task] + (cloud.email == nil ? " · 待登入確認" : " · 帳號未提供")).tag(cloud.routing[task])
                            }
                            ForEach(cloud.models) { choice in Text(choice.display_name).tag(choice.slug) }
                        }.disabled(cloud.email == nil)
                    } else {
                        modelPicker(task: task, provider: provider)
                    }
                }
            }
            Button("恢復品質優先預設") { model.resetRouting() }
            Text((ChatGPT.available ? "預設皆為 GPT-6.1 Sol，可分別更換。" : "儲存 API key 後，尚未指派的任務會交給該供應商，可分別更換。") + "定期摘要每 2 分鐘執行；結束場次後，以完整原文進行最終整理。人工修改仍以建議方式保留。")
                .font(.caption).foregroundStyle(Ink.muted)
            Divider()
            ForEach([TextProvider.claude, .gemini]) { provider in
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(provider.title) API key", systemImage: api.connected.contains(provider) ? "checkmark.circle" : "key").font(.headline)
                    Text(api.status[provider] ?? (api.hasKey.contains(provider) ? "已儲存 API key · 尚未測試連線" : "尚未輸入 API key"))
                        .font(.caption).foregroundStyle(Ink.muted).textSelection(.enabled)
                    let assigned = TextTask.allCases.filter { cloud.routing.provider(for: $0) == provider }
                    let testModel = assigned.first.map { cloud.routing[$0] } ?? provider.qualityModel
                    Text(assigned.isEmpty ? "目前未指派任務" : "負責 " + assigned.map(\.title).joined(separator: "、"))
                        .font(.caption).foregroundStyle(Ink.muted)
                    HStack {
                        SecureField(api.hasKey.contains(provider) ? "輸入新的 key 以取代" : "貼上 API key", text: Binding(
                            get: { keyDrafts[provider] ?? "" }, set: { keyDrafts[provider] = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("\(provider.title) API key")
                        if api.verifying.contains(provider) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("驗證並儲存") {
                                Task {
                                    do {
                                        try await model.saveKey(keyDrafts[provider] ?? "", for: provider)
                                        keyDrafts[provider] = nil
                                    } catch {}
                                }
                            }.disabled((keyDrafts[provider] ?? "").isEmpty || model.isPreview)
                        }
                    }
                    HStack {
                        Button("測試連線") { Task { await model.connectProvider(provider, model: testModel) } }
                            .disabled(!api.hasKey.contains(provider))
                        Button("移除 key") { model.removeKey(provider) }
                            .disabled(!api.hasKey.contains(provider))
                        if assigned.isEmpty, api.hasKey.contains(provider) {
                            if case .loading = api.modelCatalogs[provider] {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("載入模型清單") { Task { await api.refreshModels(provider) } }
                            }
                        }
                    }.disabled(api.busy.contains(provider) || model.isPreview)
                }
            }
            Text("API key 存在 macOS 的「鑰匙圈」，也就是系統內建、以登入密碼加密保存密碼的地方（Safari 和 Wi-Fi 密碼也存在這裡）。其他 App 要經過你同意才能讀取；key 只會送到所屬的供應商，費用由你的供應商帳戶支付。測試連線會發送一則簡短測試。")
                .font(.caption).foregroundStyle(Ink.muted)
            Text("Gemini 免費方案的資料可能被 Google 用於改進產品；上課內容請使用已啟用付費的 key。")
                .font(.caption).foregroundStyle(Ink.muted)
            HStack {
                Link("取得 Claude API key", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                Link("取得 Gemini API key", destination: URL(string: "https://aistudio.google.com/apikey")!)
            }.font(.caption)
        }.padding(30).foregroundStyle(Ink.navy)
        }.frame(width: 600, height: 720)
    }

    private func modelPicker(task: TextTask, provider: TextProvider) -> some View {
        let catalog = api.modelCatalogs[provider] ?? .idle
        let selectedID = cloud.routing[task]
        let options = api.modelOptions(for: provider)
        let normalizedID = selectedID.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = options.first { $0.id == normalizedID } ?? options.first { $0.matches(selectedID) }
        let available = options.filter(\.available)
        let menuSelection = available.first { $0.matches(selectedID) }?.id
        let status = modelStatus(catalog, selected: selected)
        return VStack(alignment: .leading, spacing: 5) {
            Picker("模型", selection: Binding(
                get: { menuSelection },
                set: { (id: String?) in
                    guard let id, available.contains(where: { $0.id == id }) else { return }
                    cloud.routing[task] = id
                    model.retry()
                }
            )) {
                if menuSelection == nil {
                    Text(available.isEmpty ? "沒有可選模型" : "請選擇模型").tag(nil as String?)
                }
                ForEach(available) { option in
                    Text(option.name).tag(Optional(option.id))
                }
            }
            .disabled(catalog == .loading || available.isEmpty)
            .accessibilityLabel("\(task.title)模型")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let status {
                    Text(status).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                if case .loading = catalog {
                    ProgressView().controlSize(.small)
                } else {
                    Button("重新載入模型") { Task { await api.refreshModels(provider) } }
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .disabled(api.busy.contains(provider) || !api.hasKey.contains(provider) || model.isPreview)
                        .accessibilityLabel("重新載入\(provider.title)模型")
                }
            }.font(.caption)
        }
        .task(id: provider) {
            if case .idle = api.modelCatalogs[provider] ?? .idle, api.hasKey.contains(provider), !model.isPreview {
                await api.refreshModels(provider)
            }
        }
    }

    private func modelStatus(_ catalog: ModelCatalog, selected: ModelOption?) -> String? {
        if selected?.available == false { return "目前儲存的模型無法使用，請重新選擇。" }
        switch catalog {
        case .idle: return "尚未載入此 API key 可用的模型。"
        case .loading: return "載入模型清單中…"
        case .noKey: return "請先輸入有效的 API key，再重新載入模型。"
        case let .failed(message): return "無法載入模型清單。\(message)"
        case let .ready(options):
            if options.isEmpty { return "此 API key 目前沒有可選模型。" }
            return selected == nil ? "清單未列出已儲存的模型，建議重新選擇。" : nil
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("本機場次").font(.title2.bold()); Spacer(); Button("完成") { showHistory = false } }
            Button("新增場次") { model.newSession(); showHistory = false }.disabled(model.isPreview)
            if model.history.isEmpty { Text("開始聆聽後，場次會自動保存在這裡。").foregroundStyle(Ink.muted) }
            List(model.history) { session in
                HStack {
                    Button { model.openSession(session); showHistory = false } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(session.title).font(.headline)
                            Text("\(session.created.formatted(date: .abbreviated, time: .shortened)) · \(timestamp(session.elapsed))").font(.caption).foregroundStyle(Ink.muted)
                        }.padding(.vertical, 5)
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { historicalUsage = session } label: { Label("用量", systemImage: "chart.bar") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(session.title)的用量")
                }
            }
        }.padding(24).frame(width: 520, height: 440)
            .sheet(item: $historicalUsage) { usageView(for: $0.id) }
    }

    private func usageView(for sessionID: UUID) -> some View {
        let sessions = [model.session] + model.history.filter { $0.id != model.session.id }
        return UsageView(ledger: model.usage, storageError: model.usageError,
                         preview: model.isPreview, sessions: sessions, initialSessionID: sessionID)
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = model.session.title.replacingOccurrences(of: "/", with: "-") + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try PDFExport.write(model.session, to: url); exportMessage = url.lastPathComponent }
        catch { model.error = error.localizedDescription }
    }
}
