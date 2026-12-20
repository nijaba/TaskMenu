import AppKit

// Markdown in task notes (#42). Display only: the notes string is never
// rewritten by rendering, so Google, search, and the saved cache keep the
// text exactly as typed. Ranges are UTF-16 (`NSString`) offsets throughout,
// ready for `NSAttributedString` and `NSTextView`.

private func markdownRegex(_ pattern: String) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
}

// Built once; `NSRegularExpression` is immutable and safe to share.
private let headingRegex = markdownRegex(#"^ {0,3}(#{1,6})[ \t]+(.*)$"#)
private let taskRegex = markdownRegex(#"^([ \t]*)([-*+])[ \t]+(\[[ xX]\])(?:[ \t]+(.*))?$"#)
private let bulletRegex = markdownRegex(#"^([ \t]*)([-*+])[ \t]+(.*)$"#)
private let orderedRegex = markdownRegex(#"^([ \t]*)(\d{1,9})([.)])[ \t]+(.*)$"#)
private let quoteRegex = markdownRegex(#"^ {0,3}>[ \t]?(.*)$"#)
private let ruleRegex = markdownRegex(#"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
private let fenceRegex = markdownRegex(#"^ {0,3}(```|~~~)"#)

private let codeSpanRegex = markdownRegex(#"`([^`\n]+)`"#)
private let linkRegex = markdownRegex(#"\[([^\]\n]+)\]\(([^)\s]+)\)"#)
private let autolinkRegex = markdownRegex(#"<((?:https?|mailto):[^>\s]+)>"#)
private let boldRegex = markdownRegex(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
private let strikeRegex = markdownRegex(#"~~(?=\S)(.+?)(?<=\S)~~"#)
private let starItalicRegex = markdownRegex(#"(?<![*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![*\w])"#)
private let underscoreItalicRegex = markdownRegex(#"(?<![_\w])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![_\w])"#)

private extension NSTextCheckingResult {
    /// The range of capture group `index`, or nil when the group did not take part.
    func group(_ index: Int) -> NSRange? {
        guard index < numberOfRanges else { return nil }
        let range = range(at: index)
        return range.location == NSNotFound ? nil : range
    }
}

/// One line of notes, classified by its block marker.
struct MarkdownLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case paragraph
        case blank
        case heading(level: Int)
        case bullet
        /// `marker` is the number and its delimiter as typed, such as `3.`.
        case ordered(marker: String)
        /// `boxRange` covers the `[ ]` or `[x]` in the source.
        case task(isChecked: Bool, boxRange: NSRange)
        case quote
        case rule
        /// A ``` or ~~~ fence line; not shown.
        case fence
        /// A line inside a fenced code block.
        case code
    }

    let kind: Kind
    /// The whole line, without its line break.
    let range: NSRange
    /// The text after the block marker (the whole line for paragraphs and code).
    let contentRange: NSRange
    /// List nesting level from leading whitespace (two spaces or one tab per level, at most 3).
    let indentLevel: Int
}

/// An inline style found inside a line's content.
struct MarkdownInlineSpan: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case bold
        case italic
        case strikethrough
        case code
        case link(URL)
    }

    let kind: Kind
    /// The span including its markers.
    let range: NSRange
    /// The marker characters, hidden in the rendered view.
    let markerRanges: [NSRange]
}

enum MarkdownNotesParser {
    static func lines(in source: String) -> [MarkdownLine] {
        let text = source as NSString
        var lines: [MarkdownLine] = []
        var isInFence = false
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: text.length),
            options: [.byLines, .substringNotRequired]
        ) { _, lineRange, _, _ in
            if matches(fenceRegex, text, lineRange) != nil {
                isInFence.toggle()
                lines.append(MarkdownLine(kind: .fence, range: lineRange, contentRange: lineRange, indentLevel: 0))
                return
            }
            if isInFence {
                lines.append(MarkdownLine(kind: .code, range: lineRange, contentRange: lineRange, indentLevel: 0))
                return
            }
            lines.append(classify(text, lineRange))
        }
        return lines
    }

    private static func matches(_ regex: NSRegularExpression?, _ text: NSString, _ range: NSRange) -> NSTextCheckingResult? {
        regex?.firstMatch(in: text as String, options: [], range: range)
    }

    private static func indentLevel(_ text: NSString, _ range: NSRange?) -> Int {
        guard let range, range.length > 0 else { return 0 }
        var width = 0
        for character in text.substring(with: range) {
            width += character == "\t" ? 2 : 1
        }
        return min(width / 2, 3)
    }

    private static func classify(_ text: NSString, _ lineRange: NSRange) -> MarkdownLine {
        let lineEnd = NSRange(location: NSMaxRange(lineRange), length: 0)
        func line(_ kind: MarkdownLine.Kind, _ content: NSRange?, indent: NSRange? = nil) -> MarkdownLine {
            MarkdownLine(kind: kind, range: lineRange, contentRange: content ?? lineEnd, indentLevel: indentLevel(text, indent))
        }

        if text.substring(with: lineRange).allSatisfy(\.isWhitespace) {
            return line(.blank, lineRange)
        }
        if let match = matches(headingRegex, text, lineRange), let hashes = match.group(1) {
            return line(.heading(level: hashes.length), match.group(2))
        }
        // A rule before lists: "- - -" and "***" are rules, not bullets.
        if matches(ruleRegex, text, lineRange) != nil {
            return line(.rule, lineEnd)
        }
        if let match = matches(taskRegex, text, lineRange), let box = match.group(3) {
            let isChecked = text.substring(with: box).lowercased() == "[x]"
            return line(.task(isChecked: isChecked, boxRange: box), match.group(4), indent: match.group(1))
        }
        if let match = matches(bulletRegex, text, lineRange) {
            return line(.bullet, match.group(3), indent: match.group(1))
        }
        if let match = matches(orderedRegex, text, lineRange),
           let number = match.group(2), let delimiter = match.group(3) {
            let marker = text.substring(with: number) + text.substring(with: delimiter)
            return line(.ordered(marker: marker), match.group(4), indent: match.group(1))
        }
        if let match = matches(quoteRegex, text, lineRange) {
            return line(.quote, match.group(1))
        }
        return line(.paragraph, lineRange)
    }

    /// Inline styles inside `range` of `text`. Code spans and link targets
    /// are literal: no other style starts or ends inside them.
    static func inlineSpans(in text: NSString, range: NSRange) -> [MarkdownInlineSpan] {
        guard range.length > 0 else { return [] }
        let string = text as String
        var spans: [MarkdownInlineSpan] = []
        var protected: [NSRange] = []

        func allMatches(_ regex: NSRegularExpression?) -> [NSTextCheckingResult] {
            regex?.matches(in: string, options: [], range: range) ?? []
        }
        func conflicts(_ candidate: NSRange) -> Bool {
            protected.contains { other in
                let overlap = NSIntersectionRange(candidate, other)
                guard overlap.length > 0 else { return false }
                // Wrapping a whole protected run (bold around code) is fine.
                return !(candidate.location <= other.location && NSMaxRange(candidate) >= NSMaxRange(other))
            }
        }

        for match in allMatches(codeSpanRegex) {
            let whole = match.range
            spans.append(MarkdownInlineSpan(
                kind: .code,
                range: whole,
                markerRanges: [
                    NSRange(location: whole.location, length: 1),
                    NSRange(location: NSMaxRange(whole) - 1, length: 1)
                ]
            ))
            protected.append(whole)
        }

        for match in allMatches(linkRegex) {
            let whole = match.range
            guard !conflicts(whole), let label = match.group(1), let target = match.group(2),
                  let url = markdownLinkURL(text.substring(with: target))
            else { continue }
            let tail = NSRange(location: NSMaxRange(label), length: NSMaxRange(whole) - NSMaxRange(label))
            let head = NSRange(location: whole.location, length: 1)
            spans.append(MarkdownInlineSpan(kind: .link(url), range: whole, markerRanges: [head, tail]))
            protected.append(contentsOf: [head, tail])
        }

        for match in allMatches(autolinkRegex) {
            let whole = match.range
            guard !conflicts(whole), let target = match.group(1),
                  let url = markdownLinkURL(text.substring(with: target))
            else { continue }
            spans.append(MarkdownInlineSpan(
                kind: .link(url),
                range: whole,
                markerRanges: [
                    NSRange(location: whole.location, length: 1),
                    NSRange(location: NSMaxRange(whole) - 1, length: 1)
                ]
            ))
            protected.append(whole)
        }

        func addWrapped(_ regex: NSRegularExpression?, kind: MarkdownInlineSpan.Kind) {
            for match in allMatches(regex) {
                let whole = match.range
                guard !conflicts(whole), let content = match.group(match.numberOfRanges - 1) else { continue }
                let open = NSRange(location: whole.location, length: content.location - whole.location)
                let close = NSRange(location: NSMaxRange(content), length: NSMaxRange(whole) - NSMaxRange(content))
                spans.append(MarkdownInlineSpan(kind: kind, range: whole, markerRanges: [open, close]))
                protected.append(contentsOf: [open, close])
            }
        }
        addWrapped(boldRegex, kind: .bold)
        addWrapped(strikeRegex, kind: .strikethrough)
        addWrapped(starItalicRegex, kind: .italic)
        addWrapped(underscoreItalicRegex, kind: .italic)

        return spans.sorted { $0.range.location < $1.range.location }
    }

    /// The URL a Markdown link may open: the same kinds as detected links
    /// (`http(s)`, `mailto`, and `www.` addresses), nothing else.
    static func markdownLinkURL(_ target: String) -> URL? {
        let lowered = target.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") || lowered.hasPrefix("mailto:") {
            return URL(string: target)
        }
        if lowered.hasPrefix("www.") {
            return URL(string: "https://" + target)
        }
        return nil
    }

    /// Checklist progress: checked and total items.
    static func checklistProgress(in source: String) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        for line in lines(in: source) {
            if case .task(let isChecked, _) = line.kind {
                total += 1
                if isChecked { done += 1 }
            }
        }
        return (done, total)
    }
}

// MARK: - Editing

/// One text change: replace `range` with `replacement`, then select `selection`.
struct MarkdownTextEdit: Equatable, Sendable {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    /// The text after the edit (for tests and callers without a text view).
    func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

enum MarkdownLinePrefix: Equatable, Sendable, CaseIterable {
    case heading
    case bullet
    case numbered
    case checklist
    case quote
}

/// Pure text transforms behind the formatting buttons and shortcuts.
enum MarkdownEditing {
    /// Bold (`**`), italic (`_`), strikethrough (`~~`), or code (`` ` ``):
    /// wraps the selection, or unwraps it when it already is wrapped. With
    /// nothing selected it inserts a marker pair and puts the cursor inside.
    static func toggleWrap(_ marker: String, in text: String, selection: NSRange) -> MarkdownTextEdit {
        let ns = text as NSString
        let markerLength = (marker as NSString).length
        let selected = ns.substring(with: selection)
        if selection.length == 0 {
            return MarkdownTextEdit(
                range: selection,
                replacement: marker + marker,
                selection: NSRange(location: selection.location + markerLength, length: 0)
            )
        }
        let before = NSRange(location: selection.location - markerLength, length: markerLength)
        let after = NSRange(location: NSMaxRange(selection), length: markerLength)
        if before.location >= 0, NSMaxRange(after) <= ns.length,
           ns.substring(with: before) == marker, ns.substring(with: after) == marker {
            return MarkdownTextEdit(
                range: NSRange(location: before.location, length: NSMaxRange(after) - before.location),
                replacement: selected,
                selection: NSRange(location: before.location, length: selection.length)
            )
        }
        if selection.length >= markerLength * 2, selected.hasPrefix(marker), selected.hasSuffix(marker) {
            let inner = (selected as NSString).substring(
                with: NSRange(location: markerLength, length: selection.length - markerLength * 2)
            )
            return MarkdownTextEdit(
                range: selection,
                replacement: inner,
                selection: NSRange(location: selection.location, length: (inner as NSString).length)
            )
        }
        return MarkdownTextEdit(
            range: selection,
            replacement: marker + selected + marker,
            selection: NSRange(location: selection.location + markerLength, length: selection.length)
        )
    }

    /// Wraps the selection as `[selection](https://)` and selects the
    /// address placeholder, so typing or pasting replaces it. A selection
    /// that is itself an address becomes the target instead.
    static func insertLink(in text: String, selection: NSRange) -> MarkdownTextEdit {
        let ns = text as NSString
        let selected = ns.substring(with: selection)
        if MarkdownNotesParser.markdownLinkURL(selected) != nil {
            let replacement = "[](\(selected))"
            return MarkdownTextEdit(
                range: selection,
                replacement: replacement,
                selection: NSRange(location: selection.location + 1, length: 0)
            )
        }
        let label = selected.isEmpty ? "link" : selected
        let labelLength = (label as NSString).length
        let placeholder = "https://"
        return MarkdownTextEdit(
            range: selection,
            replacement: "[\(label)](\(placeholder))",
            selection: NSRange(location: selection.location + labelLength + 3, length: (placeholder as NSString).length)
        )
    }

    /// The block marker at the start of `line`: its leading whitespace, the
    /// marker's kind, and the length of whitespace plus marker.
    static func existingPrefix(of line: String) -> (indent: String, kind: MarkdownLinePrefix?, length: Int, bullet: String) {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        func first(_ regex: NSRegularExpression?) -> NSTextCheckingResult? {
            regex?.firstMatch(in: line, options: [], range: full)
        }
        if let match = first(taskRegex), let box = match.group(3) {
            let indent = match.group(1).map { ns.substring(with: $0) } ?? ""
            let bullet = match.group(2).map { ns.substring(with: $0) } ?? "-"
            let contentStart = match.group(4)?.location ?? NSMaxRange(box)
            return (indent, .checklist, contentStart, bullet)
        }
        if let match = first(headingRegex), let content = match.group(2) {
            return ("", .heading, content.location, "-")
        }
        if let match = first(bulletRegex), let content = match.group(3), first(ruleRegex) == nil {
            let indent = match.group(1).map { ns.substring(with: $0) } ?? ""
            let bullet = match.group(2).map { ns.substring(with: $0) } ?? "-"
            return (indent, .bullet, content.location, bullet)
        }
        if let match = first(orderedRegex), let content = match.group(4) {
            let indent = match.group(1).map { ns.substring(with: $0) } ?? ""
            return (indent, .numbered, content.location, "-")
        }
        if let match = first(quoteRegex), let content = match.group(1) {
            return ("", .quote, content.location, "-")
        }
        return ("", nil, 0, "-")
    }

    private static func marker(for kind: MarkdownLinePrefix, number: Int) -> String {
        switch kind {
        case .heading: return "# "
        case .bullet: return "- "
        case .numbered: return "\(number). "
        case .checklist: return "- [ ] "
        case .quote: return "> "
        }
    }

    /// Turns every line the selection touches into `kind` (keeping list
    /// indentation), or back to plain text when all of them already are.
    static func toggleLinePrefix(_ kind: MarkdownLinePrefix, in text: String, selection: NSRange) -> MarkdownTextEdit {
        let ns = text as NSString
        var block = ns.lineRange(for: selection)
        // Keep the final line break out of the edit.
        let blockText = ns.substring(with: block)
        let endsWithBreak = blockText.hasSuffix("\n")
        if endsWithBreak { block.length -= 1 }
        let lines = ns.substring(with: block).components(separatedBy: "\n")
        let prefixes = lines.map(existingPrefix(of:))
        let removing = prefixes.allSatisfy { $0.kind == kind }

        var newLines: [String] = []
        var firstLineDelta = 0
        for (index, line) in lines.enumerated() {
            let prefix = prefixes[index]
            let body = (line as NSString).substring(from: prefix.length)
            let keepsIndent = kind != .heading && kind != .quote
            let newLine: String
            if removing {
                newLine = prefix.indent + body
            } else {
                newLine = (keepsIndent ? prefix.indent : "") + marker(for: kind, number: index + 1) + body
            }
            if index == 0 {
                firstLineDelta = (newLine as NSString).length - (line as NSString).length
            }
            newLines.append(newLine)
        }
        let replacement = newLines.joined(separator: "\n")
        let newSelection: NSRange
        if selection.length == 0 {
            newSelection = NSRange(location: max(block.location, selection.location + firstLineDelta), length: 0)
        } else {
            newSelection = NSRange(location: block.location, length: (replacement as NSString).length)
        }
        return MarkdownTextEdit(range: block, replacement: replacement, selection: newSelection)
    }

    /// Return inside a list, checklist, or quote: starts the next item, or
    /// ends the list when the current item is empty. Nil leaves Return alone.
    static func continueList(in text: String, selection: NSRange) -> MarkdownTextEdit? {
        guard selection.length == 0 else { return nil }
        let ns = text as NSString
        var lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let lineText = ns.substring(with: lineRange)
        if lineText.hasSuffix("\n") { lineRange.length -= 1 }
        let line = ns.substring(with: lineRange)
        let prefix = existingPrefix(of: line)
        guard let kind = prefix.kind, kind != .heading,
              selection.location >= lineRange.location + prefix.length
        else { return nil }

        let body = (line as NSString).substring(from: prefix.length)
        if body.trimmingCharacters(in: .whitespaces).isEmpty {
            // An empty item ends the list: drop its marker, no new line.
            return MarkdownTextEdit(
                range: lineRange,
                replacement: "",
                selection: NSRange(location: lineRange.location, length: 0)
            )
        }
        let next: String
        switch kind {
        case .checklist: next = "\(prefix.indent)\(prefix.bullet) [ ] "
        case .bullet: next = "\(prefix.indent)\(prefix.bullet) "
        case .numbered:
            let digits = line.drop(while: { $0 == " " || $0 == "\t" }).prefix(while: \.isNumber)
            let delimiter = line.drop(while: { $0 == " " || $0 == "\t" }).dropFirst(digits.count).first ?? "."
            next = "\(prefix.indent)\((Int(digits) ?? 0) + 1)\(delimiter) "
        case .quote: next = "> "
        case .heading: return nil
        }
        let insertion = "\n" + next
        return MarkdownTextEdit(
            range: selection,
            replacement: insertion,
            selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0)
        )
    }

    /// Flips the checklist box at `boxLocation` (`[ ]` ↔ `[x]`). Nil when no
    /// checklist item's box starts there.
    static func toggleCheckbox(in text: String, boxLocation: Int) -> String? {
        for line in MarkdownNotesParser.lines(in: text) {
            guard case .task(let isChecked, let box) = line.kind, box.location == boxLocation else { continue }
            return (text as NSString).replacingCharacters(in: box, with: isChecked ? "[ ]" : "[x]")
        }
        return nil
    }
}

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
