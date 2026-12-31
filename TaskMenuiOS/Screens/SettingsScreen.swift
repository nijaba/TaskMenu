import SwiftUI
import UserNotifications

struct SettingsScreen: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmsSignOut = false
    @State private var notificationsAreOff = false
    @AppStorage(BackgroundRefresh.isOnKey) private var refreshesInBackground = true
    @State private var importsSettings = false
    @State private var transferStatus: String?
    @State private var accountOfListToDelete: String?

    var body: some View {
        NavigationStack {
            Form {
                if state.isDemoMode {
                    Section("Accounts") {
                        Button("Exit the Demo") {
                            dismiss()
                            state.exitDemoMode()
                        }
                    }
                } else {
                    accountsSection
                }
                if !state.taskLists.isEmpty { newTasksSection }
                tasksSection
                if !state.isDemoMode {
                    refreshSection
                    if !state.settingsSyncAccounts.isEmpty || state.settingsSync.isOn { syncSection }
                    transferSection
                }
                Section {
                    if !state.isDemoMode {
                        Button(state.hasMultipleAccounts ? "Sign Out of All Accounts" : "Sign Out", role: .destructive) {
                            confirmsSignOut = true
                        }
                        .confirmationDialog(
                            unsynced?.messageText ?? "Sign out of TaskMenu?",
                            isPresented: $confirmsSignOut,
                            titleVisibility: .visible
                        ) {
                            if let syncFirst = unsynced?.syncFirstTitle {
                                Button(syncFirst) {
                                    dismiss()
                                    Task { await state.signOutAfterSync() }
                                }
                            }
                            Button(unsynced?.discardTitle ?? "Sign Out", role: .destructive) {
                                dismiss()
                                // An old error would show on the sign-in screen.
                                state.errorMessage = nil
                                state.signOut()
                            }
                        } message: {
                            Text(unsynced?.informativeText ?? "Your tasks stay in Google Tasks.")
                        }
                    }
                }
                Section {
                    Link("Support", destination: Constants.supportURL)
                    Link("Privacy", destination: Constants.privacyURL)
                } footer: {
                    Text("TaskMenu \(state.currentAppVersionDisplay)")
                }
            }
            .compactTop()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .asksAboutSettingsSync(state, isBlocked: importsSettings)
            .sheet(isPresented: $importsSettings) {
                SettingsImportScreen(state: state) { transferStatus = $0 }
            }
            .navigationDestination(for: String.self) { AccountScreen(state: state, accountID: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
    }

    private var syncSection: some View {
        let sync = state.settingsSync
        let accounts = state.settingsSyncAccounts
        return Section {
            Toggle("Sync settings between devices", isOn: Binding {
                sync.isOn
            } set: { isOn in
                if isOn, let account = accounts.first {
                    sync.turnOn(accountID: account.id)
                } else {
                    sync.turnOff()
                }
            })
            if sync.isOn, accounts.count > 1 {
                Picker("Keep them in", selection: Binding {
                    sync.accountID ?? ""
                } set: {
                    sync.turnOn(accountID: $0)
                }) {
                    ForEach(accounts) { Text($0.displayName).tag($0.id) }
                }
            }
            if let clashes = SettingsSyncPresentation.clashes(of: sync) {
                Text(clashes).foregroundStyle(.red)
                Button("Choose…") { sync.askAgainAboutClashes() }
            }
            ForEach(accounts.filter { SettingsSyncPresentation.canDeleteList(of: $0.id, in: sync) }) { account in
                Button(
                    accounts.count > 1 ? "Delete Synced Settings from \(account.displayName)" : "Delete Synced Settings",
                    role: .destructive
                ) { accountOfListToDelete = account.id }
            }
        } header: {
            Text("Settings Sync")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(SettingsSyncPresentation.status(of: sync))
                if let mistakes = SettingsSyncPresentation.mistakes(of: sync) {
                    Text(mistakes).foregroundStyle(.red)
                }
            }
        }
        .confirmationDialog(
            SettingsSyncPresentation.deleteQuestion,
            isPresented: Binding { accountOfListToDelete != nil } set: { if !$0 { accountOfListToDelete = nil } },
            titleVisibility: .visible,
            presenting: accountOfListToDelete
        ) { accountID in
            Button("Delete", role: .destructive) { Task { await sync.deleteList(accountID: accountID) } }
        } message: { _ in
            Text(SettingsSyncPresentation.deleteExplanation)
        }
    }

    private var transferSection: some View {
        Section {
            // Not a share sheet: it offers no Copy for text, and import pastes.
            Button("Copy Settings") {
                UIPasteboard.general.string = state.exportSettingsText()
                transferStatus = "Settings copied. Paste them in TaskMenu on another device."
            }
            Button("Import Settings…") {
                transferStatus = nil
                importsSettings = true
            }
        } header: {
            Text("Export and Import")
        } footer: {
            Text(transferStatus ?? """
                Your saved views, account names and settings as text, to use on another device. \
                Tasks and sign-ins are not included.
                """)
        }
    }

    /// Demo mode reminds of nothing.
    private var tasksSection: some View {
        Section {
            if !state.isDemoMode {
                Toggle("Due date notifications", isOn: $state.dueDateNotificationsEnabled)
                if state.dueDateNotificationsEnabled, notificationsAreOff {
                    Button("Allow Notifications in Settings…") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
            }
            Toggle("Show notes in lists", isOn: $state.notesPreviewEnabled)
            Toggle("Format notes as Markdown", isOn: $state.markdownNotesEnabled)
        } header: {
            Text("Tasks")
        } footer: {
            if !state.isDemoMode { Text("Notifications come at 9:00 on the day a task is scheduled.") }
        }
        // Also when coming back from the Settings app.
        .task(id: scenePhase) {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsAreOff = settings.authorizationStatus == .denied
        }
    }

    private var newTasksSection: some View {
        Section {
            Picker(selection: Binding { state.newTaskList?.id } set: { state.setNewTaskList($0) }) {
                ForEach(ListSections.make(taskLists: state.taskLists, accounts: state.accounts).filter { !$0.lists.isEmpty }) { section in
                    Section(section.title ?? "") {
                        ForEach(section.lists) { Text($0.title).tag(Optional($0.id)) }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default list")
                    if state.hasMultipleAccounts, let account = state.newTaskList?.accountID.flatMap(state.accountDisplayName(forAccountID:)) {
                        Text(account).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("New Tasks")
        } footer: {
            Text("Tasks you add in Today, Scheduled or All go here, unless you pick another list while typing.")
        }
    }

    private var refreshSection: some View {
        Section("Sync") {
            Toggle("Refresh in the background", isOn: $refreshesInBackground)
                .onChange(of: refreshesInBackground) { BackgroundRefresh.schedule(for: state) }
            if let date = state.tasksUpdatedDate {
                LabeledContent(
                    "Last refresh",
                    value: date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
                )
            }
        }
    }

    /// Signing out loses changes that never reached Google, so it says so.
    private var unsynced: PendingEditPresentation.SignOutConfirmation? {
        guard state.requiresSignOutConfirmation else { return nil }
        return PendingEditPresentation.signOutConfirmation(
            queuedCount: state.pendingEditCount,
            conflictCount: state.pendingEditConflicts.count,
            action: "Sign Out"
        )
    }

    private var accountsSection: some View {
        Section {
            ForEach(state.accounts) { account in
                NavigationLink(value: account.id) {
                    HStack(spacing: 12) {
                        // As everywhere, looks only tell several apart.
                        if state.hasMultipleAccounts {
                            AccountIconImage(account: account).frame(width: 24)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.displayName)
                            if account.needsSignIn {
                                Text("Needs to sign in again").font(.footnote).foregroundStyle(.red)
                            } else if account.isDefault {
                                Text("Default").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .onMove(perform: state.hasMultipleAccounts ? { state.moveAccounts(from: $0, to: $1) } : nil)
            Button("Add Account…") { Task { await state.addAccount() } }
                .disabled(state.isAddingAccount)
        } header: {
            Text("Accounts")
        } footer: {
            if let error = state.accountErrorMessage {
                Text(error).foregroundStyle(.red)
            } else if state.hasMultipleAccounts {
                Text("Touch and hold an account to drag it into another place.")
            }
        }
    }
}

/// One account: how it looks, make it the default, sign in again, or remove
/// it.
struct AccountScreen: View {
    let state: AppState
    let accountID: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsRemoval = false

    var body: some View {
        Form {
            if let account = state.accounts.first(where: { $0.id == accountID }) {
                Section {
                    LabeledContent("Google account", value: account.email ?? "Unknown")
                    if account.needsSignIn {
                        Button("Sign In Again…") { Task { await state.reauthenticateAccount(accountID) } }
                            .disabled(state.isAddingAccount)
                    }
                } footer: {
                    if let error = state.accountErrorMessage { Text(error).foregroundStyle(.red) }
                }
                if state.hasMultipleAccounts {
                    AccountLookSections(state: state, account: account)
                    Section {
                        if account.isDefault {
                            LabeledContent("Default account", value: "Yes")
                        } else {
                            Button("Make Default") { state.setDefaultAccount(accountID) }
                        }
                    }
                    Section {
                        Button("Remove Account", role: .destructive) { confirmsRemoval = true }
                            .confirmationDialog(
                                "Remove \(account.email ?? "this Google account")?",
                                isPresented: $confirmsRemoval,
                                titleVisibility: .visible
                            ) {
                                Button("Remove", role: .destructive) {
                                    dismiss()
                                    Task { await state.removeAccount(accountID) }
                                }
                            } message: {
                                let warning = PendingEditPresentation.removeAccountWarning(
                                    unsyncedCount: state.unsyncedChangeCount(forAccountID: accountID)
                                )
                                Text((warning.map { $0 + "\n" } ?? "") + """
                                    TaskMenu signs this account out and revokes its access, which can also sign it \
                                    out of TaskMenu on your other devices. Your other accounts stay.
                                    """)
                            }
                    }
                }
            }
        }
        .compactTop()
        .navigationTitle(state.accounts.first { $0.id == accountID }?.displayName ?? "Account")
        .navigationBarTitleDisplayMode(.inline)
    }
}
