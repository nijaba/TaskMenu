import SwiftUI

/// The first screen: the four views as tiles, then every account's lists. On
/// iPad it is the sidebar.
struct HomeScreen: View {
    let state: AppState
    @Binding var selection: Selection?
    @Binding var showsSettings: Bool
    /// Beside the tasks, which have the banner and New Task themselves.
    let isSidebar: Bool
    /// Whether a row leads to another screen.
    let showsChevrons: Bool
    let addTask: () -> Void
    let open: (FoundTask) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var addsList = false
    @State private var newListTitle = ""
    @State private var newListAccountID: String?
    @State private var searchText = ""
    @State private var barShrink = BarShrink()

    private var isSearching: Bool { !searchText.allSatisfy(\.isWhitespace) }

    var body: some View {
        List(selection: $selection) {
            if isSearching { results } else { content }
        }
        .modifier(HomeListStyle(isSidebar: isSidebar))
        .contentMargins(.top, 8, for: .scrollContent)
        .listSectionSpacing(.compact)
        .nameAlert("New List", isPresented: $addsList, name: $newListTitle, action: "Create") {
            Task { await state.createTaskList(title: newListTitle, accountID: newListAccountID) }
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
        .shrinksBar($barShrink)
        .refreshable { await state.refreshEverything() }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        // The tiles say where you are; the title is for the back button.
        .navigationTitle("Lists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
        }
        .safeAreaInset(edge: .bottom) { if !state.taskLists.isEmpty { bottomBar } }
        // As the sidebar it stays put while a task is typed beside it.
        .ignoresSafeArea(.keyboard, edges: isSidebar && !isSearching ? .bottom : [])
    }

    // MARK: - Tiles and lists

    @ViewBuilder
    private var content: some View {
        if !isSidebar || state.taskLists.isEmpty, state.statusNote != nil {
            Section { StatusBanner(state: state).homeBlock() }
        }
        if state.isDemoMode {
            Section {
                Button("Exit the Demo") { state.exitDemoMode() }
            } footer: {
                Text("You're looking at sample data. Nothing here is saved.")
            }
        }
        if !state.taskLists.isEmpty {
            Section { tiles.homeBlock() }
        }
        // Demo mode saves nothing, so it has no saved views either.
        if !state.isDemoMode, !state.savedViews.isEmpty {
            Section {
                ForEach(state.savedViews) { view in
                    row(view.name, icon: "square.stack", count: state.openTaskCount(of: view), tag: .view(view.id))
                }
            } header: {
                Text(SavedViewPresentation.pickerHeader).textCase(nil)
            }
        }
        ForEach(ListSections.make(taskLists: state.taskLists, accounts: state.accounts)) { section in
            Section {
                ForEach(section.lists) { list in
                    row(
                        list.title, icon: state.settingsSync.isSettingsList(list.id) ? "gearshape" : "list.bullet",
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
    }

    @ViewBuilder
    private var tiles: some View {
        // Their numbers change with the day.
        let _ = state.shownDay
        if typeSize.isAccessibilitySize {
            // Two side by side would cut their names off.
            VStack(spacing: 12) {
                tile(.today)
                tile(.scheduled)
                tile(.all)
                tile(.completed)
            }
        } else {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    tile(.today)
                    tile(.scheduled)
                }
                GridRow {
                    tile(.all)
                    tile(.completed)
                }
            }
        }
    }

    private func tile(_ view: FixedView) -> some View {
        let isSelected = isSidebar && selection == .view(view.id)
        return Button { selection = .view(view.id) } label: {
            FixedViewTile(
                view: view,
                name: state.view(view).name,
                // How many were ever completed says nothing.
                count: view == .completed ? nil : state.openTaskCount(of: state.view(view)),
                isSelected: isSelected
            )
        }
        // Else a tap anywhere in the row presses all four.
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func row(_ title: String, icon: String, count: Int?, tag: Selection) -> some View {
        HStack(spacing: 8) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(iconStyle(isSelected: selection == tag))
            }
            Spacer(minLength: 0)
            if let count, count > 0 { Text(count, format: .number).foregroundStyle(.secondary) }
            if showsChevrons {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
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

    // MARK: - Search

    @ViewBuilder
    private var results: some View {
        let found = state.findTasks(searchText)
        if found.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        ForEach(found) { found in
            HStack(alignment: .firstTextBaseline, spacing: TaskRowMetrics.spacing) {
                TaskCheckbox(task: found.task) { Task { await state.toggleTask(found.task, listID: found.list.id) } }
                Button { open(found) } label: {
                    TaskRowText(
                        task: found.task, showsNotes: state.notesPreviewEnabled,
                        formatsNotes: state.markdownNotesEnabled, isPending: false, listTag: found.listTag,
                        tagAccount: found.tagAccount
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .selectionDisabled()
        }
    }

    // MARK: - Bottom

    @ViewBuilder
    private var bottomBar: some View {
        if isSidebar || !BarStyle.floats {
            strip
        } else if barShrink.isSmall, !isSearching {
            SmallBar { SmallBarButton(title: "New Task", symbol: "plus", showsTitle: true, action: addTask) }
        } else {
            HStack {
                NewTaskButton(action: addTask).padding(.horizontal, 14).frame(height: 48).frosted()
                Spacer()
                addListButton.padding(.horizontal, 18).frame(height: 48).frosted()
            }
            .padding(.horizontal, 20)
            .transition(.opacity)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private var strip: some View {
        HStack {
            if !isSidebar { NewTaskButton(action: addTask) }
            if !isSidebar { Spacer() }
            addListButton
            if isSidebar { Spacer() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    /// With several accounts it first asks which one gets the list.
    @ViewBuilder
    private var addListButton: some View {
        if state.hasMultipleAccounts {
            Menu("Add List") {
                ForEach(state.accounts.filter { !$0.needsSignIn }) { account in
                    Button { askForNewList(accountID: account.id) } label: { AccountLabel(account: account) }
                }
            }
        } else {
            Button("Add List") { askForNewList(accountID: nil) }
        }
    }

    private func askForNewList(accountID: String?) {
        newListAccountID = accountID
        newListTitle = ""
        addsList = true
    }
}

/// "+ New Task" at the bottom of the screens.
struct NewTaskButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").font(.title2)
                Text("New Task").fontWeight(.semibold)
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct FixedViewTile: View {
    let view: FixedView
    let name: String
    let count: Int?
    let isSelected: Bool
    @ScaledMetric(relativeTo: .title2) private var circle: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Image(systemName: view.symbolName)
                    .font(.system(size: circle / 2, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: circle, height: circle)
                    .background(isSelected ? Color.white.opacity(0.3) : view.color, in: .circle)
                Spacer(minLength: 0)
                if let count {
                    Text(count, format: .number)
                        .font(.title2.bold())
                        .foregroundStyle(isSelected ? .white : .primary)
                        .contentTransition(.numericText())
                }
            }
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? .white : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(12)
        .background(isSelected ? view.color : Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(count.map { "\($0) open" } ?? "")
    }
}

private struct HomeListStyle: ViewModifier {
    let isSidebar: Bool

    func body(content: Content) -> some View {
        if isSidebar { content.listStyle(.sidebar) } else { content.listStyle(.insetGrouped) }
    }
}

private extension View {
    /// A row of the home list that brings its own background.
    func homeBlock() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()
    }
}
