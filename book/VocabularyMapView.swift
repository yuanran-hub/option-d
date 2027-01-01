import AppKit
import SwiftUI
import WebKit

// Constructed only when the graph is on screen. No write access to the lookup database.
private final class MapWorker: @unchecked Sendable {
    static let shared = MapWorker()
    private let queue = DispatchQueue(label: "reading.book.map", qos: .utility)
    private var model: MapLayout?
    private var previous: (UUID, String)?
    func request(_ index: BookIndex, done: @escaping @MainActor (String?) -> Void) {
        queue.async { [self] in
            if let (id, text) = previous, id == index.snapshotID {
                DispatchQueue.main.async { done(text) }
                return
            }
            do {
                if model == nil {
                    let custom = ProcessInfo.processInfo.environment["IELTS_LOOKUP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
                    let location = custom ?? FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first
                    let cache = location?.appendingPathComponent("io.github.yuanran-hub.option-d.readingbook/map-positions-v1.json")
                    model = MapLayout(cacheURL:cache)
                }
                guard let model else { throw CocoaError(.fileNoSuchFile) }
                let text = String(decoding: try JSONEncoder().encode(model.build(index)),as:UTF8.self)
                previous = (index.snapshotID,text)
                DispatchQueue.main.async { done(text) }
            } catch {
                DispatchQueue.main.async { done(nil) }
            }
        }
    }
}

struct VocabularyMapView: NSViewRepresentable {
    let index: BookIndex
    @Binding var selection: String?
    let deletionTarget: String?
    let onDelete: (String) -> Void
    let onExit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(context.coordinator, name:"wordMap")
        let web = WKWebView(frame:.zero,configuration:config)
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = false
        web.underPageBackgroundColor = .white
        web.navigationDelegate = context.coordinator
        context.coordinator.web = web
        context.coordinator.open()
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.update(self)
    }
    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.web = nil
        web.navigationDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName:"wordMap")
        web.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var web: WKWebView?
        private var parent: VocabularyMapView
        private let initial: String
        private var latest: UUID?
        private var payload: String?
        private var ready = false
        private var started = false
        private var restarts = 0

        init(_ view: VocabularyMapView) {
            parent = view
            initial = view.selection ?? ""
            super.init()
            NotificationCenter.default.addObserver(self,selector:#selector(escape),name:.bookMapEscape,object:nil)
        }
        func open() {
            guard let url = Bundle.main.url(forResource:"WordMap",withExtension:"html"),
                  let page = try? String(contentsOf:url,encoding:.utf8) else { fail(); return }
            ready = false
            started = false
            web?.loadHTMLString(page,baseURL:nil)
        }
        private func fail() {
            ready = false
            payload = nil
            web?.loadHTMLString("<meta charset=utf-8><p style='font:15px system-ui;text-align:center;margin:40px'>图谱加载失败，请切回单词再试。生词本仍可正常使用。</p>",baseURL:nil)
        }
        @objc private func escape() {
            guard let web, web.window?.isKeyWindow == true else { return }
            guard ready,started else { parent.onExit();return }
            web.evaluateJavaScript("window.exitLevel()") { [weak self] _,error in
                if error != nil { self?.parent.onExit() }
            }
        }
        private func syncDeletionTarget() {
            guard ready else { return }
            web?.callAsyncJavaScript("window.setDeletionTarget(target)",
                                     arguments:["target":parent.deletionTarget ?? ""],
                                     in:nil,in:.page,completionHandler:nil)
        }
        func update(_ view: VocabularyMapView) {
            let previousTarget = parent.deletionTarget
            parent = view
            if previousTarget != view.deletionTarget { syncDeletionTarget() }
            let id = view.index.snapshotID
            if latest == id { return }
            latest = id
            payload = nil
            MapWorker.shared.request(view.index) { [weak self] result in
                guard let self, self.latest == id, self.web != nil else { return }
                guard let result else { fail();return }
                payload = result
                display()
            }
        }
        private func display() {
            guard ready, let web, let payload else { return }
            let first = !started
            started = true
            let args: [String:Any] = ["snapshot":payload,"selected":first ? initial : (parent.selection ?? ""),
                                      "reduceMotion":NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                      "reduceTransparency":NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency]
            // Pass data as an argument. Clipboard text never becomes executable HTML or JS.
            web.callAsyncJavaScript("return window.updateMap(JSON.parse(snapshot), selected, reduceMotion, reduceTransparency)",
                                    arguments:args,in:nil,in:.page) { [weak self] result in
                guard let self, self.web != nil else { return }
                if case .failure = result { fail() }
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if webView.window?.isKeyWindow == true { webView.window?.makeFirstResponder(webView) }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard restarts == 0 else { return }
            restarts += 1
            parent.selection = nil
            open()
        }
        func userContentController(_ userContentController: WKUserContentController,didReceive message: WKScriptMessage) {
            guard web != nil, message.frameInfo.isMainFrame, let body = message.body as? [String:String] else { return }
            switch body["action"] {
            case "ready": ready = true; syncDeletionTarget(); display()
            case "delete":
                guard let name = body["word"], name == parent.deletionTarget,
                      name == parent.selection, parent.index.byWord[name] != nil else {
                    syncDeletionTarget()
                    return
                }
                parent.onDelete(name)
            case "exit": parent.onExit()
            case "select":
                if let name = body["word"], parent.index.byWord[name] != nil { parent.selection = name }
                else { parent.selection = nil }
            default: break
            }
        }
    }
}
