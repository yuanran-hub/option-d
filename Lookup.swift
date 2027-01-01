import AppKit
import Carbon
import NaturalLanguage

let backendPath = Bundle.main.resourceURL!.appendingPathComponent("runtime/backend.py").path

final class ReadingTextView: NSTextView {
    var passageSelection: ((NSRange) -> Void)?
    // When a scrollbar is needed, reserve its gutter on the trailing edge only.
    override var textContainerOrigin: NSPoint {
        NSPoint(x: 0, y: super.textContainerOrigin.y)
    }
    // Track the gesture before following a word link. A drag must never also look up its first word.
    override func mouseDown(with event: NSEvent) {
        guard let passageSelection, let window, let layout = layoutManager, let container = textContainer else {
            super.mouseDown(with: event)
            return
        }
        let down = convert(event.locationInWindow, from: nil)
        let anchor = characterIndexForInsertion(at: down)
        var dragged = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            if hypot(point.x - down.x, point.y - down.y) >= 3 { dragged = true }
            if dragged {
                _ = autoscroll(with: next)
                let end = characterIndexForInsertion(at: convert(next.locationInWindow, from: nil))
                setSelectedRange(NSRange(location: min(anchor, end), length: abs(end - anchor)))
            }
            if next.type == .leftMouseUp {
                if dragged {
                    if selectedRange().length > 0 { passageSelection(selectedRange()) }
                } else if layout.numberOfGlyphs > 0 {
                    let origin = textContainerOrigin
                    let p = NSPoint(x: down.x - origin.x, y: down.y - origin.y)
                    let glyph = layout.glyphIndex(for: p, in: container)
                    guard glyph < layout.numberOfGlyphs else { break }
                    let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                    if box.contains(p) {
                        passageSelection(NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 1))
                    }
                }
                break
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A single native behind-window material. The text never sits on a glass card.
private final class ReadingSurface: NSVisualEffectView {
    private let paper = NSView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .sidebar
        blendingMode = .behindWindow
        state = .active
        paper.wantsLayer = true
        paper.autoresizingMask = [.width, .height]
        paper.frame = bounds
        addSubview(paper)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }
    @objc private func refresh() {
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency ||
                    workspace.accessibilityDisplayShouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            paper.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(solid ? 1 : 0.24).cgColor
        }
    }
}

private final class ReadingMargin: NSView {
    override func draw(_ dirtyRect: NSRect) {
        ReadingStyle.rule.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.width / 2, yRadius: bounds.width / 2).fill()
    }
}

final class LookupPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var onSearch: (() -> Void)?
    var onBook: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            onDismiss?()
            return true
        }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.keyCode {
            case UInt16(kVK_ANSI_F): onSearch?(); return true
            case UInt16(kVK_ANSI_B): onBook?(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }
}

final class LookupProvider: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate, NSToolbarDelegate {
    var panel: NSPanel?
    var input: NSSearchField!
    var headword: NSTextView!
    private var headingScroll: NSScrollView!
    private var headingHeight: NSLayoutConstraint!
    private var lemmaText = ""
    private var phoneticText = ""
    private var headingWidth: CGFloat = 0
    private var hasPresented = false
    private var guide: GuideWindow?
    private var backgroundLaunch = false
    private var usedApp = false
    var bodyStack: NSStackView!
    var contextCard: NSView!
    var meaningScroll: NSScrollView!
    var meaningHeight: NSLayoutConstraint!
    var contextHeight: NSLayoutConstraint!
    var statusIcon: NSImageView!
    var markedWords: [NSRange] = []
    var selectedParts: [Int] = []
    var meaning: NSTextView!
    var status: NSTextField!
    var statusItem: NSStatusItem?
    var hotKey: EventHotKeyRef?
    var returnApplication: NSRunningApplication?
    var shortcutAvailable = false
    var contextView: NSTextView!
    var contextScroll: NSScrollView!
    var copiedContext = ""
    var lookupSource = ""
    var tokenRanges: [NSRange] = []
    var worker: Process?
    var workerInput: FileHandle?
    var currentRequest = ""
    var pending: [String: [String: Any]] = [:]
    var alternate: NSButton!
    var scanID = ""
    var phraseRow: NSStackView!
    var online: NSButton!
    struct PhraseChoice {
        let range: NSRange
        let parts: [Int]?
        let lemma: String
    }
    var phraseRanges: [PhraseChoice] = []
    private let pipeQueue = DispatchQueue(label: "lookup.requests", qos: .userInitiated)
    var selectedSurface = ""
    var selectedHint = ""

    private let bodyInset: CGFloat = 24
    private let bodyTop: CGFloat = 14
    private let footerHeight: CGFloat = 48
    private let passageFont = ReadingStyle.serif(ReadingStyle.passage)
    private let titleFont = ReadingStyle.serif(36 * ReadingStyle.scale, weight: .medium)
    private var phraseLayoutWidth: CGFloat = 0

    func startWorker() {
        let process = pythonProcess(resources: Bundle.main.resourceURL!)
        var arguments = ["-B", backendPath, "--serve"]
        if let testRoot = ProcessInfo.processInfo.environment["IELTS_LOOKUP_TEST_ROOT"] {
            arguments += ["--root", testRoot]
        }
        process.arguments = arguments
        let stdinPipe = Pipe(), stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            worker = process
            workerInput = stdinPipe.fileHandleForWriting
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var buffer = Data()
                while true {
                    let chunk = stdoutPipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let newline = buffer.firstIndex(of: 10) {
                        let line = buffer[..<newline]
                        buffer.removeSubrange(...newline)
                        if let result = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                            DispatchQueue.main.async { self?.receive(result) }
                        }
                    }
                }
                DispatchQueue.main.async {
                    guard let self, self.worker === process else { return }
                    if !self.pending.isEmpty {
                        self.setStatus("部分词条尚未确认保存，请重新查词", symbol: "exclamationmark.circle")
                    }
                }
            }
        } catch { setStatus("查词服务未启动：" + error.localizedDescription, symbol: "exclamationmark.circle") }
    }

    func receive(_ result: [String: Any]) {
        guard let id = result["id"] as? String else { return }
        let event = result["event"] as? String ?? ""
        if event == "phrases" {
            if id == scanID { receivePhrases(result) }
            return
        }
        if event == "saved" || result["error"] != nil { pending.removeValue(forKey: id) }
        guard id == currentRequest else { return }
        if let error = result["error"] as? String {
            let databaseUnavailable = error.localizedCaseInsensitiveContains("unable to open database")
            if event == "result" {
                setMeaning(databaseUnavailable ? "无法打开本地词典，请重新打开「查词」后再试。" : error)
                setStatus("未能查词", symbol: "exclamationmark.circle")
                fitPanel()
            } else {
                setStatus(databaseUnavailable ? "无法打开生词本，请重启查词后再试" : "未能收录，请重试", symbol: "exclamationmark.circle")
            }
            status.toolTip = error
            return
        }
        if event == "result" {
            let lemma = result["lemma"] as? String ?? selectedSurface
            let phonetic = result["phonetic"] as? String ?? ""
            setHeading(lemma, phonetic: phonetic)
            let translation = result["translation"] as? String ?? ""
            let missingPhrase = translation.isEmpty && selectedSurface.contains(" ")
            online.isHidden = !missingPhrase
            setMeaning(missingPhrase ? "本地未收录这个短语" : (translation.isEmpty ? "词库暂无中文释义" : translation))
            alternate.isHidden = result["has_inflection"] as? Bool != true
            alternate.title = lemma == selectedSurface.lowercased() ? "查看原形" : "查 " + selectedSurface
            setStatus("正在收录", symbol: "clock")
            fitPanel()
        } else if event == "saved" {
            if result["superseded_by_delete"] as? Bool == true {
                setStatus("已从生词本删除", symbol: "trash")
            } else if result["document_updated"] as? Bool == true {
                setStatus(copiedContext.isEmpty ? "已收录" : "已收录词条和原文", symbol: "checkmark.circle")
            } else {
                setStatus("词条已保存，文稿更新失败", symbol: "exclamationmark.circle")
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        pipeQueue.sync { try? workerInput?.close() }
        guard let process = worker, process.isRunning else { return .terminateNow }
        DispatchQueue.global().async {
            process.waitUntilExit()
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        backgroundLaunch = GuidePolicy.background(NSAppleEventManager.shared().currentAppleEvent)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.servicesProvider = self
        NSUpdateDynamicServices()
        setupClipboardShortcut()
        startWorker()
        backgroundLaunch = backgroundLaunch || GuidePolicy.background(NSAppleEventManager.shared().currentAppleEvent)
        // Warm the lookup panel before offering help. Neither step reads the clipboard.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.panel == nil { self.makePanel() }
            self.offerGuide(background: self.backgroundLaunch)
        }
    }

    private func offerGuide(background: Bool) {
        let root = ProcessInfo.processInfo.environment["IELTS_LOOKUP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("OptionD", isDirectory: true)
        if GuidePolicy.shouldOffer(background: background, alreadyUsed: usedApp, defaults: .standard, root: root) {
            showGuide()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { offerGuide(background: false) }
        return false
    }

    @objc func showGuide() {
        if guide?.isVisible != true { guide = GuideWindow(shortcut: shortcutAvailable) }
        NSApp.activate()
        guide?.makeKeyAndOrderFront(nil)
        UserDefaults.standard.set(true, forKey: GuidePolicy.seenKey)
    }

    func setupClipboardShortcut() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let provider = Unmanaged<LookupProvider>.fromOpaque(context).takeUnretainedValue()
            provider.clipboardLookup()
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), nil)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(optionKey),
                                        EventHotKeyID(signature: 0x49454C54, id: 1),
                                        GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &hotKey)
        shortcutAvailable = result == noErr
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "词"
        statusItem?.button?.toolTip = "复制英文后按 ⌥D，中文释义和收录自动完成"
        let menu = NSMenu()
        let lookupItem = NSMenuItem(title: "查询剪贴板", action: #selector(clipboardLookup), keyEquivalent: "d")
        lookupItem.keyEquivalentModifierMask = .option
        lookupItem.target = self
        menu.addItem(lookupItem)
        let manual = NSMenuItem(title: "输入单词或原文…", action: #selector(focusSearch), keyEquivalent: "f")
        manual.target = self
        menu.addItem(manual)
        let documentItem = NSMenuItem(title: "打开生词本", action: #selector(openBook), keyEquivalent: "b")
        documentItem.target = self
        menu.addItem(documentItem)
        menu.addItem(.separator())
        let guideItem = NSMenuItem(title: "使用教程…", action: #selector(showGuide), keyEquivalent: "")
        guideItem.target = self
        menu.addItem(guideItem)
        let quitItem = NSMenuItem(title: "退出查词", action: #selector(quit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem?.menu = menu
    }

    @objc func clipboardLookup() {
        guard let term = NSPasteboard.general.string(forType: .string), !term.isEmpty else {
            showPanel(term: "", source: "复制后查词", performLookup: false)
            setStatus("剪贴板里没有可查的文字", symbol: "clipboard")
            return
        }
        let source = NSWorkspace.shared.frontmostApplication?.localizedName ?? "复制后查词"
        showPanel(term: term, source: source + " · 复制后查词", performLookup: true)
    }

    @objc func quit() { NSApplication.shared.terminate(nil) }

    @objc func lookup(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let term = pasteboard.string(forType: .string) else {
            error.pointee = "没有收到选中的英文。" as NSString
            return
        }
        let source = NSWorkspace.shared.frontmostApplication?.localizedName ?? "选词查词"
        showPanel(term: term, source: source, performLookup: true)
    }

    private let searchID = NSToolbarItem.Identifier("LookupSearch")
    private let pasteID = NSToolbarItem.Identifier("LookupClipboard")
    private let bookID = NSToolbarItem.Identifier("LookupDocument")
    private var searchItem: NSSearchToolbarItem!

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, searchID, pasteID, bookID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == searchID {
            searchItem = NSSearchToolbarItem(itemIdentifier: id)
            input = searchItem.searchField
            input.placeholderString = "搜索单词或原文"
            input.setAccessibilityLabel("输入单词或原文，回车查词")
            input.sendsWholeSearchString = true
            input.target = self
            input.action = #selector(manualLookup)
            searchItem.preferredWidthForSearchField = 245
            searchItem.toolTip = "手动查词（⌘F）"
            return searchItem
        }
        guard id == pasteID || id == bookID else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        let paste = id == pasteID
        item.label = paste ? "查剪贴板" : "生词本"
        item.isBordered = true
        item.toolTip = paste ? "查剪贴板中的英文（⌥D）" : "打开生词本（⌘B）"
        item.image = NSImage(systemSymbolName: paste ? "clipboard" : "book", accessibilityDescription: item.label)
        item.target = self
        item.action = paste ? #selector(clipboardLookup) : #selector(openBook)
        return item
    }

    private func readingView(in scroll: NSScrollView, label: String) -> NSTextView {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let text = ReadingTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = .zero
        text.setAccessibilityLabel(label)
        scroll.documentView = text
        return text
    }

    func makePanel() {
        let window = LookupPanel(contentRect: NSRect(x: 0, y: 0, width: 502, height: 216),
                                 styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel = window
        window.title = "查词"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "LookupTools")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.onDismiss = { [weak self] in self?.closePanel() }
        window.onSearch = { [weak self] in self?.focusSearch() }
        window.onBook = { [weak self] in self?.openBook() }
        window.delegate = self
        let surface = ReadingSurface(frame: window.contentView?.bounds ?? .zero)
        window.contentView = surface
        let contentTop = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? surface.safeAreaLayoutGuide.topAnchor

        bodyStack = NSStackView()
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 9
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(bodyStack)

        contextCard = NSView()
        let margin = ReadingMargin()
        margin.translatesAutoresizingMaskIntoConstraints = false
        margin.setAccessibilityElement(false)
        contextCard.addSubview(margin)
        contextScroll = NSScrollView()
        contextView = readingView(in: contextScroll, label: "原文，点按单词查义")
        contextView.delegate = self
        (contextView as? ReadingTextView)?.passageSelection = { [weak self] range in self?.selectPassage(range) }
        contextView.textColor = .labelColor
        contextView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        contextScroll.translatesAutoresizingMaskIntoConstraints = false
        contextCard.addSubview(contextScroll)
        contextHeight = contextCard.heightAnchor.constraint(equalToConstant: 45)
        NSLayoutConstraint.activate([
            margin.leadingAnchor.constraint(equalTo: contextCard.leadingAnchor),
            margin.widthAnchor.constraint(equalToConstant: ReadingStyle.ruleWidth),
            margin.topAnchor.constraint(equalTo: contextCard.topAnchor, constant: 2),
            margin.bottomAnchor.constraint(equalTo: contextCard.bottomAnchor, constant: -3),
            contextScroll.leadingAnchor.constraint(equalTo: contextCard.leadingAnchor, constant: ReadingStyle.margin),
            contextScroll.trailingAnchor.constraint(equalTo: contextCard.trailingAnchor),
            contextScroll.topAnchor.constraint(equalTo: contextCard.topAnchor),
            contextScroll.bottomAnchor.constraint(equalTo: contextCard.bottomAnchor),
            contextHeight
        ])

        headingScroll = NSScrollView()
        headword = readingView(in: headingScroll, label: "词条和音标")
        headingHeight = headingScroll.heightAnchor.constraint(equalToConstant: 48)
        headingHeight.isActive = true
        meaningScroll = NSScrollView()
        meaning = readingView(in: meaningScroll, label: "中文释义")
        meaningHeight = meaningScroll.heightAnchor.constraint(equalToConstant: 28)
        meaningHeight.priority = .defaultHigh
        meaningHeight.isActive = true

        alternate = NSButton(title: "", target: self, action: #selector(toggleLemma))
        configureAction(alternate, icon: "arrow.triangle.2.circlepath")
        alternate.toolTip = "切换所查拼写和词典原形"
        phraseRow = NSStackView()
        phraseRow.orientation = .horizontal
        phraseRow.spacing = 6
        phraseRow.alignment = .centerY
        phraseRow.distribution = .gravityAreas
        phraseRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        online = NSButton(title: "用有道查短语", target: self, action: #selector(searchOnline))
        configureAction(online, icon: "arrow.up.right.square")
        online.toolTip = "在浏览器中用有道查询所选短语"
        for view in [contextCard!, phraseRow!, headingScroll!, meaningScroll!, alternate!, online!] as [NSView] {
            bodyStack.addArrangedSubview(view)
            if view === alternate || view === online {
                view.widthAnchor.constraint(lessThanOrEqualTo: bodyStack.widthAnchor).isActive = true
            } else {
                view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
            }
        }
        bodyStack.setCustomSpacing(11, after: contextCard)
        bodyStack.setCustomSpacing(13, after: phraseRow)
        bodyStack.setCustomSpacing(10, after: headingScroll)

        statusIcon = NSImageView()
        statusIcon.contentTintColor = ReadingStyle.note
        statusIcon.setAccessibilityElement(false)
        status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 12)
        status.textColor = ReadingStyle.note
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [statusIcon, status])
        footer.spacing = 6
        footer.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(footer)
        let close = NSButton(title: "Esc 收起", target: self, action: #selector(closePanel))
        close.isBordered = true
        close.bezelStyle = .accessoryBarAction
        close.showsBorderOnlyWhileMouseInside = true
        close.contentTintColor = ReadingStyle.note
        close.setAccessibilityLabel("收起查词浮窗")
        close.keyEquivalent = "\u{1b}"
        close.keyEquivalentModifierMask = []
        close.font = .systemFont(ofSize: 12)
        close.toolTip = "收起浮窗，返回阅读"
        close.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(close)
        NSLayoutConstraint.activate([
            bodyStack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: bodyInset),
            bodyStack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -bodyInset),
            bodyStack.topAnchor.constraint(equalTo: contentTop, constant: bodyTop),
            bodyStack.bottomAnchor.constraint(lessThanOrEqualTo: surface.bottomAnchor, constant: -footerHeight),
            statusIcon.widthAnchor.constraint(equalToConstant: 14),
            statusIcon.heightAnchor.constraint(equalToConstant: 14),
            footer.leadingAnchor.constraint(equalTo: bodyStack.leadingAnchor),
            footer.centerYAnchor.constraint(equalTo: surface.bottomAnchor, constant: -footerHeight / 2),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -10),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant: 66),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            close.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -bodyInset + 5),
            close.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        for view in bodyStack.arrangedSubviews { view.isHidden = true }
    }

    private func setStatus(_ message: String, symbol: String) {
        guard let status else { return }
        status.stringValue = message
        status.toolTip = message
        statusIcon.contentTintColor = symbol == "checkmark.circle" ? ReadingStyle.ink : ReadingStyle.note
        statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    private func configureAction(_ button: NSButton, icon: String) {
        button.bezelStyle = .push
        button.borderShape = .capsule
        button.controlSize = .regular
        button.font = .systemFont(ofSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.cell?.lineBreakMode = .byTruncatingTail
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func setHeading(_ lemma: String, phonetic: String = "") {
        lemmaText = lemma
        phoneticText = phonetic
        headingScroll.isHidden = lemma.isEmpty
        headingWidth = 0
        layoutHeading(width: (panel?.contentView?.bounds.width ?? 502) - 2 * bodyInset)
        if headingScroll.contentView.bounds.minY > 0 { headword.scrollToBeginningOfDocument(nil) }
    }

    private func layoutHeading(width: CGFloat) {
        guard width != headingWidth, !headingScroll.isHidden else { return }
        headingWidth = width
        let unwrapped = (lemmaText as NSString).size(withAttributes: [.font: titleFont]).width
        let displayFont: NSFont
        if unwrapped > width && !lemmaText.contains(" ") {
            let rows: CGFloat = unwrapped > 1.32 * width ? 1.92 : 0.98
            let size = max(27 * ReadingStyle.scale, min(titleFont.pointSize, floor(titleFont.pointSize * width * rows / unwrapped)))
            displayFont = ReadingStyle.serif(size, weight: .medium)
        } else { displayFont = titleFont }
        let title = NSMutableAttributedString(string: lemmaText, attributes: [
            .font: displayFont, .foregroundColor: NSColor.textColor
        ])
        if !phoneticText.isEmpty {
            let pronunciation = NSAttributedString(string: "/" + phoneticText + "/", attributes: [
                .font: NSFont.systemFont(ofSize: ReadingStyle.phonetic), .foregroundColor: ReadingStyle.note
            ])
            let fits = title.size().width + pronunciation.size().width + 20 * ReadingStyle.scale < width
            title.append(NSAttributedString(string: fits ? "\u{2003}" : "\n",
                                            attributes: [.font: NSFont.systemFont(ofSize: ReadingStyle.phonetic)]))
            title.append(pronunciation)
        }
        headword.textStorage?.setAttributedString(title)
    }

    private func setMeaning(_ text: String) {
        let lines = ReadingLine.parse(text)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 5
        let indented = style.mutableCopy() as! NSMutableParagraphStyle
        indented.headIndent = ReadingLine.indent(lines)
        indented.tabStops = [NSTextTab(textAlignment: .left, location: indented.headIndent)]
        let styled = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: ReadingStyle.body)
        for (index, line) in lines.enumerated() {
            let paragraph = line.label.isEmpty ? style : indented
            if !line.label.isEmpty {
                styled.append(NSAttributedString(string: line.label + "\t", attributes: [
                    .font: ReadingLine.labelFont, .foregroundColor: ReadingStyle.note, .paragraphStyle: paragraph
                ]))
            }
            styled.append(NSAttributedString(string: line.meaning + (index + 1 == lines.count ? "" : "\n"),
                                              attributes: [.font: bodyFont, .foregroundColor: NSColor.labelColor,
                                                           .paragraphStyle: paragraph]))
        }
        meaning.textStorage?.setAttributedString(styled)
        meaningScroll.isHidden = lines.isEmpty
        if meaningScroll.contentView.bounds.minY > 0 { meaning.scrollToBeginningOfDocument(nil) }
    }

    private static let tokenPattern = try! NSRegularExpression(pattern: "[A-Za-z]+(?:['’‐‑-][A-Za-z]+)*")

    private func readingHeight(_ view: NSTextView, width: CGFloat, limit: CGFloat) -> CGFloat {
        guard let text = view.textStorage, text.length > 0 else { return 0 }
        let sample: NSAttributedString = text.length > 2048
            ? text.attributedSubstring(from: NSRange(location: 0, length: 2048)) : text
        let rect = sample.boundingRect(with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        let height = ceil(rect.height) + 4
        let inset: CGFloat = height > limit ? 8 : 0
        if view.textContainerInset.width != inset {
            view.textContainerInset = NSSize(width: inset, height: 0)
        }
        return min(limit, height)
    }

    private func fitPanel(keepingWindowHeight: Bool = false) {
        guard let panel, let surface = panel.contentView else { return }
        let bodyWidth = surface.bounds.width - 2 * bodyInset
        let available = keepingWindowHeight ? panel.contentLayoutRect.height : 0
        layoutHeading(width: bodyWidth)
        if !phraseRow.isHidden && abs(phraseLayoutWidth - bodyWidth) > 0.5 {
            layoutPhrases(width: bodyWidth)
        }
        if !headingScroll.isHidden {
            headingHeight.constant = readingHeight(headword, width: bodyWidth, limit: 148 * min(ReadingStyle.scale, 1.35))
        }
        if !contextCard.isHidden {
            let line = ceil(passageFont.ascender - passageFont.descender + passageFont.leading) + 5
            let cap = max(126, 3 * line, available - (headingScroll.isHidden ? 112 : 270))
            contextHeight.constant = readingHeight(contextView, width: bodyWidth - ReadingStyle.margin, limit: cap)
        }
        if !meaningScroll.isHidden {
            meaningHeight.constant = readingHeight(meaning, width: bodyWidth, limit: max(220, available - 165))
        }
        let visible = bodyStack.arrangedSubviews.filter { !$0.isHidden }
        var bodyHeight: CGFloat = 0
        for (index, view) in visible.enumerated() {
            if view === contextCard { bodyHeight += contextHeight.constant }
            else if view === phraseRow { bodyHeight += max(28, view.fittingSize.height) }
            else if view === headingScroll { bodyHeight += headingHeight.constant }
            else if view === meaningScroll { bodyHeight += meaningHeight.constant }
            else { bodyHeight += max(28, view.intrinsicContentSize.height) }
            if index + 1 < visible.count {
                let gap = bodyStack.customSpacing(after: view)
                bodyHeight += gap == NSStackView.useDefaultSpacing ? bodyStack.spacing : gap
            }
        }
        let chrome = panel.frame.height - panel.contentLayoutRect.height
        let height = ceil(chrome + bodyTop + bodyHeight + footerHeight)
        let top = panel.frame.maxY
        var frame = panel.frame
        let scrollAllowance = meaningScroll.isHidden ? 0 : max(0, meaningHeight.constant - 58 * ReadingStyle.scale)
        panel.minSize = NSSize(width: 410, height: height - scrollAllowance)
        let desired = keepingWindowHeight ? max(panel.minSize.height, frame.height) : height
        frame.size.height = min(desired, panel.screen?.visibleFrame.height ?? desired)
        frame.origin.y = top - frame.height
        if let screen = panel.screen {
            frame.origin.y = max(screen.visibleFrame.minY, frame.origin.y)
            frame = panel.constrainFrameRect(frame, to: screen)
        }
        if panel.frame != frame { panel.setFrame(frame, display: panel.isVisible) }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        fitPanel(keepingWindowHeight: true)
    }

    func showPanel(term: String, source: String, performLookup: Bool) {
        usedApp = true
        guide?.orderOut(nil)
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            returnApplication = frontmost
        }
        if panel == nil { makePanel() }
        if performLookup { presentSelection(term, source: source) }
        else {
            resetSelection(source: source)
            setMeaning("复制英文后按 ⌥D，或在上方输入单词。")
            setStatus(shortcutAvailable ? "等待查词" : "⌥D 已被占用，可使用工具栏的剪贴板",
                      symbol: shortcutAvailable ? "magnifyingglass" : "exclamationmark.circle")
            fitPanel()
        }
        if !hasPresented { panel?.center(); hasPresented = true }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        panel?.makeFirstResponder(panel?.contentView)
    }

    @objc func focusSearch() {
        if panel?.isVisible != true { showPanel(term: "", source: "手动查词", performLookup: false) }
        searchItem.beginSearchInteraction()
        input.selectText(nil)
    }

    @objc func manualLookup() {
        let term = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        presentSelection(term, source: "手动查词")
        panel?.makeFirstResponder(panel?.contentView)
    }

    private func resetSelection(source: String, keepingResultLayout: Bool = false) {
        currentRequest = ""
        scanID = ""
        phraseRanges = []
        phraseLayoutWidth = 0
        copiedContext = ""
        lookupSource = source
        markedWords = []
        selectedParts = []
        if input?.stringValue.isEmpty == false { input.stringValue = "" }
        for view in bodyStack.arrangedSubviews where !view.isHidden {
            if keepingResultLayout && (view === headingScroll || view === meaningScroll) { continue }
            view.isHidden = true
        }
    }

    func presentSelection(_ selection: String, source: String) {
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(location: 0, length: (text as NSString).length)
        tokenRanges = Self.tokenPattern.matches(in: text, range: range).map(\.range)
        let punctuation = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        let singleWord = tokenRanges.count == 1 &&
            Self.tokenPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "")
                .unicodeScalars.allSatisfy(punctuation.contains)
        resetSelection(source: source, keepingResultLayout: singleWord)
        guard !tokenRanges.isEmpty else {
            setMeaning("请复制一个英文单词，或一段含有英文的原文。")
            setStatus("未找到英文", symbol: "magnifyingglass")
            fitPanel()
            return
        }
        if singleWord {
            perform(term: (text as NSString).substring(with: tokenRanges[0]), source: source)
        } else {
            copiedContext = text
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5
            let attributed = NSMutableAttributedString(string: text, attributes: [
                .font: passageFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: style
            ])
            for (index, range) in tokenRanges.enumerated() {
                attributed.addAttribute(.link, value: URL(string: "lookup://word/\(index)")!, range: range)
            }
            contextView.textStorage?.setAttributedString(attributed)
            contextView.setSelectedRange(NSRange(location: 0, length: 0))
            contextView.scrollToBeginningOfDocument(nil)
            contextCard.isHidden = false
            bodyStack.setCustomSpacing(15, after: contextCard)
            setStatus("点词查义，拖选查短语", symbol: "hand.point.up.left")
            fitPanel()
            scanID = UUID().uuidString
            send(["action": "scan", "id": scanID, "text": text])
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL, let index = Int(url.lastPathComponent), tokenRanges.indices.contains(index) else { return true }
        selectPassage(tokenRanges[index])
        return true
    }

    private func receivePhrases(_ result: [String: Any]) {
        guard let choices = result["choices"] as? [[String: Any]] else { return }
        phraseRanges = choices.compactMap { item in
            guard let first = item["first"] as? Int, let last = item["last"] as? Int,
                  tokenRanges.indices.contains(first), tokenRanges.indices.contains(last), first <= last else { return nil }
            return PhraseChoice(range: NSUnionRange(tokenRanges[first], tokenRanges[last]),
                                parts: item["parts"] as? [Int], lemma: item["lemma"] as? String ?? "")
        }
        guard !phraseRanges.isEmpty else { return }
        let source = copiedContext as NSString
        if result["exact"] as? Bool == true, currentRequest.isEmpty {
            let term = source.substring(with: phraseRanges[0].range)
            copiedContext = ""
            contextCard.isHidden = true
            perform(term: term, source: lookupSource)
            fitPanel()
            return
        }
        layoutPhrases(width: (panel?.contentView?.bounds.width ?? 502) - 2 * bodyInset)
        updatePhraseVisibility()
        fitPanel()
    }

    // Once the only suggestion is in the heading, don't repeat it immediately above.
    // Selecting another word restores it without another dictionary scan.
    private func updatePhraseVisibility() {
        guard !copiedContext.isEmpty, let first = phraseRanges.first else {
            phraseRow.isHidden = true
            return
        }
        let alreadySelected = first.parts.map { $0 == selectedParts } ?? (markedWords == [first.range])
        phraseRow.isHidden = phraseRanges.count == 1 && alreadySelected
        bodyStack.setCustomSpacing(phraseRow.isHidden ? 15 : 11, after: contextCard)
    }

    private func layoutPhrases(width available: CGFloat) {
        let source = copiedContext as NSString
        phraseLayoutWidth = available
        for view in phraseRow.views(in: .leading) { phraseRow.removeView(view) }
        let label = NSTextField(labelWithString: "短语")
        label.font = .systemFont(ofSize: 12)
        label.textColor = ReadingStyle.note
        phraseRow.addView(label, in: .leading)
        let names = phraseRanges.map { $0.parts == nil ? source.substring(with: $0.range).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") : $0.lemma }
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        var remaining = max(60, available - label.intrinsicContentSize.width - 12)
        let overflowWidth: CGFloat = names.count > 1 ? 78 : 0
        var shown = 0
        for (i, name) in names.enumerated() {
            let width = ceil((name as NSString).size(withAttributes: [.font: font]).width) + 32
            let budget = remaining - (i + 1 < names.count ? overflowWidth : 0)
            if i > 0 && width > budget { break }
            let button = NSButton(title: name, target: self, action: #selector(choosePhrase(_:)))
            button.tag = i
            button.bezelStyle = .push
            button.borderShape = .capsule
            button.controlSize = .regular
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
            button.font = font
            button.cell?.lineBreakMode = .byTruncatingTail
            button.toolTip = name
            phraseRow.addView(button, in: .leading)
            button.widthAnchor.constraint(lessThanOrEqualToConstant: max(45, budget)).isActive = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.setAccessibilityLabel("查短语 " + name)
            remaining -= max(width, button.intrinsicContentSize.width + 8)
            shown += 1
        }
        if shown < names.count {
            let more = NSPopUpButton(frame: .zero, pullsDown: true)
            more.controlSize = .regular
            more.setAccessibilityLabel("更多短语")
            more.addItem(withTitle: "+\(names.count - shown)")
            for i in shown..<names.count {
                let item = NSMenuItem(title: names[i], action: #selector(choosePhrase(_:)), keyEquivalent: "")
                item.target = self
                item.tag = i
                more.menu?.addItem(item)
            }
            phraseRow.addView(more, in: .leading)
        }
    }

    @objc private func choosePhrase(_ sender: AnyObject) {
        let index = (sender as? NSControl)?.tag ?? (sender as? NSMenuItem)?.tag ?? -1
        if phraseRanges.indices.contains(index) {
            let choice = phraseRanges[index]
            selectPassage(choice.range, parts: choice.parts)
        }
    }

    @objc private func searchOnline() {
        var url = URLComponents(string: "https://www.youdao.com/result")!
        url.queryItems = [URLQueryItem(name: "word", value: selectedSurface), URLQueryItem(name: "lang", value: "en")]
        if let target = url.url { NSWorkspace.shared.open(target) }
    }

    private func selectPassage(_ selection: NSRange, parts: [Int]? = nil) {
        let indices = parts ?? tokenRanges.indices.filter { NSIntersectionRange(tokenRanges[$0], selection).length > 0 }
        guard indices.allSatisfy(tokenRanges.indices.contains) else { return }
        let tokens = indices.map { tokenRanges[$0] }
        guard let first = tokens.first, let last = tokens.last else { return }
        let range = NSUnionRange(first, last)
        let surface = (copiedContext as NSString).substring(with: range)
        if tokens.count > 1 && parts == nil {
            let rest = Self.tokenPattern.stringByReplacingMatches(in: surface, range: NSRange(location: 0, length: (surface as NSString).length), withTemplate: "")
            guard tokens.count <= 16 && rest.allSatisfy({ $0.isWhitespace }) else {
                setStatus("请选择一段连续的英文短语", symbol: "text.cursor")
                return
            }
        }
        contextView.textStorage?.beginEditing()
        for previous in markedWords {
            contextView.textStorage?.removeAttribute(.strokeWidth, range: previous)
            contextView.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: previous)
        }
        selectedParts = indices
        markedWords = parts == nil ? [range] : tokens
        updatePhraseVisibility()
        for mark in markedWords {
            contextView.textStorage?.addAttributes([
                .foregroundColor: ReadingStyle.ink,
                // Embolden the same outlines without changing their advance widths.
                // A tap near the end of a line must never push the word to a new line.
                .strokeWidth: -2.4
            ], range: mark)
        }
        contextView.textStorage?.endEditing()
        contextView.setSelectedRange(NSRange(location: range.location, length: 0))
        let word = tokens.map { (copiedContext as NSString).substring(with: $0) }.joined(separator: " ")
        var hint = ""
        if tokens.count == 1, let swiftRange = Range(range, in: copiedContext) {
            let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
            tagger.string = copiedContext
            tagger.setLanguage(.english, range: copiedContext.startIndex..<copiedContext.endIndex)
            hint = tagger.tag(at: swiftRange.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? ""
            let lexicalClass = tagger.tag(at: swiftRange.lowerBound, unit: .word, scheme: .lexicalClass).0
            if hint.lowercased() == word.lowercased() && lexicalClass == .verb { hint = "" }
        }
        perform(term: word.split(whereSeparator: { $0.isWhitespace }).joined(separator: " "), source: lookupSource, hint: hint)
    }

    @objc func toggleLemma() {
        // Explicitly querying the literal spelling preserves independently valid words.
        let hint = selectedHint == selectedSurface.lowercased() ? "" : selectedSurface.lowercased()
        perform(term: selectedSurface, source: lookupSource, hint: hint)
    }

    func perform(term: String, source: String, hint: String = "") {
        selectedSurface = term
        selectedHint = hint
        let id = UUID().uuidString
        currentRequest = id
        let request: [String: Any] = ["id": id, "term": term, "source": source, "context": copiedContext, "lemma_hint": hint, "parts": selectedParts]
        pending[id] = request
        // Start the worker before any label measurement. Results arrive on the main
        // queue, so they can't race the synchronous UI update below.
        send(request)
        online.isHidden = true
        setHeading(term)
        alternate.isHidden = true
        // Leave the scroll view attached across quick word changes. Reattaching
        // the entire stack can force two full layouts before the dictionary answers.
        meaning.string = ""
        if pending[id] != nil { setStatus("正在查词", symbol: "magnifyingglass") }
    }

    private func send(_ request: [String: Any]) {
        if worker?.isRunning != true { startWorker() }
        guard let id = request["id"] as? String else { return }
        guard let pipe = workerInput, worker?.isRunning == true else {
            pending.removeValue(forKey: id)
            return
        }
        pipeQueue.async {
            do {
                let bytes = try JSONSerialization.data(withJSONObject: request)
                try pipe.write(contentsOf: bytes + Data([10]))
            } catch {
                DispatchQueue.main.async {
                    self.pending.removeValue(forKey: id)
                    if self.currentRequest == id { self.setStatus("查词服务不可用，请重试", symbol: "exclamationmark.circle") }
                }
            }
        }
    }

    private var bookFocusObserver: NSObjectProtocol?

    @objc func openBook() {
        usedApp = true
        guide?.orderOut(nil)
        let book = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/阅读生词本.app")
        let workspace = NSWorkspace.shared
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let root = ProcessInfo.processInfo.environment["IELTS_LOOKUP_TEST_ROOT"] {
            config.environment = ["IELTS_LOOKUP_TEST_ROOT": root]
        }
        if bookFocusObserver == nil, let bookID = Bundle(url: book)?.bundleIdentifier {
            bookFocusObserver = workspace.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let active = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.panel?.level = active?.bundleIdentifier == bookID ? .normal : .floating
            }
        }
        workspace.openApplication(at: book, configuration: config) { _, error in
            if let error {
                DispatchQueue.main.async { NSAlert(error: error).runModal() }
            }
        }
    }

    @objc func closePanel() {
        currentRequest = ""
        scanID = ""
        panel?.orderOut(nil)
        returnApplication?.activate(options: [])
    }
    func windowWillClose(_ notification: Notification) { closePanel() }
}

@main
enum OptionDApp {
    static func main() {
        let application = NSApplication.shared
        let provider = LookupProvider()
        application.delegate = provider
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(provider) { application.run() }
    }
}
