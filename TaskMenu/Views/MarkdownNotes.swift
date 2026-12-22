import AppKit

// The parser and editing transforms are in `Models/MarkdownParsing.swift`.

// MARK: - Rendering

/// Builds the styled, marker-free text that the notes View mode and the
/// list preview show.
@MainActor
enum MarkdownNotesRenderer {
    /// Checklist boxes in View mode are links with this scheme; the host
    /// toggles the box whose source offset follows the colon.
    static let checkboxURLScheme = "taskmenu-checkbox"

    static func checkboxURL(boxLocation: Int) -> URL? {
        URL(string: "\(checkboxURLScheme):\(boxLocation)")
    }

    /// The box offset a checkbox link points at, or nil for other links.
    static func checkboxLocation(from link: Any) -> Int? {
        let url = (link as? URL) ?? (link as? String).flatMap { URL(string: $0) }
        guard let url, url.scheme == checkboxURLScheme else { return nil }
        return Int(url.absoluteString.dropFirst(checkboxURLScheme.count + 1))
    }

    static func render(_ source: String, font: NSFont, color: NSColor) -> NSAttributedString {
        let text = source as NSString
        let output = NSMutableAttributedString()
        var previousWasBlank = true
        let listIndentStep: CGFloat = 16
        let markerWidth: CGFloat = 18

        for line in MarkdownNotesParser.lines(in: source) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = 2
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let lineOutput = NSMutableAttributedString()

            func listStyle(_ level: Int, markerWidth width: CGFloat = markerWidth) {
                let start = CGFloat(level) * listIndentStep
                paragraph.firstLineHeadIndent = start
                paragraph.headIndent = start + width
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: start + width)]
            }

            switch line.kind {
            case .fence:
                continue
            case .blank:
                // Runs of blank lines show as one.
                if previousWasBlank { continue }
                previousWasBlank = true
            case .code:
                let mono = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                lineOutput.append(NSAttributedString(
                    string: text.substring(with: line.range),
                    attributes: [
                        .font: mono,
                        .foregroundColor: color,
                        .backgroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.12)
                    ]
                ))
            case .rule:
                paragraph.lineBreakMode = .byClipping
                lineOutput.append(NSAttributedString(
                    string: String(repeating: "\u{2500}", count: 60),
                    attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
                ))
            case .heading(let level):
                let size = font.pointSize + CGFloat(max(0, 4 - level))
                attributes[.font] = NSFont.systemFont(ofSize: size, weight: .bold)
                lineOutput.append(inline(text, line.contentRange, attributes))
            case .bullet:
                listStyle(line.indentLevel)
                lineOutput.append(NSAttributedString(string: "\u{2022}\t", attributes: attributes))
                lineOutput.append(inline(text, line.contentRange, attributes))
            case .ordered(let marker):
                listStyle(line.indentLevel, markerWidth: markerWidth + 6)
                lineOutput.append(NSAttributedString(string: "\(marker)\t", attributes: attributes))
                lineOutput.append(inline(text, line.contentRange, attributes))
            case .task(let isChecked, let box):
                listStyle(line.indentLevel, markerWidth: markerWidth + 2)
                var boxAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: font.pointSize + 2),
                    .foregroundColor: isChecked ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
                ]
                if let url = checkboxURL(boxLocation: box.location) {
                    boxAttributes[.link] = url
                }
                lineOutput.append(NSAttributedString(string: isChecked ? "\u{2611}" : "\u{2610}", attributes: boxAttributes))
                lineOutput.append(NSAttributedString(string: "\t", attributes: attributes))
                if isChecked {
                    attributes[.foregroundColor] = NSColor.secondaryLabelColor
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                lineOutput.append(inline(text, line.contentRange, attributes))
            case .quote:
                paragraph.headIndent = 12
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
                lineOutput.append(NSAttributedString(
                    string: "\u{258E} ",
                    attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
                ))
                lineOutput.append(inline(text, line.contentRange, attributes))
            case .paragraph:
                lineOutput.append(inline(text, line.contentRange, attributes))
            }
            if line.kind != .blank { previousWasBlank = false }

            if output.length > 0 {
                output.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
            let start = output.length
            output.append(lineOutput)
            output.addAttribute(
                .paragraphStyle,
                value: paragraph,
                range: NSRange(location: start, length: output.length - start)
            )
        }
        styleBareLinks(in: output)
        return output
    }

    /// The content of one line with its inline styles applied and markers removed.
    static func inline(
        _ text: NSString,
        _ range: NSRange,
        _ attributes: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let output = NSMutableAttributedString(string: text.substring(with: range), attributes: attributes)
        let spans = MarkdownNotesParser.inlineSpans(in: text, range: range)
        func local(_ r: NSRange) -> NSRange { NSRange(location: r.location - range.location, length: r.length) }

        for span in spans {
            let spanRange = local(span.range)
            switch span.kind {
            case .bold:
                addTrait(.boldFontMask, to: output, in: spanRange)
            case .italic:
                addTrait(.italicFontMask, to: output, in: spanRange)
            case .strikethrough:
                output.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: spanRange)
            case .code:
                let size = (attributes[.font] as? NSFont)?.pointSize ?? 13
                output.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular),
                    .backgroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.12)
                ], range: spanRange)
            case .link(let url):
                output.addAttributes(linkAttributes(url), range: spanRange)
            }
        }
        // Delete markers from the end so earlier ranges stay valid.
        let markers = spans.flatMap(\.markerRanges).map(local).sorted { $0.location > $1.location }
        for marker in markers where marker.length > 0 {
            output.deleteCharacters(in: marker)
        }
        return output
    }

    private static func linkAttributes(_ url: URL) -> [NSAttributedString.Key: Any] {
        [
            .link: url,
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
    }

    private static func addTrait(_ trait: NSFontTraitMask, to string: NSMutableAttributedString, in range: NSRange) {
        string.enumerateAttribute(.font, in: range) { value, subrange, _ in
            guard let font = value as? NSFont else { return }
            let converted = NSFontManager.shared.convert(font, toHaveTrait: trait)
            string.addAttribute(.font, value: converted, range: subrange)
        }
    }

    /// Plain web and mail addresses stay clickable, as in the editor today.
    private static func styleBareLinks(in string: NSMutableAttributedString) {
        for link in taskTextLinks(in: string.string) {
            var alreadyLinked = false
            string.enumerateAttribute(.link, in: link.range) { value, _, stop in
                if value != nil {
                    alreadyLinked = true
                    stop.pointee = true
                }
            }
            guard !alreadyLinked else { continue }
            string.addAttributes(linkAttributes(link.url), range: link.range)
        }
    }

    /// The list row's one-line preview: markers removed, bold and italic
    /// kept, lines joined with " · ", and checklists summed up as "✓ 1/3 done" where the checklist starts.
    /// No links: the row label does not open them.
    static func preview(
        _ source: String,
        font: NSFont,
        color: NSColor,
        limit: Int = taskNotesPreviewCharacterLimit
    ) -> NSAttributedString? {
        let text = source as NSString
        let output = NSMutableAttributedString()
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let separator = NSAttributedString(string: " \u{00B7} ", attributes: attributes)

        // Plain text lines run together with spaces, as without Markdown;
        // a dot separates headings, list items, and quotes.
        var previousWasText = false
        var progressShown = false
        for line in MarkdownNotesParser.lines(in: source) {
            guard output.length < limit else { break }
            var lineAttributes = attributes
            var isText = false
            switch line.kind {
            case .task:
                // The checklist's progress goes where its first item is, so
                // it stays visible in a one-line row.
                guard !progressShown else { continue }
                progressShown = true
                let progress = MarkdownNotesParser.checklistProgress(in: source)
                if output.length > 0 { output.append(separator) }
                output.append(NSAttributedString(string: checklistProgressText(progress), attributes: attributes))
                previousWasText = false
                continue
            case .blank, .fence, .rule:
                continue
            case .heading:
                lineAttributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            case .paragraph, .code:
                isText = true
            case .bullet, .ordered, .quote:
                break
            }
            let rendered = NSMutableAttributedString(attributedString: inline(text, line.contentRange, lineAttributes))
            rendered.removeAttribute(.link, range: NSRange(location: 0, length: rendered.length))
            rendered.removeAttribute(.underlineStyle, range: NSRange(location: 0, length: rendered.length))
            rendered.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: rendered.length))
            rendered.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: rendered.length))
            collapseWhitespace(in: rendered)
            guard rendered.length > 0 else { continue }
            if output.length > 0 {
                output.append(isText && previousWasText
                    ? NSAttributedString(string: " ", attributes: attributes)
                    : separator)
            }
            output.append(rendered)
            previousWasText = isText
        }

        return output.length > 0 ? output : nil
    }

    /// "✓ 1/3 done". A check mark from the system font: "☑" made the whole
    /// preview line draw without the list's vibrancy, so it looked dimmer
    /// than other rows' previews in dark mode.
    static func checklistProgressText(_ progress: (done: Int, total: Int)) -> String {
        "\u{2713} \(progress.done)/\(progress.total) done"
    }

    private static func collapseWhitespace(in string: NSMutableAttributedString) {
        let ns = string.string as NSString
        var index = ns.length - 1
        var runEnd = -1
        while index >= -1 {
            let isSpace = index >= 0 && CharacterSet.whitespacesAndNewlines.contains(
                Unicode.Scalar(ns.character(at: index)) ?? "a"
            )
            if isSpace {
                if runEnd < 0 { runEnd = index }
            } else if runEnd >= 0 {
                let run = NSRange(location: index + 1, length: runEnd - index)
                let atEdge = run.location == 0 || NSMaxRange(run) == ns.length
                string.replaceCharacters(in: run, with: atEdge ? "" : " ")
                runEnd = -1
            }
            index -= 1
        }
    }
}
