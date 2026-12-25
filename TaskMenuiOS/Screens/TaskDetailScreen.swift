import SwiftUI

/// One task: title, notes, due date, deadline, list and subtasks. There is no Cancel:
/// changes are saved by Done, by leaving the screen and by leaving the app.
struct TaskDetailScreen: View {
    let state: AppState
    /// The list it was opened from.
    let pane: TaskListPane
    let task: TaskItem
    let listID: String
    @Binding var selectedTaskID: String?
    @Bindable var draft: TaskDraft
    /// Set where the open task can go below the list.
    var isBelow: Binding<Bool>?
    @State private var confirmsDeletion = false
    @State private var focusesNotes = false
    @FocusState private var isAddingSubtask: Bool

    private var editor: TaskEditor { draft.editor }

    var body: some View {
        ScrollViewReader { proxy in
            form
                // The field is not there to take the focus while it is out of sight.
                .onChange(of: focusesNotes) { _, focuses in if focuses { proxy.scrollTo("notes", anchor: .top) } }
        }
    }

    private var form: some View {
        @Bindable var editor = draft.editor
        return Form {
            Section {
                TextField("Title", text: $editor.title, axis: .vertical)
                    .font(.title2.bold())
                // The title is a field, where a tap places the cursor.
                ForEach(TaskLinks.addresses(in: editor.title)) { address in
                    Link(destination: address.url) {
                        Label(address.text, systemImage: address.url.scheme == "mailto" ? "envelope" : "safari")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .accessibilityLabel("Open \(address.text)")
                }
                if state.markdownNotesEnabled, !draft.editsNotes {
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
                    valueRow("Scheduled", editor.dueDate.map { DateFormatting.relativeString(from: $0) } ?? "None")
                }
                DueDateMenu(
                    name: "Deadline", date: $editor.deadline,
                    firstDate: TaskDetailDeadline.defaultDate(dueDate: editor.dueDate)
                ) {
                    valueRow("Deadline", editor.deadline.map { DateFormatting.relativeString(from: $0) } ?? "None")
                }
                if let parent { parentRow(parent) } else { listRow }
            }
            if task.parent == nil { subtasksSection }
            Section {
                Button("Delete Task", role: .destructive) { confirmsDeletion = true }
                    .deleteConfirmation(of: [task], isPresented: $confirmsDeletion) {
                        save()
                        selectedTaskID = nil
                        await state.deleteTask(task, in: pane)
                    }
            }
        }
        .compactTop()
        .navigationTitle("Task")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if state.markdownNotesEnabled { ToolbarItem(placement: .principal) { notesModePicker } }
            if let isBelow {
                ToolbarItem(placement: .topBarLeading) {
                    Button(
                        isBelow.wrappedValue ? "Move Beside List" : "Move Below List",
                        systemImage: isBelow.wrappedValue ? "rectangle.split.2x1" : "rectangle.split.1x2"
                    ) { withAnimation { isBelow.wrappedValue.toggle() } }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    save()
                    selectedTaskID = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if state.errorMessage != nil { StatusFooter(state: state) } }
        .onChange(of: task) { _, task in editor.follow(task) }
        // A field can still take over a correction as it goes away.
        .onDisappear { if draft.isClosed { save() } }
        .holdsLayout(while: confirmsDeletion)
    }

    private var notesModePicker: some View {
        Picker("Notes", selection: Binding(
            get: { draft.editsNotes },
            set: { edits in
                draft.editsNotes = edits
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
        draft.save(in: state)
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
        let destinations = state.moveDestinationLists(for: task, in: pane)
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
        Task { await state.moveTask(task, toList: list.id, from: pane) }
    }

    private var subtasksSection: some View {
        Section("Subtasks") {
            ForEach(subtasksWithCompletedLast(state.subtasks(of: task.id, inList: listID))) { subtask in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    TaskCheckbox(task: subtask, isSubtask: true) { Task { await state.toggleTask(subtask) } }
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
                TextField("Add subtask", text: $draft.newSubtask)
                    .focused($isAddingSubtask)
                    .submitLabel(.done)
                    .onSubmit(addSubtask)
            }
        }
    }

    private func addSubtask() {
        guard !draft.newSubtask.isEmpty else { return }
        editor.addSubtask(draft.newSubtask, in: state)
        draft.newSubtask = ""
        // Stays ready for the next one.
        isAddingSubtask = true
    }
}

extension View {
    /// The one question asked before tasks are deleted.
    func deleteConfirmation(
        of tasks: [TaskItem],
        isPresented: Binding<Bool>,
        delete: @escaping @MainActor () async -> Void
    ) -> some View {
        alert(
            tasks.count > 1 ? "Delete \(tasks.count) tasks?" : "Delete “\(tasks.first?.title ?? "")”?",
            isPresented: isPresented
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text(tasks.count > 1
                ? "These tasks and their subtasks will be deleted."
                : "The task and its subtasks will be deleted.")
        }
    }
}
