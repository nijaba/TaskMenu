import SwiftUI

/// The saved views, then every account's lists, grouped by account.
struct ListsScreen: View {
    let state: AppState
    @Binding var selection: Selection?
    @Binding var showsSettings: Bool
    /// Off beside the task list on iPad, which has the same line.
    let showsStatus: Bool
    @State private var addsView = false
    @State private var addsList = false
    @State private var newListTitle = ""
    @State private var newListAccountID: String?

    var body: some View {
        List(selection: $selection) {
            if state.isDemoMode {
                Section {
                    Button(DemoPresentation.offlineTitle(isOffline: state.isDemoOffline)) {
                        let offline = !state.isDemoOffline
                        Task { await state.setDemoOffline(offline) }
                    }
                    Button("Exit the Demo") { state.exitDemoMode() }
                } footer: {
                    Text("You're looking at sample data. Nothing here is saved.")
                }
            }
            if !state.taskLists.isEmpty {
                Section {
                    ForEach(state.savedViews) { view in
                        row(view.name, icon: "square.stack", count: state.openTaskCount(of: view), tag: .view(view.id))
                    }
                    Button(SavedViewPresentation.newViewTitle, systemImage: "plus") { addsView = true }
                        .foregroundStyle(.tint)
                } header: {
                    Text(SavedViewPresentation.pickerHeader).textCase(nil)
                }
            }
            ForEach(ListSections.make(taskLists: state.taskLists, accounts: state.accounts)) { section in
                Section {
                    ForEach(section.lists) { list in
                        row(
                            list.title, icon: "list.bullet",
                            count: state.openTaskCount(ofListID: list.id), tag: .list(list.id)
                        )
                    }
                    if section.needsSignIn {
                        Button("Sign In Again…") {
                            Task { await state.reauthenticateAccount(section.id) }
                        }
                        .disabled(state.isAddingAccount)
                    }
                } header: {
                    header(section)
                }
            }
            if !state.taskLists.isEmpty { newListButton }
        }
        .holdsLayout(while: addsView || addsList)
        .sheet(isPresented: $addsView) {
            ViewEditor(state: state, view: nil) { selection = .view($0.id) }
        }
        .alert("New List", isPresented: $addsList) {
            TextField("Name", text: $newListTitle)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                Task { await state.createTaskList(title: newListTitle, accountID: newListAccountID) }
            }
        }
        .overlay {
            if state.taskLists.isEmpty {
                if state.isLoading {
                    ProgressView()
                } else if state.isOffline || state.errorMessage != nil {
                    CantLoadView(title: "Can't Load Your Lists") { await state.refreshEverything() }
                }
            }
        }
        .refreshable { await state.refreshEverything() }
        .compactTop()
        .navigationTitle("Lists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
        }
        .safeAreaInset(edge: .bottom) { if showsStatus { StatusFooter(state: state) } }
    }

    /// With several accounts it first asks which one gets the list.
    @ViewBuilder
    private var newListButton: some View {
        if state.hasMultipleAccounts {
            Menu {
                ForEach(state.accounts.filter { !$0.needsSignIn }) { account in
                    Button(account.displayName) { askForNewList(accountID: account.id) }
                }
            } label: {
                Label("New List…", systemImage: "plus")
            }
        } else {
            Button("New List…", systemImage: "plus") { askForNewList(accountID: nil) }
                .foregroundStyle(.tint)
        }
    }

    private func askForNewList(accountID: String?) {
        newListAccountID = accountID
        newListTitle = ""
        addsList = true
    }

    private func row(_ title: String, icon: String, count: Int?, tag: Selection) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(iconStyle(isSelected: selection == tag))
        }
            .badge(count ?? 0)
            .tag(tag)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(count.map { "\($0) open" } ?? "")
            .accessibilityAddTraits(.isButton)
    }

    /// Before iOS 26 the selected row is filled with the tint, on which a
    /// tinted icon would not show.
    private func iconStyle(isSelected: Bool) -> AnyShapeStyle {
        if #unavailable(iOS 26), isSelected { return AnyShapeStyle(.foreground) }
        return AnyShapeStyle(.tint)
    }

    @ViewBuilder
    private func header(_ section: ListSection) -> some View {
        if let title = section.title {
            HStack(spacing: 6) {
                if let iconName = section.iconName {
                    Image(systemName: iconName)
                        .foregroundStyle(section.colorHex.flatMap(Color.init(hex:)) ?? .secondary)
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .textCase(nil)
        }
    }
}

extension Color {
    /// `#RRGGBB`, the form accounts keep their color in.
    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
