import AppKit
import XCTest
@testable import TaskMenu

/// Markdown in task notes (#42): the line and inline parser, the editing
/// transforms behind the formatting buttons, the View-mode rendering and
/// list preview, and the editor's View / Edit switch.
@MainActor
final class MarkdownNotesTests: XCTestCase {
    // MARK: - Lines

    func testClassifiesEachKindOfLine() {
        let source = """
        # Agenda
        Plain text
        - item
          * nested
        3) third
        - [ ] open
        - [x] done
        > quoted
        ---

        ```
        let x = 1
        ```
        """
        let kinds = MarkdownNotesParser.lines(in: source).map(\.kind)
        XCTAssertEqual(kinds.count, 13)
        XCTAssertEqual(kinds[0], .heading(level: 1))
        XCTAssertEqual(kinds[1], .paragraph)
        XCTAssertEqual(kinds[2], .bullet)
        XCTAssertEqual(kinds[3], .bullet)
        XCTAssertEqual(kinds[4], .ordered(marker: "3)"))
        guard case .task(false, _) = kinds[5], case .task(true, _) = kinds[6] else {
            return XCTFail("checklist items not found: \(kinds[5]), \(kinds[6])")
        }
        XCTAssertEqual(kinds[7], .quote)
        XCTAssertEqual(kinds[8], .rule)
        XCTAssertEqual(kinds[9], .blank)
        XCTAssertEqual(kinds[10], .fence)
        XCTAssertEqual(kinds[11], .code, "lines inside a fence are code, not Markdown")
        XCTAssertEqual(kinds[12], .fence)
        XCTAssertEqual(MarkdownNotesParser.lines(in: source)[3].indentLevel, 1)
    }

    func testHeadingNeedsASpaceAndListMarkersInsideFencesStayCode() {
        let kinds = MarkdownNotesParser.lines(in: "#tag\n```\n- not a list\n```").map(\.kind)
        XCTAssertEqual(kinds, [.paragraph, .fence, .code, .fence])
    }

    func testChecklistBoxRangePointsAtTheBrackets() throws {
        let source = "Intro\n  - [x] Ship it"
        let line = try XCTUnwrap(MarkdownNotesParser.lines(in: source).last)
        guard case .task(let isChecked, let box) = line.kind else { return XCTFail("not a checklist item") }
        XCTAssertTrue(isChecked)
        XCTAssertEqual((source as NSString).substring(with: box), "[x]")
        XCTAssertEqual((source as NSString).substring(with: line.contentRange), "Ship it")
    }

    // MARK: - Inline

    private func spans(_ text: String) -> [MarkdownInlineSpan] {
        MarkdownNotesParser.inlineSpans(in: text as NSString, range: NSRange(location: 0, length: (text as NSString).length))
    }

    func testFindsInlineStyles() {
        let kinds = spans("**b** _i_ *i* ~~s~~ `c` [l](https://example.com)").map(\.kind)
        XCTAssertEqual(kinds, [.bold, .italic, .italic, .strikethrough, .code, .link(URL(string: "https://example.com")!)])
    }

    func testCodeSpansAreLiteral() {
        XCTAssertEqual(spans("`**not bold**`").map(\.kind), [.code])
    }

    func testSnakeCaseAndLoneStarsAreNotItalic() {
        XCTAssertTrue(spans("rename some_file_name and 2 * 3 * 4").isEmpty)
    }

    func testLinksOnlyOpenWebAndMailTargets() {
        XCTAssertTrue(spans("[run](javascript:alert(1)) [file](file:///etc/hosts)").isEmpty)
        XCTAssertEqual(spans("[site](www.example.com)").map(\.kind), [.link(URL(string: "https://www.example.com")!)])
        XCTAssertEqual(spans("<mailto:a@example.com>").map(\.kind), [.link(URL(string: "mailto:a@example.com")!)])
    }

    func testCodeInsideALinkAddressKeepsTheLinkAsText() {
        let line = "[a](https://x.com/`b`)"
        XCTAssertEqual(spans(line).map(\.kind), [.code])
        let rendered = MarkdownNotesRenderer.render(line, font: .systemFont(ofSize: 13), color: .labelColor)
        XCTAssertEqual(rendered.string, "[a](https://x.com/b)")
    }

    func testRangesAreUTF16AroundEmojiAndAccents() {
        let text = "🎉 **déjà vu**"
        let bold = spans(text).first
        XCTAssertEqual(bold?.kind, .bold)
        XCTAssertEqual(bold.map { (text as NSString).substring(with: $0.range) }, "**déjà vu**")
    }

    // MARK: - Rendering

    func testRenderHidesMarkersAndStylesText() throws {
        let rendered = MarkdownNotesRenderer.render(
            "# Agenda\n**Owner:** Sam, due _Friday_\nSpec: [launch doc](https://example.com/launch)",
            font: .systemFont(ofSize: 13),
            color: .labelColor
        )
        XCTAssertEqual(rendered.string, "Agenda\nOwner: Sam, due Friday\nSpec: launch doc")

        let ownerFont = try XCTUnwrap(rendered.attribute(.font, at: 8, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(ownerFont.fontDescriptor.symbolicTraits.contains(.bold))
        let fridayStart = (rendered.string as NSString).range(of: "Friday").location
        let fridayFont = try XCTUnwrap(rendered.attribute(.font, at: fridayStart, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(fridayFont.fontDescriptor.symbolicTraits.contains(.italic))
        let linkStart = (rendered.string as NSString).range(of: "launch doc").location
        XCTAssertEqual(rendered.attribute(.link, at: linkStart, effectiveRange: nil) as? URL, URL(string: "https://example.com/launch"))
    }

    func testRenderedChecklistBoxesLinkBackToTheirSource() throws {
        let source = "- [ ] Check build\n- [x] Draft notes"
        let rendered = MarkdownNotesRenderer.render(source, font: .systemFont(ofSize: 13), color: .labelColor)
        XCTAssertEqual(rendered.string, "\u{2610}\tCheck build\n\u{2611}\tDraft notes")

        let firstBox = try XCTUnwrap(rendered.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(MarkdownNotesRenderer.checkboxLocation(from: firstBox), 2)
        let secondStart = (rendered.string as NSString).range(of: "\u{2611}").location
        let secondBox = try XCTUnwrap(rendered.attribute(.link, at: secondStart, effectiveRange: nil))
        XCTAssertEqual(MarkdownNotesRenderer.checkboxLocation(from: secondBox), (source as NSString).range(of: "[x]").location)
        XCTAssertNotNil(
            rendered.attribute(.strikethroughStyle, at: secondStart + 2, effectiveRange: nil),
            "done items are struck through"
        )
    }

    func testBareLinksStayClickableInTheRenderedView() {
        let rendered = MarkdownNotesRenderer.render("See https://example.com/a", font: .systemFont(ofSize: 13), color: .labelColor)
        XCTAssertEqual(rendered.attribute(.link, at: 4, effectiveRange: nil) as? URL, URL(string: "https://example.com/a"))
    }

    func testCheckboxLocationIgnoresOtherLinks() {
        XCTAssertNil(MarkdownNotesRenderer.checkboxLocation(from: URL(string: "https://example.com")!))
        XCTAssertEqual(MarkdownNotesRenderer.checkboxLocation(from: "taskmenu-checkbox:12"), 12)
    }

    // MARK: - Preview

    func testPreviewDropsMarkersAndSumsUpChecklists() throws {
        let preview = try XCTUnwrap(MarkdownNotesRenderer.preview(
            "# Agenda\n**Owner:** Sam\n- [x] Draft\n- [ ] Check\n- [ ] Ask",
            font: .systemFont(ofSize: 11.5),
            color: .secondaryLabelColor
        ))
        XCTAssertEqual(preview.string, "Agenda \u{00B7} Owner: Sam \u{00B7} \u{2713} 1/3 done")
    }

    func testPreviewShowsChecklistProgressWhereTheChecklistStarts() throws {
        let preview = try XCTUnwrap(MarkdownNotesRenderer.preview(
            "# Agenda\n- [x] Draft\n- [ ] Check\nSpec: doc\n- [ ] Ask",
            font: .systemFont(ofSize: 11.5),
            color: .secondaryLabelColor
        ))
        XCTAssertEqual(preview.string, "Agenda \u{00B7} \u{2713} 1/3 done \u{00B7} Spec: doc")
    }

    func testPreviewOfPlainNotesMatchesTheCollapsedPreview() throws {
        let notes = "Photos\n\nForm   and\tID"
        let preview = try XCTUnwrap(MarkdownNotesRenderer.preview(notes, font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor))
        XCTAssertEqual(preview.string, "Photos Form and ID")
    }

    func testPreviewIsNilWhenNothingShows() {
        XCTAssertNil(MarkdownNotesRenderer.preview("---\n\n", font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor))
    }

    // MARK: - Editing transforms

    private func apply(_ edit: MarkdownTextEdit, to text: String) -> (String, String) {
        let result = edit.applied(to: text)
        return (result, (result as NSString).substring(with: edit.selection))
    }

    func testBoldWrapsAndUnwrapsTheSelection() {
        let wrapped = MarkdownEditing.toggleWrap("**", in: "make bold now", selection: NSRange(location: 5, length: 4))
        let (text, selected) = apply(wrapped, to: "make bold now")
        XCTAssertEqual(text, "make **bold** now")
        XCTAssertEqual(selected, "bold")

        let unwrapped = MarkdownEditing.toggleWrap("**", in: text, selection: wrapped.selection)
        XCTAssertEqual(apply(unwrapped, to: text).0, "make bold now")
    }

    func testWrapWithNothingSelectedPutsTheCursorInside() {
        let edit = MarkdownEditing.toggleWrap("_", in: "ab", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(edit.applied(to: "ab"), "a__b")
        XCTAssertEqual(edit.selection, NSRange(location: 2, length: 0))
    }

    func testLinkSelectsTheAddressPlaceholder() {
        let edit = MarkdownEditing.insertLink(in: "see doc", selection: NSRange(location: 4, length: 3))
        let (text, selected) = apply(edit, to: "see doc")
        XCTAssertEqual(text, "see [doc](https://)")
        XCTAssertEqual(selected, "https://")
    }

    func testChecklistButtonTogglesEveryTouchedLine() {
        let text = "Milk\nEggs\nBread"
        let edit = MarkdownEditing.toggleLinePrefix(.checklist, in: text, selection: NSRange(location: 0, length: 7))
        let on = edit.applied(to: text)
        XCTAssertEqual(on, "- [ ] Milk\n- [ ] Eggs\nBread")

        let off = MarkdownEditing.toggleLinePrefix(.checklist, in: on, selection: NSRange(location: 0, length: 12))
        XCTAssertEqual(off.applied(to: on), "Milk\nEggs\nBread")
    }

    func testLinePrefixReplacesAnotherListMarker() {
        let text = "- item"
        let edit = MarkdownEditing.toggleLinePrefix(.numbered, in: text, selection: NSRange(location: 3, length: 0))
        XCTAssertEqual(edit.applied(to: text), "1. item")
        XCTAssertEqual(edit.selection, NSRange(location: 4, length: 0), "the cursor stays on the same letter")
    }

    func testReturnContinuesListsAndEndsThemOnAnEmptyItem() throws {
        let text = "- [x] one"
        let next = try XCTUnwrap(MarkdownEditing.continueList(in: text, selection: NSRange(location: 9, length: 0)))
        let continued = next.applied(to: text)
        XCTAssertEqual(continued, "- [x] one\n- [ ] ")

        let end = try XCTUnwrap(MarkdownEditing.continueList(in: continued, selection: next.selection))
        XCTAssertEqual(end.applied(to: continued), "- [x] one\n")

        let numbered = "9. nine"
        let ten = try XCTUnwrap(MarkdownEditing.continueList(in: numbered, selection: NSRange(location: 7, length: 0)))
        XCTAssertEqual(ten.applied(to: numbered), "9. nine\n10. ")

        XCTAssertNil(MarkdownEditing.continueList(in: "plain", selection: NSRange(location: 5, length: 0)))
    }

    func testToggleCheckboxOnlyTouchesARealBox() {
        let text = "- [ ] a\nnot [ ] a box"
        XCTAssertEqual(MarkdownEditing.toggleCheckbox(in: text, boxLocation: 2), "- [x] a\nnot [ ] a box")
        XCTAssertNil(MarkdownEditing.toggleCheckbox(in: text, boxLocation: (text as NSString).range(of: "not [").location + 4))
    }

    // MARK: - Editor

    private func makeEditor(notes: String?, markdown: Bool = true) -> (AppState, TaskDetailAppKitViewController) {
        let suiteName = "dev.crazytan.TaskMenu.tests.markdownnotes.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)
        let state = AppState(api: FakeTasksAPI(), userDefaults: userDefaults)
        state.markdownNotesEnabled = markdown
        state.isSignedIn = true
        state.selectedListId = "list"
        let task = TaskItem(
            id: "t1", title: "Launch", notes: notes, status: .needsAction,
            due: nil, selfLink: nil, parent: nil, position: "1", updated: nil
        )
        state.tasks = [task]
        let controller = TaskDetailAppKitViewController(appState: state, task: task, onDismiss: {})
        _ = controller.view
        return (state, controller)
    }

    func testNotesOpenInViewWhenPresentAndEditWhenEmpty() {
        let (_, withNotes) = makeEditor(notes: "**Hi**")
        XCTAssertEqual(withNotes.notesMode, .view)
        XCTAssertEqual(withNotes.notesTextView.string, "Hi")
        XCTAssertFalse(withNotes.notesTextView.isEditable)
        XCTAssertEqual(withNotes.formatButtons?.isHidden, true)

        let (_, empty) = makeEditor(notes: nil)
        XCTAssertEqual(empty.notesMode, .edit)
        XCTAssertTrue(empty.notesTextView.isEditable)
        XCTAssertEqual(empty.formatButtons?.isHidden, false)
    }

    func testSwitchingToEditShowsTheRawText() {
        let (_, editor) = makeEditor(notes: "**Hi**")
        editor.setNotesMode(.edit, focus: false)
        XCTAssertEqual(editor.notesTextView.string, "**Hi**")
        XCTAssertTrue(editor.notesTextView.isEditable)
        XCTAssertEqual(editor.notesModeControl?.selectedSegment, 1)
    }

    func testWithoutMarkdownTheEditorIsUnchanged() {
        let (_, editor) = makeEditor(notes: "**Hi**", markdown: false)
        XCTAssertEqual(editor.notesMode, .edit)
        XCTAssertEqual(editor.notesTextView.string, "**Hi**")
        XCTAssertNil(editor.notesModeControl)
        XCTAssertNil(editor.formatButtons)
    }

    func testFormatButtonAppliesToTheEditText() {
        let (_, editor) = makeEditor(notes: "word")
        editor.setNotesMode(.edit, focus: false)
        editor.notesTextView.setSelectedRange(NSRange(location: 0, length: 4))
        editor.applyNotesFormat(.bold)
        XCTAssertEqual(editor.notesTextView.string, "**word**")
        XCTAssertEqual(editor.currentNotesText, "**word**")
    }

    func testClickingABoxInViewTicksItAndSaves() async {
        let (state, editor) = makeEditor(notes: "- [ ] Ship")
        editor.toggleChecklistItem(atBoxLocation: 2)
        XCTAssertEqual(editor.currentNotesText, "- [x] Ship")
        XCTAssertTrue(editor.notesTextView.string.hasPrefix("\u{2611}"))
        for _ in 0..<50 where state.tasks.first?.notes != "- [x] Ship" {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(state.tasks.first?.notes, "- [x] Ship")
    }

    /// The View / Edit switch sits right after Back's arrow and does not
    /// move when the formatting buttons appear in Edit.
    func testViewEditSwitchStaysInPlaceAcrossModes() throws {
        let (_, editor) = makeEditor(notes: "**Bold**")
        let window = NSWindow(contentViewController: editor)
        window.setContentSize(NSSize(width: 320, height: 480))
        window.layoutIfNeeded()
        let control = try XCTUnwrap(editor.notesModeControl)
        XCTAssertEqual(editor.notesMode, .view)
        let viewFrame = control.convert(control.bounds, to: nil)

        editor.setNotesMode(.edit, focus: false)
        window.layoutIfNeeded()
        let editFrame = control.convert(control.bounds, to: nil)
        XCTAssertEqual(editFrame.minX, viewFrame.minX, accuracy: 0.5)
        XCTAssertEqual(editFrame.width, viewFrame.width, accuracy: 0.5)
        XCTAssertEqual(window.contentLayoutRect.width, 320, accuracy: 0.5, "Edit still fits the popover")
        XCTAssertEqual(editor.backButton?.title, "")
        XCTAssertNotNil(editor.backButton?.toolTip, "the arrow names where it goes back to")
        window.orderOut(nil)
    }

    func testViewModeGrowsTheNotesBoxToFitAndEditKeepsIt() {
        let (_, short) = makeEditor(notes: "One line")
        XCTAssertEqual(short.notesHeightConstraint?.constant, 62)

        let long = (1...6).map { "- [ ] Item \($0)" }.joined(separator: "\n")
        let (_, editor) = makeEditor(notes: "# Agenda\n" + long)
        let grown = editor.notesHeightConstraint?.constant ?? 0
        XCTAssertGreaterThan(grown, 62)
        XCTAssertLessThanOrEqual(grown, 200)

        editor.setNotesMode(.edit, focus: false)
        XCTAssertEqual(editor.notesHeightConstraint?.constant, grown)
    }

    func testAWideHeaderShowsEveryFormatButtonAndTrimsTheAaMenu() throws {
        let (_, editor) = makeEditor(notes: "x")
        editor.setNotesMode(.edit, focus: false)
        let buttons = try XCTUnwrap(editor.formatButtons)
        let visible = { buttons.arrangedSubviews.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel() ?? ($0 as? NSButton)?.title } }

        editor.fitFormatButtons(toHeaderWidth: 320)
        XCTAssertFalse(editor.showsAllFormatButtons, "the 320 pt popover keeps the short set")
        XCTAssertEqual(visible().count, 4)

        editor.fitFormatButtons(toHeaderWidth: 600)
        XCTAssertTrue(editor.showsAllFormatButtons)
        XCTAssertEqual(visible().count, 8)
        XCTAssertEqual(editor.formatMenu().items.map(\.title), ["Numbered List", "Quote", "Strikethrough"])

        editor.fitFormatButtons(toHeaderWidth: 330)
        XCTAssertFalse(editor.showsAllFormatButtons)
        XCTAssertEqual(visible().count, 4)
        XCTAssertEqual(editor.formatMenu().items.count, 7)
    }

    func testAaMenuListsOnlyFormatsWithoutAButton() {
        let (_, editor) = makeEditor(notes: "x")
        XCTAssertEqual(
            editor.formatMenu().items.map(\.title),
            ["Heading", "Bullet List", "Numbered List", "Quote", "Link\u{2026}", "Code", "Strikethrough"]
        )
    }

    func testMarkdownSettingDefaultsOnAndPersists() {
        let suiteName = "dev.crazytan.TaskMenu.tests.markdownsetting.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let state = AppState(userDefaults: userDefaults)
        XCTAssertTrue(state.markdownNotesEnabled)
        state.markdownNotesEnabled = false
        XCTAssertFalse(AppState(userDefaults: userDefaults).markdownNotesEnabled)
    }
}
