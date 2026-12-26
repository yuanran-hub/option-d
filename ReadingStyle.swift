import AppKit

/// Shared by the AppKit panel and the SwiftUI reader. Resolve colors for the drawing
/// appearance, including when only one window switches between light and dark.
enum ReadingStyle {
    static let scale = max(1, NSFont.preferredFont(forTextStyle: .body).pointSize / 13)
    static let body = 17 * scale
    static let passage = 18 * scale
    static let phonetic = 15 * scale
    static let part = 13 * scale
    static let margin: CGFloat = 15
    static let ruleWidth: CGFloat = 3

    static func serif(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return NSFont(descriptor: font.fontDescriptor.withDesign(.serif) ?? font.fontDescriptor,
                      size: size) ?? font
    }

    // Small annotations need more contrast than a secondary label on frosted material.
    static let note = NSColor(name: nil) { appearance in
        appearance.readingColor {
            let color = NSColor.labelColor.usingColorSpace(.sRGB) ?? .textColor
            return color.withAlphaComponent(appearance.isHighContrastReading ? 0.92 : 0.68)
        }
    }

    static let ink = NSColor(name: nil) { appearance in
        appearance.readingColor {
            guard let link = NSColor.linkColor.usingColorSpace(.sRGB),
                  let type = NSColor.textColor.usingColorSpace(.sRGB) else { return .linkColor }
            let mix: CGFloat = appearance.isHighContrastReading ? 0.43 : 0.18
            func component(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * (1 - mix) + y * mix }
            return NSColor(srgbRed: component(link.redComponent, type.redComponent),
                           green: component(link.greenComponent, type.greenComponent),
                           blue: component(link.blueComponent, type.blueComponent), alpha: 1)
        }
    }
    static let rule = NSColor(name: nil) { appearance in
        appearance.readingColor {
            let accent = ink.usingColorSpace(.sRGB) ?? .linkColor
            return accent.withAlphaComponent(appearance.isHighContrastReading ? 0.86 : 0.33)
        }
    }
}

private extension NSAppearance {
    func readingColor(_ value: () -> NSColor) -> NSColor {
        var resolved = NSColor.textColor
        performAsCurrentDrawingAppearance { resolved = value() }
        return resolved
    }
    var isHighContrastReading: Bool {
        let match = bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                     .accessibilityHighContrastDarkAqua])
        return name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua ||
            match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua ||
            NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
}

/// A part of speech or a field label gets its own column. Keep the dictionary text intact.
struct ReadingLine {
    let label: String
    let meaning: String

    private static let prefix = try! NSRegularExpression(pattern: #"^(?:(?:[a-z]{1,7}\.)+|\[[^\]\n]{1,7}\])(?=\s+\S)"#)
    static func parse(_ text: String) -> [ReadingLine] {
        text.split(separator: "\n").compactMap { slice in
            let line = slice.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { return nil }
            let ns = line as NSString
            if let part = prefix.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                return ReadingLine(label: ns.substring(with: part.range),
                                   meaning: ns.substring(from: NSMaxRange(part.range)).trimmingCharacters(in: .whitespaces))
            }
            return ReadingLine(label: "", meaning: line)
        }
    }

    static let labelFont = NSFont.systemFont(ofSize: ReadingStyle.part, weight: .semibold)
    static func indent(_ lines: [ReadingLine]) -> CGFloat {
        let longest = lines.map { ($0.label as NSString).size(withAttributes: [.font: labelFont]).width }.max() ?? 0
        return max(38 * ReadingStyle.scale, ceil(longest) + 12)
    }
}
