import SwiftUI

struct CenteredWordList: View {
    let words: [String]
    @Binding var selection: String?
    let onPick: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)
    @StateObject private var motion = WheelMotion()
    @State private var isHandScrolling = false
    @State private var handSelection: String?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: String?
    private let rowHeight = ceil(19 * ReadingStyle.scale) + 16
    private let ink = Color(nsColor: ReadingStyle.ink)

    var body: some View {
        GeometryReader { viewport in
            // Include the search and sort controls in the visual center. Both end rows
            // still have the same document offset as any other item: index × rowHeight.
            let top = max(0, viewport.frame(in: .global).minY)
            let middle = max(rowHeight / 2, ((viewport.size.height - top) / 2).rounded())
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(words, id: \.self) { word in
                        let selected = selection == word
                        Button {
                            isHandScrolling = false
                            onPick()
                            selection = word
                        } label: {
                            Text(word)
                                .font(.system(size: 15 * ReadingStyle.scale, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? ink : Color.primary)
                                .lineLimit(1).padding(.horizontal, 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: rowHeight).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background {
                            if hovered == word && !selected {
                                Capsule().fill(.primary.opacity(0.055)).padding(.horizontal, 9)
                            }
                        }
                        .onHover { inside in
                            if inside { hovered = word } else if hovered == word { hovered = nil }
                        }
                        .help(word)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                // End padding lets the first and last rows reach the same center as every other row.
                .padding(.top, max(0, middle - rowHeight / 2))
                .padding(.bottom, max(0, viewport.size.height - middle - rowHeight / 2))
                .background(WheelScrollAttachment(motion: motion))
            }
            .background(alignment: .top) {
                if selection != nil {
                    // One stationary navigation lens. The words scroll over it, never
                    // creating a new or nested glass surface for individual rows.
                    Group {
                        if reduceTransparency || contrast == .increased {
                            Capsule().fill(Color(nsColor: .controlBackgroundColor))
                                .overlay(Capsule().strokeBorder(ink, lineWidth: 1.5))
                        } else {
                            Capsule().fill(ink.opacity(0.075))
                                .glassEffect(.regular, in: Capsule())
                        }
                    }
                    .frame(height: rowHeight)
                    .padding(.horizontal, 9)
                    .offset(y: middle - rowHeight / 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .mask {
                let fade = min(0.09, 18 / max(1, viewport.size.height))
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: fade),
                    .init(color: .black, location: 1 - fade), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Int.self, of: { row(at: $0) }) { _, index in
                if isHandScrolling { selectRow(index) }
            }
            .onScrollPhaseChange { _, phase, context in
                switch phase {
                case .tracking, .interacting, .decelerating:
                    motion.stop()
                    isHandScrolling = true
                case .idle where isHandScrolling:
                    let index = row(at: context.geometry)
                    isHandScrolling = false
                    selectRow(index)
                    center(animated: true)
                default: break
                }
            }
            .onChange(of: selection) { old, new in
                if isHandScrolling && handSelection == new { return }
                isHandScrolling = false
                center(animated: old != nil && new != nil)
            }
            .onChange(of: viewport.size.height, initial: true) { center(animated: false) }
            .onChange(of: words) { isHandScrolling = false; center(animated: false) }
            .onChange(of: reduceMotion) { if reduceMotion { center(animated: false) } }
            .onDisappear { motion.stop() }
            .accessibilityLabel("单词列表")
        }
    }

    private func row(at geometry: ScrollGeometry) -> Int {
        let y = geometry.contentOffset.y + geometry.contentInsets.top
        return min(max(Int((y / rowHeight).rounded()), 0), words.count - 1)
    }

    private func selectRow(_ index: Int) {
        guard words.indices.contains(index) else { return }
        handSelection = words[index]
        if selection != words[index] { selection = words[index] }
    }

    private func center(animated: Bool) {
        guard let selection, let index = words.firstIndex(of: selection) else { motion.stop(); return }
        let y = CGFloat(index) * rowHeight
        if animated && !reduceMotion && motion.move(to: y) { return }
        motion.stop()
        position.scrollTo(y: y)
    }
}
