import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum BrowseMode: String, CaseIterable, Identifiable {
    case words = "单词", passages = "原文", map = "图谱"
    var id: Self { self }
}

private let tokenRE = try! NSRegularExpression(pattern: "[A-Za-z]+(?:['’‐‑-][A-Za-z]+)*")

private func normalizedForm(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
        .replacingOccurrences(of: "‐", with: "-").replacingOccurrences(of: "‑", with: "-")
}

func markedText(_ text: String, forms: [String: [String]], selected: String?, links: Bool, positions: [String: [Occurrence]] = [:]) -> AttributedString {
    var owners: [String: String] = [:]
    for lemma in forms.keys.sorted() {
        for form in forms[lemma] ?? [] { owners[normalizedForm(form)] = lemma }
    }
    if let selected, let itsForms = forms[selected] {
        for form in itsForms { owners[normalizedForm(form)] = selected }
    }
    let source = text as NSString
    let matches = tokenRE.matches(in: text, range: NSRange(location: 0, length: source.length))
    // A clicked position takes precedence over a spelling that also appears elsewhere.
    for (lemma, occurrences) in positions {
        for occurrence in occurrences {
            let spelling = occurrence.parts.compactMap { i in
                matches.indices.contains(i) ? normalizedForm(source.substring(with: matches[i].range)) : nil
            }.joined(separator: " ")
            if owners[spelling] == lemma { owners.removeValue(forKey: spelling) }
        }
    }
    var labels = Array<String?>(repeating: nil, count: matches.count)
    let lengths = Set(owners.keys.map { $0.split(separator: " ").count }).sorted()
    for length in lengths where length > 0 && length <= matches.count {
        for i in 0...(matches.count - length) {
            let range = NSUnionRange(matches[i].range, matches[i + length - 1].range)
            let spelling = normalizedForm(source.substring(with: range)).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard let lemma = owners[spelling] else { continue }
            for j in i..<(i + length) where selected == nil || labels[j] != selected { labels[j] = lemma }
        }
    }
    for lemma in positions.keys.sorted(by: { a,b in a == selected ? false : (b == selected || a < b) }) {
        for occurrence in positions[lemma] ?? [] {
            for i in occurrence.parts where labels.indices.contains(i) { labels[i] = lemma }
        }
    }
    var result = AttributedString()
    var start = 0
    var i = 0
    while i < matches.count {
        let first = i
        i += 1
        guard let lemma = labels[first] else { continue }
        while i < matches.count && labels[i] == lemma {
            let gap = NSRange(location: NSMaxRange(matches[i-1].range), length: matches[i].range.location - NSMaxRange(matches[i-1].range))
            if !source.substring(with: gap).allSatisfy({ $0.isWhitespace }) { break }
            i += 1
        }
        let range = NSUnionRange(matches[first].range, matches[i-1].range)
        result += AttributedString(source.substring(with: NSRange(location: start, length: range.location - start)))
        var word = AttributedString(source.substring(with: range))
        word.inlinePresentationIntent = .stronglyEmphasized
        word.foregroundColor = Color(nsColor: ReadingStyle.ink)
        if links {
            var link = URLComponents()
            link.scheme = "readingbook"
            link.host = "word"
            link.queryItems = [URLQueryItem(name: "lemma", value: lemma)]
            word.link = link.url
            if selected == lemma {
                word.underlineStyle = .single
            } else {
                word.inlinePresentationIntent = nil
            }
        }
        result += word
        start = NSMaxRange(range)
    }
    result += AttributedString(source.substring(from: start))
    return result
}

private let annotation = Color(nsColor: ReadingStyle.note)
private let readingInk = Color(nsColor: ReadingStyle.ink)

private struct WordHeading: View {
    let word: BookWord
    private func title(_ size: CGFloat) -> some View {
        Text(word.lemma)
            .font(.system(size: size * ReadingStyle.scale, weight: .medium, design: .serif))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }
    var body: some View {
        if let ipa = word.phonetic, !ipa.isEmpty {
            let pronunciation = Text("/\(ipa)/")
                .font(.system(size: ReadingStyle.phonetic))
                .foregroundStyle(annotation).textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    title(42).fixedSize()
                    pronunciation.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    wrappingTitle
                    pronunciation.fixedSize(horizontal: false, vertical: true)
                }
            }
        } else { wrappingTitle }
    }
    private var wrappingTitle: some View {
        ViewThatFits(in: .horizontal) {
            title(42).fixedSize()
            title(35).fixedSize()
            title(32)
        }
    }
}

private struct Definition: View {
    let word: BookWord
    var body: some View {
        let lines = ReadingLine.parse(word.translation ?? "")
        let column = ReadingLine.indent(lines)
        VStack(alignment: .leading, spacing: 7) {
            if lines.isEmpty { Text("词库暂无中文释义").foregroundStyle(annotation) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if !line.label.isEmpty {
                        Text(line.label).font(.system(size: ReadingStyle.part, weight: .semibold))
                            .foregroundStyle(annotation).frame(width: column, alignment: .leading)
                    }
                    Text(line.meaning).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 22 * ReadingStyle.scale, alignment: .leading)
                }
            }
        }.font(.system(size: ReadingStyle.body)).lineSpacing(3).textSelection(.enabled)
    }
}

/// The margin line repeats the visual cue in the lookup panel without boxing the prose.
private struct Excerpt: View {
    let text: AttributedString
    var translation: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.system(size: ReadingStyle.passage, design: .serif))
                    .lineSpacing(5).tint(readingInk)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let translation, !translation.isEmpty {
                    Text(translation).font(.system(size: 15 * ReadingStyle.scale))
                        .foregroundStyle(annotation).lineSpacing(3).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3)
            .padding(.leading, ReadingStyle.margin)
            .overlay(alignment: .leading) {
                Capsule().fill(Color(nsColor: ReadingStyle.rule))
                    .frame(width: ReadingStyle.ruleWidth).padding(.vertical, 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            if let action {
                Button(action: action) {
                    Image(systemName: "arrow.up.right").font(.body.weight(.medium))
                        .frame(width: 28, height: 28).contentShape(Circle())
                }
                .buttonStyle(.borderless).foregroundStyle(annotation)
                .help("查看这段原文中查过的词").accessibilityLabel("查看这段原文")
            }
        }
    }
}

private struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.headline).foregroundStyle(annotation).accessibilityAddTraits(.isHeader)
    }
}

/// Keep the space of a short definition stable during a press. The hidden state
/// contains no dictionary text that VoiceOver or text selection could expose.
private struct ReviewMeaning: View {
    let word: BookWord
    let visible: Bool
    var body: some View {
        let lines = ReadingLine.parse(word.translation ?? "")
        let column = ReadingLine.indent(lines)
        Group {
            if visible {
                Definition(word: word)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(0..<min(max(1, lines.count), 3), id: \.self) { i in
                        HStack(spacing: 0) {
                            if lines.indices.contains(i), !lines[i].label.isEmpty {
                                Text(lines[i].label).font(.system(size: ReadingStyle.part, weight: .semibold))
                                    .foregroundStyle(annotation).frame(width: column, alignment: .leading)
                            }
                            Text("••••••").font(.system(size: 14 * ReadingStyle.scale, weight: .medium, design: .rounded))
                                .tracking(3 * ReadingStyle.scale).foregroundStyle(.primary.opacity(0.28))
                                .accessibilityHidden(true)
                        }.frame(height: 22 * ReadingStyle.scale)
                    }
                }.accessibilityElement(children: .ignore).accessibilityLabel("释义已遮住，按住空格查看")
            }
        }
    }
}

struct ReaderSurface: ViewModifier {
    let reduceTransparency: Bool
    let contrast: ColorSchemeContrast
    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(contrast == .increased ? .primary : .secondary, lineWidth: 1)
                    .allowsHitTesting(false))
        } else {
            content.glassEffect(.regular, in: Capsule())
        }
    }
}

private struct BookNotice: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var retrySync = false
}

private struct DeletionReceipt: Codable {
    let word: String
    let token: String
}

struct BookView: View {
    @ObservedObject var store: BookStore
    @ObservedObject var controls: BookDelegate
    @State private var mode: BrowseMode = .words
    @State private var modeBeforeMap: BrowseMode = .words
    @State private var mapWord: String?
    @State private var mapPinned = false
    @State private var lastMapWord: String?
    @State private var query = ""
    @State private var wordIDs: [String] = []
    @State private var passages: [Passage] = []
    @State private var wordShuffle = BookShuffle("words")
    @State private var passageShuffle = BookShuffle("passages")
    @State private var selectedWord: String?
    @State private var detailPosition = ScrollPosition(edge: .top)
    @State private var selectedPassage: String?
    @State private var passageWord: String?
    @AppStorage("readingBookOrder") private var order: BookOrder = .newest
    @AppStorage("readingBookUndo") private var undoData = Data()
    @State private var editingWord = false
    @State private var editingSearch = false
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var notice: BookNotice?
    @State private var backingUp = false
    @FocusState private var searching: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            if mode == .map { mapContent } else { readerContent }
        }
        .focusedSceneValue(\.readerCommands, ReaderActions(
            delete: activeWord == nil || editingWord ? nil : deleteSelection,
            undo: editingWord ? nil : undoReceipt.map { receipt in { edit("undo", receipt: receipt) } },
            document: openDocument, export: { save(.json) }, backup: backingUp ? nil : { save(.zip) }))
        .frame(minWidth: 650, minHeight: 400)
        .onAppear {
            controls.mapVisible = mode == .map
            updateResults(newRound: order == .random)
        }
        .onChange(of: searching) { if searching { controls.cancelHold() } else { editingSearch = false } }
        .onChange(of: store.revision) { updateResults() }
        .onChange(of: order) { updateResults(preferMatch: true, newRound: order == .random) }
        .onChange(of: selectedPassage) { choosePassageWord() }
        .onDisappear { controls.mapVisible = false }
        .onChange(of: phase) { if phase == .active { store.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .bookFind)) { _ in beginSearch() }
        .onReceive(NotificationCenter.default.publisher(for: .bookMove)) { note in
            if let direction = note.object as? Int { moveSelection(by: direction) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bookReopen)) { _ in endSearch() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in controls.cancelHold() }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in controls.cancelHold() }
        .alert(item: $notice) { message in
            if message.retrySync {
                return Alert(title: Text(message.title), message: Text(message.detail),
                             primaryButton: .default(Text("重新同步")) { edit("sync", receipt: DeletionReceipt(word: "", token: "")) },
                             secondaryButton: .cancel(Text("稍后")))
            }
            return Alert(title: Text(message.title), message: Text(message.detail), dismissButton: .default(Text("好")))
        }
    }

    private var readerContent: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 244, max: 320)
        } detail: {
            VStack(spacing: 0) {
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                if activeWord != nil { reviewBar }
            }
            .frame(minWidth: 370, maxWidth: .infinity, maxHeight: .infinity)
            .toolbar { readerTools }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var mapContent: some View {
        VStack(spacing: 0) {
            if let problem = store.problem {
                HStack {
                    Text("词库暂时无法更新").font(.callout)
                    Button("重新读取") { store.refresh() }.help(problem)
                }.padding(8)
            }
            VocabularyMapView(index: store.index, selection: mapSelection,
                              deletionTarget: editingWord ? nil : activeWord, onDelete: { word in
                guard mode == .map, !editingWord, activeWord == word else { return }
                deleteSelection()
            }) {
                if mode == .map { switchMode(modeBeforeMap) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .principal) { modePicker.frame(width: 190) }
            readerTools
        }
    }

    private var modePicker: some View {
        Picker("浏览方式", selection: Binding(get: { mode }, set: switchMode)) {
            ForEach(BrowseMode.allCases) { item in Text(item.rawValue).tag(item) }
        }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
    }

    @ToolbarContentBuilder private var readerTools: some ToolbarContent {
        if let undo = undoReceipt {
            ToolbarItem(placement: .primaryAction) {
                Button("撤销删除", systemImage: "arrow.uturn.backward") {
                    edit("undo", receipt: undo)
                }
                .labelStyle(.titleAndIcon).disabled(editingWord)
                .help("恢复「" + undo.word + "」及原文")
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("删除词条", systemImage: "trash", action: deleteSelection)
                .help(activeWord.map { "删除「" + $0 + "」及其原文记录" } ?? "删除词条")
                .disabled(activeWord == nil || editingWord)
            Menu {
                Button("打开 Word 文稿", action: openDocument)
                Button("导出完整词库（JSON）…") { save(.json) }
                Divider()
                Button("备份词库…") { save(.zip) }.disabled(backingUp)
            } label: { Label("导出与备份", systemImage: "square.and.arrow.up") }
            .menuIndicator(.hidden).help("导出与备份")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                search
                HStack(spacing: 10) {
                    modePicker.frame(maxWidth: .infinity)
                    Menu {
                        Picker("排序", selection: $order) {
                            ForEach(BookOrder.allCases) { value in Text(value.title).tag(value) }
                        }.pickerStyle(.inline).labelsHidden()
                        if order == .random {
                            Divider()
                            Button("重新洗牌", systemImage: "shuffle") { updateResults(newRound: true) }
                                .disabled((mode == .words ? wordIDs.count : passages.count) < 2)
                        }
                    } label: {
                        Image(systemName: order == .random ? "shuffle" : "arrow.up.arrow.down")
                            .frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("排序").accessibilityValue(order.title)
                    .help("排序 · " + order.title)
                }
            }.padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 9)
            if mode == .words {
                CenteredWordList(words: wordIDs, selection: $selectedWord, onPick: endSearch)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(passages) { passage in
                                Button { endSearch(); selectedPassage = passage.id } label: {
                                    Text(passage.text).font(.system(size: 14, design: .serif))
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .background {
                                    if selectedPassage == passage.id {
                                        RoundedRectangle(cornerRadius: 11).fill(readingInk.opacity(0.12))
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(readingInk).frame(width: 3).padding(.vertical, 9)
                                            }
                                    }
                                }
                                .accessibilityAddTraits(selectedPassage == passage.id ? .isSelected : [])
                            }
                        }.padding(.horizontal, 7).padding(.vertical, 4)
                    }
                    .onChange(of: selectedPassage, initial: true) {
                        if let selectedPassage { reader.scrollTo(selectedPassage) }
                    }
                    .accessibilityLabel("原文列表")
                }
            }
            if backingUp {
                HStack { ProgressView().controlSize(.small); Text("正在备份词库").font(.caption) }
                    .padding(12)
            }
            if let problem = store.problem, !store.index.words.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("词库暂时无法更新").font(.callout)
                    Button("重新读取") { store.refresh() }.help(problem)
                }.padding(12)
            }
        }.frame(maxHeight: .infinity)
        .background { if reduceTransparency { Color(nsColor: .windowBackgroundColor) } }
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(annotation).accessibilityHidden(true)
            // Creating the editor only on request keeps the first Space and arrow keys
            // in the reader, even when AppKit automatically focuses the first text field.
            if editingSearch {
                TextField("搜索单词、中文或原文", text: Binding(get: { query }, set: setQuery))
                    .textFieldStyle(.plain).focused($searching)
                    .accessibilityLabel("搜索单词、中文或原文").onSubmit { endSearch() }
                    .onAppear { searching = true }
            } else {
                Button(action: beginSearch) {
                    Text(query.isEmpty ? "搜索单词、中文或原文" : query)
                        .foregroundStyle(query.isEmpty ? annotation : Color.primary)
                        .lineLimit(1).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("搜索（⌘F）")
            }
            if !query.isEmpty {
                Button { setQuery("") } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 24, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(annotation).accessibilityLabel("清除搜索")
            }
        }
        .font(.body).padding(.leading, 11).padding(.trailing, 6).frame(minHeight: 32)
        .background(.primary.opacity(0.065), in: Capsule())
        .overlay(Capsule().strokeBorder(searching ? Color(nsColor: .keyboardFocusIndicatorColor) :
                       contrast == .increased ? annotation : .clear, lineWidth: searching ? 2 : 1))
        .contentShape(Capsule()).onTapGesture { beginSearch() }
    }

    @ViewBuilder private var detail: some View {
        if !store.loaded {
            ProgressView().controlSize(.small)
        } else if mode == .words, let id = selectedWord, let word = store.index.byWord[id], wordIDs.contains(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    WordHeading(word: word)
                    ReviewMeaning(word: word, visible: controls.showsMeaning)
                    if let contexts = word.contexts, !contexts.isEmpty {
                        VStack(alignment: .leading, spacing: 15) {
                            SectionLabel(text: "原文")
                            ForEach(contexts, id: \.text) { c in
                                Excerpt(text: markedText(c.text, forms: [id: c.forms ?? [id]], selected: id, links: false, positions: [id: c.occurrences ?? []]),
                                            action: { openPassage(c.text, lemma: id) })
                                if controls.showsMeaning { readingNotes(c, lemma: id) }
                            }
                        }
                    } else if let example = word.example {
                        VStack(alignment: .leading, spacing: 15) {
                            SectionLabel(text: "例句")
                            Excerpt(text: markedText(example.text, forms: [id: [id] + (word.forms ?? [])], selected: id, links: false),
                                        translation: controls.showsMeaning ? example.translation : nil)
                        }
                    }
                }.frame(maxWidth: 720, alignment: .leading)
                 .padding(.horizontal, 32).padding(.vertical, 28)
                 .frame(maxWidth: .infinity, alignment: .center)
            }
            .scrollPosition($detailPosition)
            .onChange(of: id, initial: true) { detailPosition.scrollTo(edge: .top) }
            .accessibilityLabel("词条详情")
        } else if mode == .passages, let passage = currentPassage {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SectionLabel(text: "原文")
                    Excerpt(text: markedText(passage.text, forms: passage.words, selected: passageWord, links: true, positions: passage.positions))
                        .environment(\.openURL, OpenURLAction { url in
                            guard url.scheme == "readingbook",
                                  let lemma = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                                  passage.words[lemma] != nil else { return .discarded }
                            passageWord = lemma
                            return .handled
                        })
                    if passage.words.count > 1 {
                        Picker("原文中的词", selection: $passageWord) {
                            ForEach(orderedWords(passage), id: \.self) { lemma in Text(lemma).tag(Optional(lemma)) }
                        }.pickerStyle(.menu).frame(maxWidth: 300, alignment: .leading)
                            .accessibilityLabel("选择原文中的词")
                    }
                    if let id = passageWord, let word = store.index.byWord[id] {
                        Divider()
                        WordHeading(word: word)
                        ReviewMeaning(word: word, visible: controls.showsMeaning)
                        if controls.showsMeaning {
                            if let context = word.contexts?.first(where: { $0.text == passage.text }) {
                                readingNotes(context, lemma: id)
                            }
                        }
                        Button("查看这个词的全部原文") { openWord(id) }.buttonStyle(.link)
                    }
                }.frame(maxWidth: 720, alignment: .leading)
                 .padding(.horizontal, 32).padding(.vertical, 28)
                 .frame(maxWidth: .infinity, alignment: .center)
            }.id(passage.id)
        } else if mode == .words ? !wordIDs.isEmpty : !passages.isEmpty {
            ContentUnavailableView(mode == .words ? "选择一个单词" : "选择一段原文", systemImage: "book")
        } else if !query.isEmpty {
            ContentUnavailableView("没有匹配的结果", systemImage: "magnifyingglass", description: Text("试试单词原形、中文释义，或原句中的几个词。"))
        } else if store.problem != nil && store.index.words.isEmpty {
            ContentUnavailableView {
                Label("无法读取词库", systemImage: "book.closed")
            } actions: {
                Button("重新读取") { store.refresh() }
            }
        } else {
            ContentUnavailableView(mode == .words ? "生词本还是空的" : "尚未收录原文", systemImage: "book",
                                   description: Text(mode == .words ? "复制英文后按 ⌥D，查过的词会出现在这里。" : "复制一段英文后按 ⌥D，再点选其中的词。"))
        }
    }

    @ViewBuilder private func readingNotes(_ context: WordContext, lemma: String) -> some View {
        let items = (context.occurrences ?? []).filter { $0.note != nil }
        ForEach(Array(items.enumerated()), id: \.offset) { index, occurrence in
            if let note = occurrence.note {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(items.count == 1 ? "这句里" : "这句里 · 第 \(index + 1) 处")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { editReadingNote(context, lemma, occurrence, note) } label: {
                            Image(systemName: "pencil").frame(width: 28, height: 28).contentShape(Circle())
                        }.buttonStyle(.borderless).accessibilityLabel("修改句中义").help("修改句中义")
                    }
                    Text(note.meaning).textSelection(.enabled)
                    if !note.nuance.isEmpty { Text(note.nuance).foregroundStyle(.secondary) }
                    if !note.translation.isEmpty {
                        DisclosureGroup("整句译文") { Text(note.translation).textSelection(.enabled) }
                            .font(.callout)
                    }
                }
            }
        }
    }

    private func editReadingNote(_ context: WordContext, _ lemma: String, _ occurrence: Occurrence, _ note: ContextNote) {
        guard let window = NSApp.keyWindow else { return }
        let alert = NSAlert()
        alert.messageText = "修改句中义"
        let field = NSTextField(string: note.meaning)
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 64)
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let root = store.location.root
        alert.beginSheetModal(for: window) { response in
            let meaning = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !meaning.isEmpty else { return }
            var updated = note
            updated.meaning = meaning
            struct Edit: Encodable {
                let context: String
                let parts: [Int]
                let previous: ContextNote
                let note: ContextNote
            }
            let change = Edit(context: context.text, parts: occurrence.parts, previous: note, note: updated)
            BookDelegate.beginWrite()
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try BookTools.run("book_edit.py", [root.path, "sense_edit", lemma, ""],
                                                   input: try JSONEncoder().encode(change))
                    let status = try JSONDecoder().decode(EditResult.self, from: result)
                    DispatchQueue.main.async {
                        if let warning = status.warning { notice = BookNotice(title: "导出待更新", detail: warning, retrySync: true) }
                        store.refresh()
                        BookDelegate.endWrite()
                    }
                } catch {
                    DispatchQueue.main.async {
                        notice = BookNotice(title: "句中义未保存", detail: error.localizedDescription)
                        store.refresh()
                        BookDelegate.endWrite()
                    }
                }
            }
        }
    }

    private var currentPassage: Passage? { passages.first { $0.id == selectedPassage } }
    private func orderedWords(_ passage: Passage) -> [String] {
        var positions: [String: Int] = [:]
        let source = passage.text as NSString
        for match in tokenRE.matches(in: passage.text, range: NSRange(location: 0, length: source.length)) {
            let key = normalizedForm(source.substring(with: match.range))
            if positions[key] == nil { positions[key] = match.range.location }
        }
        func offset(_ id: String) -> Int {
            (passage.words[id] ?? [id]).compactMap { positions[normalizedForm($0)] }.min() ?? NSNotFound
        }
        return passage.words.keys.sorted {
            let a = offset($0), b = offset($1)
            return a == b ? $0 < $1 : a < b
        }

    }
    private func choosePassageWord() {
        guard let passage = currentPassage else { passageWord = nil; return }
        if let id = passageWord, passage.words[id] != nil { return }
        passageWord = orderedWords(passage).first
    }
    private func updateResults(preferMatch: Bool = false, newRound: Bool = false) {
        let oldWordIndex = selectedWord.flatMap { wordIDs.firstIndex(of: $0) } ?? 0
        let oldPassageIndex = passages.firstIndex { $0.id == selectedPassage } ?? 0
        let index = store.index
        if let id = mapWord, index.byWord[id] == nil {
            mapWord = nil
            mapPinned = false
        }
        if let id = lastMapWord, index.byWord[id] == nil { lastMapWord = nil }
        let text = BookIndex.searchText(query)
        wordIDs = order.arrange(index.words, matching: { text.isEmpty || index.wordText[$0.id]?.contains(text) == true },
                                added: { $0.first_seen ?? $0.last_seen ?? "" },
                                shuffle: wordShuffle, newRound: newRound).map(\.id)
        passages = order.arrange(index.passages, matching: { text.isEmpty || index.passageText[$0.id]?.contains(text) == true },
                                 added: { $0.added }, shuffle: passageShuffle, newRound: newRound)
        if newRound {
            controls.cancelHold()
            selectedWord = wordIDs.first
            selectedPassage = passages.first?.id
        } else if preferMatch {
            let exact = BookIndex.searchText(query)
            selectedWord = wordIDs.first { id in
                ([id] + (store.index.byWord[id]?.forms ?? [])).contains { BookIndex.searchText($0) == exact }
            } ?? wordIDs.first
            selectedPassage = passages.first?.id
        } else {
            if selectedWord.map(wordIDs.contains) != true {
                selectedWord = wordIDs.isEmpty ? nil : wordIDs[min(oldWordIndex, wordIDs.count - 1)]
            }
            if !passages.contains(where: { $0.id == selectedPassage }) {
                selectedPassage = passages.isEmpty ? nil : passages[min(oldPassageIndex, passages.count - 1)].id
            }
        }
        choosePassageWord()
    }
    private func openPassage(_ text: String, lemma: String) {
        query = ""
        updateResults()
        selectedPassage = text
        passageWord = lemma
        switchMode(.passages)
    }
    private func openWord(_ lemma: String) {
        query = ""
        updateResults()
        switchMode(.words)
        selectedWord = lemma
        searching = false
    }
    private var activeWord: String? {
        switch mode {
        case .words: return selectedWord
        case .passages: return passageWord
        case .map:
            guard mapPinned, store.problem == nil else { return nil }
            return mapWord.flatMap { store.index.byWord[$0]?.id }
        }
    }

    // Dismissing a pin disables deletion, but returning to the list should still
    // take the reader to the last word they deliberately visited on the map.
    private var mapSelection: Binding<String?> {
        Binding(get: { mapWord }, set: { id in
            guard mode == .map else { return }
            mapWord = id.flatMap { store.index.byWord[$0]?.id }
            mapPinned = mapWord != nil
            if let mapWord { lastMapWord = mapWord }
        })
    }

    private func switchMode(_ next: BrowseMode) {
        guard next != mode else { return }
        endSearch()
        controls.cancelHold()
        if next == .map {
            modeBeforeMap = mode
            // The incoming list selection is a visual hint, never a deletion target.
            mapWord = activeWord
            mapPinned = false
            lastMapWord = mapWord
        } else if mode == .map {
            if let id = lastMapWord, store.index.byWord[id] != nil {
                if next == .words && !wordIDs.contains(id) {
                    query = ""
                    updateResults()
                }
                if wordIDs.contains(id) { selectedWord = id }
                if next == .passages, currentPassage?.words[id] != nil { passageWord = id }
            }
            mapWord = nil
            mapPinned = false
            lastMapWord = nil
            columns = .all
        }
        controls.mapVisible = next == .map
        mode = next
    }
    private var undoReceipt: DeletionReceipt? {
        try? JSONDecoder().decode(DeletionReceipt.self, from: undoData)
    }
    private func beginSearch() {
        if mode == .map { switchMode(.words) }
        controls.cancelHold()
        if columns == .detailOnly { columns = .all }
        editingSearch = true
        searching = true
    }
    private func setQuery(_ value: String) {
        query = value
        updateResults(preferMatch: true)
    }
    private func endSearch() {
        searching = false
        editingSearch = false
    }
    private func moveSelection(by direction: Int) {
        guard mode != .map, !editingWord, let id = activeWord else { return }
        let sequence = mode == .words ? wordIDs : currentPassage.map(orderedWords) ?? []
        guard let index = sequence.firstIndex(of: id), sequence.indices.contains(index + direction) else { return }
        let next = sequence[index + direction]
        if mode == .words { selectedWord = next } else { passageWord = next }
    }

    private func openDocument() {
        if !NSWorkspace.shared.open(store.location.wordDocument) {
            notice = BookNotice(title: "未能打开文稿", detail: "请确认 Word 文稿已生成，并且 Mac 上有可以打开它的应用。")
        }
    }

    private func deleteSelection() {
        guard let id = activeWord else { return }
        edit("delete", receipt: DeletionReceipt(word: id, token: UUID().uuidString))
    }

    private var reviewBar: some View {
        let sequence = mode == .words ? wordIDs : currentPassage.map(orderedWords) ?? []
        let index = activeWord.flatMap { sequence.firstIndex(of: $0) } ?? 0
        return HStack(spacing: 2) {
            step(-1).disabled(index == 0 || editingWord)
            Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 15).accessibilityHidden(true)
            Label(controls.showsMeaning ? "松开隐藏释义" : "按住空格看释义",
                  systemImage: controls.showsMeaning ? "eye.fill" : "eye")
                .font(.body.weight(.medium))
                .foregroundStyle(controls.showsMeaning ? readingInk : Color.primary)
                .frame(minWidth: 138, minHeight: 38)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !controls.pointerHeld { controls.pointerHeld = true } }
                    .onEnded { _ in controls.pointerHeld = false })
                .onDisappear { if controls.pointerHeld { controls.pointerHeld = false } }
                .accessibilityLabel("按住空格看释义")
                .help("按住空格或鼠标查看释义，松开即遮住")
                .accessibilityHint("按住空格或鼠标显示，松开隐藏")
                .accessibilityValue(controls.showsMeaning ? "已显示" : "已隐藏")
            Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 15).accessibilityHidden(true)
            step(1).disabled(index + 1 >= sequence.count || editingWord)
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .modifier(ReaderSurface(reduceTransparency: reduceTransparency, contrast: contrast))
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
    }

    private func step(_ direction: Int) -> some View {
        let title = direction < 0 ? "上一个词" : "下一个词"
        return Button {
            endSearch()
            moveSelection(by: direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.up" : "chevron.down")
                .font(.body.weight(.semibold)).frame(width: 34, height: 34).contentShape(Circle())
        }
        .buttonStyle(.borderless).accessibilityLabel(title)
        .help(title + (direction < 0 ? "（↑ 或 ←）" : "（↓ 或 →）"))
    }

    private func edit(_ action: String, receipt: DeletionReceipt) {
        guard !editingWord else { return }
        editingWord = true
        let root = store.location.root
        BookDelegate.beginWrite()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try BookTools.run("book_edit.py", [root.path, action, receipt.word, receipt.token])
                let result = try JSONDecoder().decode(EditResult.self, from: data)
                DispatchQueue.main.async {
                    if action == "delete" {
                        undoData = (try? JSONEncoder().encode(receipt)) ?? Data()
                        if mode == .map, mapWord == receipt.word {
                            mapPinned = false
                            mapWord = nil
                        }
                    }
                    if action == "undo" { undoData = Data() }
                    if let warning = result.warning {
                        notice = BookNotice(title: "词库已保存，文稿同步未完成", detail: warning, retrySync: true)
                    }
                    editingWord = false
                    store.refresh()
                    BookDelegate.endWrite()
                }
            } catch {
                DispatchQueue.main.async {
                    editingWord = false
                    notice = BookNotice(title: "操作未完成", detail: error.localizedDescription)
                    store.refresh()
                    BookDelegate.endWrite()
                }
            }
        }
    }

    private struct EditResult: Decodable { let warning: String? }
    private func save(_ type: UTType) {
        let isBackup = type == .zip
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = isBackup ? "阅读生词本备份.zip" : "阅读生词本.json"
        panel.begin { answer in
            guard answer == .OK, let destination = panel.url else { return }
            let location = store.location
            BookDelegate.beginWrite()
            if isBackup { backingUp = true }
            DispatchQueue.global(qos: .utility).async {
                do {
                    if isBackup {
                        _ = try BookTools.run("book_backup.py", [location.root.path, destination.path])
                    } else {
                        try Data(contentsOf: location.json).write(to: destination, options: .atomic)
                    }
                    DispatchQueue.main.async {
                        if isBackup { backingUp = false }
                        NSWorkspace.shared.activateFileViewerSelecting([destination])
                        BookDelegate.endWrite()
                    }
                } catch {
                    DispatchQueue.main.async {
                        if isBackup { backingUp = false }
                        notice = BookNotice(title: isBackup ? "备份未完成" : "导出未完成", detail: error.localizedDescription)
                        BookDelegate.endWrite()
                    }
                }
            }
        }
    }
}

enum BookTools {
    static func run(_ script: String, _ arguments: [String], input: Data? = nil) throws -> Data {
        let resources = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        let task = pythonProcess(resources: resources)
        task.arguments = ["-B", resources.appendingPathComponent("runtime/book/" + script).path] + arguments
        let output = Pipe()
        task.standardOutput = output
        task.standardError = output
        let stdin = Pipe()
        if input != nil { task.standardInput = stdin }
        try task.run()
        if let input {
            try stdin.fileHandleForWriting.write(contentsOf: input)
            try stdin.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw NSError(domain: "ReadingBook", code: 1, userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
        }
        return data
    }
}

extension Notification.Name {
    static let bookFind = Self("ReadingBook.Find")
    static let bookMove = Self("ReadingBook.Move")
    static let bookMapEscape = Self("ReadingBook.MapEscape")
    static let bookReopen = Self("ReadingBook.Reopen")
}
