import SwiftUI

/// Makes a saved view, or changes one.
struct ViewEditor: View {
    let state: AppState
    private let viewID: UUID?
    @State private var original: SavedViewDraft
    private let onSave: (SavedView) -> Void
    @State private var draft: SavedViewDraft
    @FocusState private var isNameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    /// `view` nil makes a new one. `onSave` gets the view once it is saved.
    init(state: AppState, view: SavedView?, onSave: @escaping (SavedView) -> Void) {
        self.state = state
        viewID = view?.id
        let original = SavedViewDraft(
            view: view, taskLists: state.taskLists, knownAccountIDs: Set(state.accounts.map(\.id)),
            isShared: state.settingsSync.isOn
        )
        self.onSave = onSave
        _original = State(initialValue: original)
        _draft = State(initialValue: original)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("View name", text: $draft.name)
                    .focused($isNameFocused)
                    .submitLabel(.done)
                lists
                Section {
                    if draft.chosenLists.count > 1 { defaultListPicker }
                    Picker("Sort by", selection: $draft.sort) {
                        ForEach(SavedViewSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Reverse order", isOn: $draft.isSortReversed)
                    Toggle("Show completed tasks", isOn: $draft.showsCompleted)
                    TextField("Only tasks containing…", text: $draft.searchText)
                        .submitLabel(.done)
                }
            }
            .compactTop()
            .navigationTitle(viewID == nil ? "New View" : "Edit View")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!draft.canSave)
                }
            }
        }
        // A stray swipe must not lose the changes.
        .interactiveDismissDisabled(draft != original)
        .onAppear { if viewID == nil { isNameFocused = true } }
    }

    // MARK: - Lists

    private var lists: some View {
        Section {
            // One account needs no row of its own.
            let showsAccounts = draft.accountIDs.count > 1
            ForEach(draft.accountIDs, id: \.self) { accountID in
                if showsAccounts { accountRow(accountID) }
                ForEach(draft.lists(of: accountID)) { list in
                    let isOn = draft.includes(list.id)
                    CheckRow(title: list.title, check: isOn ? .on : .off) {
                        draft.setList(list.id, included: !isOn)
                    }
                    .padding(.leading, showsAccounts ? 30 : 0)
                }
            }
        } header: {
            Text("Lists")
        } footer: {
            Text(draft.accountIDs.count > 1
                ? "A fully ticked account also brings in lists you create later."
                : "With every list ticked, lists you create later join too.")
        }
    }

    private func accountRow(_ accountID: String?) -> some View {
        let account = state.accounts.first { $0.id == accountID }
        let check = draft.check(of: accountID)
        return CheckRow(title: account?.displayName ?? "Google Account", account: account, check: check) {
            // A partly ticked account becomes fully ticked.
            draft.setAccount(accountID, included: check != .on)
        }
    }

    private var defaultListPicker: some View {
        let chosen = draft.chosenLists
        let spansAccounts = Set(chosen.map(\.accountID)).count > 1
        return Picker("Add new tasks to", selection: Binding {
            draft.resolvedDefaultListID
        } set: {
            draft.defaultListID = $0
        }) {
            ForEach(chosen) { Text(state.title(of: $0, namesAccount: spansAccounts)).tag(Optional($0.id)) }
        }
    }

    private func save() {
        draft.searchText = draft.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let view = draft.makeView(id: viewID ?? UUID())
        state.saveView(view)
        dismiss()
        onSave(view)
    }
}

/// One list or account to tick.
private struct CheckRow: View {
    let title: String
    var account: AccountSummary?
    let check: SavedViewDraft.Check
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .imageScale(.large)
                    .foregroundStyle(check == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                if let account { AccountIconImage(account: account) }
                Text(title)
                    .fontWeight(account == nil ? .regular : .semibold)
                    .foregroundStyle(Color.primary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits([.isButton, .isToggle])
    }

    private var symbol: String {
        switch check {
        case .on: "checkmark.square.fill"
        case .off: "square"
        case .mixed: "minus.square.fill"
        }
    }

    private var value: String {
        switch check {
        case .on: "On"
        case .off: "Off"
        case .mixed: "Partly on"
        }
    }
}
