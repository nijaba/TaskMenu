import Adwaita
import Foundation

/// Titles and notes as Pango markup: links, and the Markdown of notes. Only
/// display: the text stays as typed.
enum NotesMarkup {
    /// One line of the formatted notes, or a whole code block.
    struct Block: Equatable {
        let kind: MarkdownLine.Kind
        let indentLevel: Int
        var markup: String
    }

    private struct Style: OptionSet {
        let rawValue: Int
        static let bold = Style(rawValue: 1)
        static let italic = Style(rawValue: 2)
        static let strikethrough = Style(rawValue: 4)
        static let code = Style(rawValue: 8)
    }

    private static let styleKey = NSAttributedString.Key("taskmenu.style")
    private static let linkKey = NSAttributedString.Key("taskmenu.link")
    /// The app that opens a link, for an app link.
    private static let appKey = NSAttributedString.Key("taskmenu.app")

    /// `text` as typed, its web, email and app addresses as links.
    static func linked(_ text: String, appResolver: TaskAppLinkResolver = .desktop) -> String {
        let output = NSMutableAttributedString(string: text)
        linkAddresses(in: output, appResolver: appResolver)
        return markup(of: output)
    }

    /// The notes in the order they show: no fence lines, and one blank line
    /// where there are several.
    static func blocks(in source: String) -> [Block] {
        let text = source as NSString
        var blocks: [Block] = []
        var continuesCode = false
        for line in MarkdownNotesParser.lines(in: source) {
            switch line.kind {
            case .fence:
                continuesCode = false
                continue
            case .blank where blocks.last?.kind ?? .blank == .blank:
                continue
            case .code:
                let code = PangoMarkup.escape(text.substring(with: line.range).trimmingCharacters(in: .newlines))
                if continuesCode, let last = blocks.indices.last {
                    blocks[last].markup += "\n" + code
                } else {
                    blocks.append(Block(kind: .code, indentLevel: 0, markup: code))
                }
                continuesCode = true
            default:
                continuesCode = false
                blocks.append(Block(
                    kind: line.kind,
                    indentLevel: line.indentLevel,
                    markup: markup(of: inline(text, line.contentRange))
                ))
            }
        }
        while blocks.last?.kind == .blank { blocks.removeLast() }
        return blocks
    }

    /// The preview under a task's title, by the same rules as on the Mac.
    static func preview(of source: String) -> String? {
        markdownNotesPreview(source) { text, range, isHeading in
            let line = inline(text, range)
            let whole = NSRange(location: 0, length: line.length)
            line.removeAttribute(linkKey, range: whole)
            if isHeading { add(.bold, to: line, in: whole) }
            return line
        }
        .map(markup)
    }

    /// The content of one line with its styles and links, without the markers.
    private static func inline(_ text: NSString, _ range: NSRange) -> NSMutableAttributedString {
        let output = NSMutableAttributedString(string: text.substring(with: range))
        func local(_ other: NSRange) -> NSRange { NSRange(location: other.location - range.location, length: other.length) }

        let spans = MarkdownNotesParser.inlineSpans(in: text, range: range)
        for span in spans {
            switch span.kind {
            case .bold: add(.bold, to: output, in: local(span.range))
            case .italic: add(.italic, to: output, in: local(span.range))
            case .strikethrough: add(.strikethrough, to: output, in: local(span.range))
            case .code: add(.code, to: output, in: local(span.range))
            case .link(let url): output.addAttribute(linkKey, value: url.absoluteString, range: local(span.range))
            }
        }
        // From the end, so the earlier ranges stay valid.
        for marker in spans.flatMap(\.markerRanges).map(local).sorted(by: { $0.location > $1.location }) {
            output.deleteCharacters(in: marker)
        }
        linkAddresses(in: output)
        return output
    }

    /// Addresses typed as they are, outside links that are there already.
    private static func linkAddresses(
        in output: NSMutableAttributedString, appResolver: TaskAppLinkResolver = .desktop
    ) {
        for link in taskTextLinks(in: output.string, appResolver: appResolver) {
            var isLinked = false
            output.enumerateAttribute(linkKey, in: link.range, options: []) { value, _, _ in
                if value != nil { isLinked = true }
            }
            guard !isLinked else { continue }
            output.addAttribute(linkKey, value: link.url.absoluteString, range: link.range)
            if let app = link.appName { output.addAttribute(appKey, value: app, range: link.range) }
        }
    }

    private static func add(_ style: Style, to string: NSMutableAttributedString, in range: NSRange) {
        var runs: [(NSRange, Style)] = []
        string.enumerateAttribute(styleKey, in: range, options: []) { value, subrange, _ in
            runs.append((subrange, Style(rawValue: value as? Int ?? 0)))
        }
        for (subrange, current) in runs {
            string.addAttribute(styleKey, value: current.union(style).rawValue, range: subrange)
        }
    }

    private static func markup(of string: NSAttributedString) -> String {
        let text = string.string as NSString
        var output = ""
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: []) { attributes, range, _ in
            var run = PangoMarkup.escape(text.substring(with: range))
            let style = Style(rawValue: attributes[styleKey] as? Int ?? 0)
            if style.contains(.code) { run = "<tt>\(run)</tt>" }
            if style.contains(.strikethrough) { run = "<s>\(run)</s>" }
            if style.contains(.italic) { run = "<i>\(run)</i>" }
            if style.contains(.bold) { run = "<b>\(run)</b>" }
            if let link = attributes[linkKey] as? String {
                // The label shows a link's title on hover, itself read as markup.
                let title = (attributes[appKey] as? String).map {
                    " title=\"\(PangoMarkup.escape("Open in \(PangoMarkup.escape($0))"))\""
                }
                run = "<a href=\"\(PangoMarkup.escape(link))\"\(title ?? "")>\(run)</a>"
            }
            output += run
        }
        return output
    }
}
