import SwiftUI

/// The name, color and icon that tell an account from the others: the same
/// choices as in the Mac app's Settings.
struct AccountLookSections: View {
    let state: AppState
    let account: AccountSummary
    @State private var name: String
    @FocusState private var isNaming: Bool

    init(state: AppState, account: AccountSummary) {
        self.state = state
        self.account = account
        _name = State(initialValue: account.shortName ?? "")
    }

    private static let columns = [GridItem(.adaptive(minimum: 44), spacing: 4)]

    var body: some View {
        Section {
            TextField(account.email ?? "Name", text: $name)
                .focused($isNaming)
                .submitLabel(.done)
                .onChange(of: name) { _, typed in
                    if typed.count > AccountShortName.maxLength {
                        name = String(typed.prefix(AccountShortName.maxLength))
                    }
                }
                // Once typed, not at each letter: it also goes to the widgets
                // and the synced settings.
                .onChange(of: isNaming) { _, isFocused in if !isFocused { saveName() } }
                .onDisappear(perform: saveName)
        } header: {
            Text("Name")
        } footer: {
            Text("Up to \(AccountShortName.maxLength) characters. Without one, the email is shown.")
        }
        Section("Color") {
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(AccountPalette.colors, id: \.self) { hex in
                    choice(
                        AccountPalette.name(of: hex), isChosen: hex == account.colorHex
                    ) {
                        state.setAccountColor(hex, for: account.id)
                    } label: {
                        Circle().fill(Color(hex: hex) ?? .accentColor).frame(width: 30, height: 30)
                    }
                }
                ColorPicker("Other color", selection: Binding {
                    account.colorHex.flatMap(Color.init(hex:)) ?? .accentColor
                } set: { color in
                    if let hex = color.accountHex { state.setAccountColor(hex, for: account.id) }
                }, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 44, height: 44)
                    .background(ring(isShown: !AccountPalette.colors.contains(account.colorHex ?? "")))
            }
        }
        Section("Icon") {
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(AccountIcon.presets, id: \.self) { icon in
                    let isChosen = icon == AccountIcon.resolved(account.iconName)
                    choice(AccountIcon.spokenName(of: icon), isChosen: isChosen) {
                        state.setAccountIcon(icon, for: account.id)
                    } label: {
                        Image(systemName: icon)
                            .font(.title3)
                            .foregroundStyle(isChosen ? account.colorHex.flatMap(Color.init(hex:)) ?? .primary : .secondary)
                    }
                }
            }
        }
    }

    private func saveName() {
        guard AccountShortName.normalized(name) != account.shortName else { return }
        state.setAccountShortName(name, for: account.id)
    }

    private func ring(isShown: Bool) -> some View {
        Circle().strokeBorder(Color.primary, lineWidth: 2).opacity(isShown ? 1 : 0)
    }

    private func choice(
        _ name: String, isChosen: Bool, choose: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: choose) {
            label()
                .frame(width: 44, height: 44)
                .background(ring(isShown: isChosen))
                .contentShape(.rect)
        }
        // Without a style of its own, a row's buttons all fire at once.
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

extension AccountPalette {
    /// For VoiceOver.
    static func name(of hex: String) -> String {
        let names = ["Blue", "Orange", "Green", "Purple", "Pink", "Teal", "Yellow", "Brown"]
        return colors.firstIndex(of: hex).map { names[$0] } ?? "Other color"
    }
}

extension AccountIcon {
    /// For VoiceOver, in the words of the Mac app's list.
    static func spokenName(of icon: String) -> String {
        switch icon {
        case "building.2": "Building"
        case "graduationcap": "Graduation cap"
        default: icon.capitalized
        }
    }
}

extension Color {
    /// `#RRGGBB`, the form accounts keep their color in.
    var accountHex: String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let color = UIColor(self).cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = color.components, parts.count >= 3
        else { return nil }
        let bytes = parts.prefix(3).map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return "#" + bytes.map { String(format: "%02X", $0) }.joined()
    }
}

extension AppState {
    /// A drag in the list of accounts, as SwiftUI reports it: the place is
    /// counted before the account leaves its own.
    func moveAccounts(from source: IndexSet, to offset: Int) {
        guard let from = source.first, accounts.indices.contains(from) else { return }
        moveAccount(accounts[from].id, to: offset > from ? offset - 1 : offset)
    }
}
