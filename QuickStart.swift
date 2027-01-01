import AppKit
import Carbon
import SwiftUI

// This prompt must never sit between a shortcut and its result.
enum GuidePolicy {
    static let seenKey = "hasSeenQuickStart"
    static func background(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event else { return false }
        let reason = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        return event.eventID != AEEventID(kAEOpenApplication)
            || reason == AEKeyword(keyAELaunchedAsLogInItem)
            || reason == AEKeyword(keyAELaunchedAsServiceItem)
    }

    static func shouldOffer(background: Bool, alreadyUsed: Bool, defaults: UserDefaults, root: URL) -> Bool {
        guard !background, !alreadyUsed, !defaults.bool(forKey: seenKey) else { return false }
        let reading = root.appendingPathComponent("Reading", isDirectory: true)
        return !["查词自动收录.json", ".查词数据/records.sqlite"].contains {
            FileManager.default.fileExists(atPath: reading.appendingPathComponent($0).path)
        }
    }
}

// The sample lives entirely inside this view. No clipboard, worker request or saved word.
private struct QuickStart: View {
    let shortcut: Bool
    let dismiss: () -> Void
    @State private var choice = 3
    private let words = ["She", "turned", "the", "offer", "down."]
    private let readings = [("she", "她"), ("turn", "转动，转向"), ("the", "这个，那个"),
                            ("offer", "提议，邀约"), ("down", "向下"), ("turn down", "拒绝")]

    private func key(_ name: String) -> some View {
        Text(name).font(.system(size: 18, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10).frame(minWidth: 34, minHeight: 34)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
    }
    private var demo: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("点一个词，或试试下面的短语").font(.callout).foregroundStyle(Color(nsColor: ReadingStyle.note))
            HStack(spacing: 6) {
                ForEach(words.indices, id: \.self) { i in
                    let selected = choice == i || (choice == 5 && (i == 1 || i == 4))
                    Button { choice = i } label: {
                        Text(words[i]).font(.system(size: 23, weight: .medium, design: .serif))
                            .foregroundStyle(selected ? Color(nsColor: ReadingStyle.ink) : .primary)
                            .underline(selected).padding(.vertical, 2).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                     .accessibilityLabel("查看 \(words[i]) 的释义")
                     .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Button("turn down") { choice = 5 }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .accessibilityLabel("查看短语 turn down 的释义")
                Divider().frame(height: 14)
                Text(readings[choice].0).fontWeight(.semibold)
                Text(readings[choice].1)
            }.font(.body).frame(minHeight: 26)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("复制英文，按").font(.system(size: 24, weight: .semibold))
                    key("⌥ Option")
                    Text("+").font(.title3).foregroundStyle(.secondary)
                    key("D")
                }.accessibilityElement(children: .ignore)
                 .accessibilityLabel("复制英文，同时按 Option 和 D 查词")
                Text("单个词直接看释义，整句话可以点词查。按 Esc 收起浮窗。")
                    .foregroundStyle(Color(nsColor: ReadingStyle.note)).fixedSize(horizontal: false, vertical: true)
                if !shortcut {
                    Label("快捷键已被占用，请从菜单栏的「词」选择「查询剪贴板」。", systemImage: "exclamationmark.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            demo
            VStack(alignment: .leading, spacing: 5) {
                Label("从菜单栏的「词」打开生词本", systemImage: "book")
                    .font(.headline)
                Text("查过的词会自动收录。用 ↑ ↓ 换词，按住空格看释义，松开遮住。\n打开「图谱」，点圆点看词义，再点词条看原句和关联词。")
                    .foregroundStyle(Color(nsColor: ReadingStyle.note)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("示例不会收录，可从「词」重看教程。").font(.callout)
                    .foregroundStyle(Color(nsColor: ReadingStyle.note))
                Spacer()
                Button("知道了", action: dismiss).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 22)
        .frame(width: 474, alignment: .leading).fixedSize()
    }
}

final class GuideWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == UInt16(kVK_Escape) ||
            (event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command &&
             event.keyCode == UInt16(kVK_ANSI_W)) {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    init(shortcut: Bool) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 474, height: 395),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "查词使用教程"
        isReleasedWhenClosed = false
        isRestorable = false
        titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: QuickStart(shortcut: shortcut) { [weak self] in self?.close() })
        contentView = host
        setContentSize(host.fittingSize)
        center()
    }
}
