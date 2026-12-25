import SwiftUI

/// Adds a task, to the list on screen unless another one is picked.
struct NewTaskSheet: View {
    let state: AppState
    let pane: TaskListPane
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var dueDate: Date?
    @State private var listID: String?
    @State private var isAdding = false
    @State private var error: String?
    @FocusState private var isTitleFocused: Bool

    init(state: AppState, pane: TaskListPane) {
        self.state = state
        self.pane = pane
        _listID = State(initialValue: Self.defaultListID(in: state, pane: pane))
    }

    private static func defaultListID(in state: AppState, pane: TaskListPane) -> String? {
        pane.selectedListId ?? state.addTarget(in: pane, selectedTaskIDs: [])?.id
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Title", text: $title, axis: .vertical)
                        .font(.title3.bold())
                        .focused($isTitleFocused)
                        .submitLabel(.done)
                        // A vertical field takes Return as text.
                        .onChange(of: title) { _, text in
                            guard text.contains("\n") else { return }
                            title = text.replacingOccurrences(of: "\n", with: "")
                            add()
                        }
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(3...)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 20)
            }
            .safeAreaInset(edge: .bottom) { choices }
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(trimmedTitle.isEmpty || listID == nil || isAdding)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // A stray swipe must not lose what was typed.
        .interactiveDismissDisabled(!trimmedTitle.isEmpty || !notes.isEmpty)
        .onAppear { isTitleFocused = true }
        // The picked list got its real ID from Google, or is gone.
        .onChange(of: state.taskLists) { _, lists in
            guard let id = listID, !lists.contains(where: { $0.id == id }) else { return }
            listID = state.syncedListIDs[id] ?? Self.defaultListID(in: state, pane: pane)
        }
    }

    private var choices: some View {
        ScrollView(.horizontal) {
            HStack {
                Menu {
                    ForEach(ListSections.make(taskLists: state.listsForNewTask(in: pane), accounts: state.accounts)) { section in
                        Picker(section.title ?? "List", selection: $listID) {
                            ForEach(section.lists) { Text($0.title).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                    }
                } label: {
                    Label(state.taskLists.first { $0.id == listID }?.title ?? "List", systemImage: "list.bullet")
                }
                .accessibilityLabel("List")
                .accessibilityValue(state.taskLists.first { $0.id == listID }?.title ?? "")
                DueDateMenu(date: $dueDate) {
                    Label(dueDate.map { DateFormatting.relativeString(from: $0) } ?? "Scheduled", systemImage: "calendar")
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
    }

    private func add() {
        guard !trimmedTitle.isEmpty, let listID, !isAdding else { return }
        isAdding = true
        error = nil
        Task {
            state.errorMessage = nil
            let task = await state.addTask(
                title: trimmedTitle,
                notes: notes.isEmpty ? nil : notes,
                due: dueDate.map { DateFormatting.formatGoogleTaskDueDate($0) },
                toList: listID
            )
            isAdding = false
            if task != nil {
                dismiss()
            } else {
                error = state.errorMessage ?? "The task could not be added. Try again."
            }
        }
    }
}
