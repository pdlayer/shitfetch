import Foundation
import SwiftUI
import WidgetKit

// MARK: - ANSI terminal renderer

private struct SGR {
    var fg: Color = Color(white: 0.92)
    var bold = false
    var dim = false
}

private func ansiColor(_ index: Int) -> Color {
    switch index {
    case 0: return Color(red: 0.12, green: 0.12, blue: 0.12)
    case 1: return Color(red: 0.80, green: 0.20, blue: 0.20)
    case 2: return Color(red: 0.20, green: 0.75, blue: 0.25)
    case 3: return Color(red: 0.90, green: 0.75, blue: 0.20)
    case 4: return Color(red: 0.25, green: 0.45, blue: 0.90)
    case 5: return Color(red: 0.80, green: 0.30, blue: 0.80)
    case 6: return Color(red: 0.20, green: 0.80, blue: 0.85)
    case 7: return Color(white: 0.85)
    case 8: return Color(white: 0.45)
    case 9: return Color(red: 0.95, green: 0.30, blue: 0.30)
    case 10: return Color(red: 0.30, green: 0.90, blue: 0.35)
    case 11: return Color(red: 1.0, green: 0.88, blue: 0.30)
    case 12: return Color(red: 0.40, green: 0.60, blue: 1.0)
    case 13: return Color(red: 0.95, green: 0.45, blue: 0.95)
    case 14: return Color(red: 0.35, green: 0.95, blue: 0.95)
    case 15: return Color(white: 1.0)
    default:
        if index >= 16 && index <= 231 {
            let i = index - 16
            let r = Double((i / 36) % 6) / 5.0
            let g = Double((i / 6) % 6) / 5.0
            let b = Double(i % 6) / 5.0
            return Color(red: r, green: g, blue: b)
        }
        if index >= 232 && index <= 255 {
            let v = Double(index - 232) / 23.0 * 0.85 + 0.08
            return Color(red: v, green: v, blue: v)
        }
        return Color(white: 0.92)
    }
}

private func applySGR(_ params: [Int], state: inout SGR) {
    if params.isEmpty {
        state = SGR()
        return
    }
    var i = 0
    while i < params.count {
        let p = params[i]
        switch p {
        case 0:
            state = SGR()
        case 1:
            state.bold = true
        case 2:
            state.dim = true
        case 22:
            state.bold = false
            state.dim = false
        case 30...37:
            state.fg = ansiColor(p - 30)
        case 39:
            state.fg = Color(white: 0.92)
        case 90...97:
            state.fg = ansiColor(p - 90 + 8)
        case 38:
            if i + 1 < params.count {
                if params[i + 1] == 5, i + 2 < params.count {
                    state.fg = ansiColor(params[i + 2])
                    i += 2
                } else if params[i + 1] == 2, i + 4 < params.count {
                    state.fg = Color(
                        red: Double(params[i + 2]) / 255.0,
                        green: Double(params[i + 3]) / 255.0,
                        blue: Double(params[i + 4]) / 255.0
                    )
                    i += 4
                } else {
                    i += 1
                }
            }
        case 48:
            if i + 1 < params.count {
                if params[i + 1] == 5 { i += 2 } else if params[i + 1] == 2 { i += 4 } else { i += 1 }
            }
        default:
            break
        }
        i += 1
    }
}

private func renderANSI(_ text: String, size: CGFloat) -> AttributedString {
    var result = AttributedString()
    var state = SGR()

    func appendRun(_ s: String, _ st: SGR) {
        guard !s.isEmpty else { return }
        var chunk = AttributedString(s)
        var color = st.fg
        if st.dim { color = color.opacity(0.55) }
        chunk.foregroundColor = color
        chunk.font = .system(
            size: size,
            weight: st.bold ? .bold : .regular,
            design: .monospaced
        )
        result.append(chunk)
    }

    let scalars = Array(text.unicodeScalars)
    var i = 0
    var pending = String.UnicodeScalarView()
    while i < scalars.count {
        let ch = scalars[i]
        if ch == "\u{1B}", i + 1 < scalars.count, scalars[i + 1] == "[" {
            appendRun(String(pending), state)
            pending = String.UnicodeScalarView()
            i += 2
            var params: [Int] = []
            var num = ""
            while i < scalars.count, !(scalars[i] >= "@" && scalars[i] <= "~") {
                if scalars[i] == ";" {
                    params.append(Int(num) ?? 0)
                    num = ""
                } else {
                    num.unicodeScalars.append(scalars[i])
                }
                i += 1
            }
            if !num.isEmpty { params.append(Int(num) ?? 0) }
            if params.isEmpty { params = [0] }
            let final = i < scalars.count ? scalars[i] : "m"
            if final == "m" { applySGR(params, state: &state) }
            if i < scalars.count { i += 1 }
        } else {
            pending.append(ch)
            i += 1
        }
    }
    appendRun(String(pending), state)
    return result
}

// MARK: - Data

private func realHomeDirectory() -> String {
    if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
        return String(cString: dir)
    }
    return NSHomeDirectory()
}

private func cacheURL(for family: WidgetFamily) -> URL {
    let name: String
    switch family {
    case .systemSmall: name = "status-small.txt"
    case .systemMedium: name = "status-medium.txt"
    default: name = "status.txt"
    }
    return URL(fileURLWithPath: realHomeDirectory())
        .appendingPathComponent("Library/Application Support/ShitfetchWidget/\(name)")
}

private func fontSize(for family: WidgetFamily) -> CGFloat {
    switch family {
    case .systemSmall: return 10.2
    case .systemMedium: return 9.1
    default: return 12.0
    }
}

private func missingText(for family: WidgetFamily) -> AttributedString {
    let size = fontSize(for: family)
    return renderANSI(
        "\u{1B}[1;32mshitfetch\u{1B}[0m\n\nNo data.\nRun:\n  widget/build.sh\nor:\n  update-cache.sh\n",
        size: size
    )
}

private func trimTrailingBlankLines(_ text: String) -> String {
    var lines = text.components(separatedBy: "\n")
    while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
        lines.removeLast()
    }
    return lines.joined(separator: "\n")
}

private func loadContent(for family: WidgetFamily) -> AttributedString {
    let url = cacheURL(for: family)
    if let raw = try? String(contentsOf: url, encoding: .utf8), !raw.isEmpty {
        let trimmed = trimTrailingBlankLines(raw)
        return renderANSI(trimmed, size: fontSize(for: family))
    }
    return missingText(for: family)
}

// MARK: - Timeline

struct ShitfetchEntry: TimelineEntry {
    let date: Date
    let content: AttributedString

    static let placeholder = ShitfetchEntry(
        date: Date(),
        content: renderANSI("shitfetch", size: 10)
    )
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ShitfetchEntry {
        ShitfetchEntry(date: Date(), content: loadContent(for: context.family))
    }

    func getSnapshot(in context: Context, completion: @escaping (ShitfetchEntry) -> Void) {
        completion(ShitfetchEntry(date: Date(), content: loadContent(for: context.family)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShitfetchEntry>) -> Void) {
        let entry = ShitfetchEntry(date: Date(), content: loadContent(for: context.family))
        let refresh = Calendar.current.date(byAdding: .minute, value: 5, to: Date())
            ?? Date().addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

// MARK: - View

struct ShitfetchWidgetView: View {
    let entry: ShitfetchEntry

    var body: some View {
        Text(entry.content)
            .multilineTextAlignment(.leading)
            .lineSpacing(0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(4)
            .containerBackground(for: .widget) {
                Color(red: 0.04, green: 0.04, blue: 0.05)
            }
    }
}

struct ShitfetchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ShitfetchWidget", provider: Provider()) { entry in
            ShitfetchWidgetView(entry: entry)
        }
        .configurationDisplayName("shitfetch")
        .description("shitfetch terminal output: ASCII logo and system summary.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct ShitfetchWidgetBundle: WidgetBundle {
    var body: some Widget {
        ShitfetchWidget()
    }
}
