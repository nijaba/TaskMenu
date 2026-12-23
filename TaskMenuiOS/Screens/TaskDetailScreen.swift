import SwiftUI

/// One task: title, notes, due date, list and subtasks. There is no Cancel:
/// changes are saved by Done, by leaving the screen and by leaving the app.
struct TaskDetailScreen: View {
    let state: AppState
    let task: TaskItem
    let listID: String
    let openTask: OpenTask
    @Binding var selectedTaskID: String?
    @State private var editor: TaskEditor
    @State private var newSubtask = ""
    @State private var confirmsDeletion = false
    /// The notes as typed instead of formatted.
    @State private var editsNotes: Bool
    @State private var focusesNotes = false
    @FocusState private var isAddingSubtask: Bool
    @Environment(\.scenePhase) private var scenePhase

    init(state: AppState, task: TaskItem, listID: String, openTask: OpenTask, selectedTaskID: Binding<String?>) {
        self.state = state
        self.openTask = openTask
        self.task = task
        self.listID = listID
        _selectedTaskID = selectedTaskID
        let editor = TaskEditor(task: task, listID: listID)
        _editor = State(initialValue: editor)
        // As on the Mac: notes open formatted, a task without any ready to type.
        _editsNotes = State(initialValue: !editor.hasNotes)
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                // The field is not there to take the focus while it is out of sight.
                .onChange(of: focusesNotes) { _, focuses in if focuses { proxy.scrollTo("notes", anchor: .top) } }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField("Title", text: $editor.title, axis: .vertical)
                    .font(.title2.bold())
                if state.markdownNotesEnabled, !editsNotes {
                    MarkdownNotesView(notes: editor.notes) { location in
                        editor.toggleCheckbox(at: location, in: state)
                    }
                    .id("notes")
                } else {
                    NotesField(
                        text: $editor.notes,
                        formatsMarkdown: state.markdownNotesEnabled,
                        takesFocus: $focusesNotes
                    )
                    .id("notes")
                }
            }
            Section {
                DueDateMenu(date: $editor.dueDate) {
                    valueRow("Due date", editor.dueDate.map { DateFormatting.relativeString(from: $0) } ?? "None")
                }
                if let parent { parentRow(parent) } else { listRow }
            }
            if task.parent == nil { subtasksSection }
            Section {
                Button("Delete Task", role: .destructive) { confirmsDeletion = true }
                    .deleteConfirmation(of: task, isPresented: $confirmsDeletion) {
                        save()
                        selectedTaskID = nil
                        await state.deleteTask(task)
                    }
            }
        }
        .navigationTitle("Task")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if state.markdownNotesEnabled { ToolbarItem(placement: .principal) { notesModePicker } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    save()
                    selectedTaskID = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if state.errorMessage != nil { StatusFooter(state: state) } }
        .onChange(of: task) { _, task in editor.follow(task) }
        .onChange(of: scenePhase) { _, phase in if phase != .active { save() } }
        .onAppear { openTask.save = save }
        .onDisappear(perform: save)
    }

    private var notesModePicker: some View {
        Picker("Notes", selection: Binding(
            get: { editsNotes },
            set: { edits in
                editsNotes = edits
                focusesNotes = edits
            }
        )) {
            Text("View").tag(false)
            Text("Edit").tag(true)
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private func save() {
        editor.save(in: state)
        editor.addSubtask(newSubtask, in: state)
        newSubtask = ""
    }

    private func valueRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(value)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
            }
        } label: {
            Text(title).foregroundStyle(Color.primary)
        }
    }

    private var parent: TaskItem? {
        task.parent.flatMap { id in state.tasks(in: listID).first { $0.id == id } }
    }

    private func parentRow(_ parent: TaskItem) -> some View {
        Button { selectedTaskID = parent.id } label: {
            LabeledContent {
                Text(parent.title).lineLimit(1)
            } label: {
                Text("Subtask of").foregroundStyle(Color.primary)
            }
        }
    }

    @ViewBuilder
    private var listRow: some View {
        let title = state.taskLists.first { $0.id == listID }
            .map { state.title(of: $0, namesAccount: state.hasMultipleAccounts) } ?? ""
        let destinations = state.moveDestinationLists(for: task, in: state.primaryPane)
        if destinations.isEmpty {
            LabeledContent("List", value: title)
        } else {
            Menu {
                ForEach(destinations) { list in
                    Button(list.title) { move(to: list) }
                }
            } label: {
                valueRow("List", title)
            }
        }
    }

    private func move(to list: TaskList) {
        // The move takes the task as it is, so what was typed goes first.
        save()
        selectedTaskID = nil
        Task { await state.moveTask(task, toList: list.id) }
    }

    private var subtasksSection: some View {
        Section("Subtasks") {
            ForEach(subtasksWithCompletedLast(state.subtasks(of: task.id, inList: listID))) { subtask in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    TaskCheckbox(state: state, task: subtask)
                    Button { selectedTaskID = subtask.id } label: {
                        TaskRowText(task: subtask, showsNotes: false, isPending: state.isPending(taskID: subtask.id))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "plus").foregroundStyle(.tint).accessibilityHidden(true)
                TextField("Add subtask", text: $newSubtask)
                    .focused($isAddingSubtask)
                    .submitLabel(.done)
                    .onSubmit(addSubtask)
            }
        }
    }

    private func addSubtask() {
        guard !newSubtask.isEmpty else { return }
        editor.addSubtask(newSubtask, in: state)
        newSubtask = ""
        // Stays ready for the next one.
        isAddingSubtask = true
    }
}

extension View {
    /// The one question asked before a task is deleted.
    func deleteConfirmation(
        of task: TaskItem?,
        isPresented: Binding<Bool>,
        delete: @escaping @MainActor () async -> Void
    ) -> some View {
        confirmationDialog("Delete “\(task?.title ?? "")”?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("The task and its subtasks will be deleted.")
        }
    }
}
