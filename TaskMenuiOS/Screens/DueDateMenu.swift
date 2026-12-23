import SwiftUI

/// Today, tomorrow, next week, a date from a calendar, or none.
struct DueDateMenu<Label: View>: View {
    @Binding var date: Date?
    @ViewBuilder let label: Label
    @State private var picksDate = false

    var body: some View {
        Menu {
            ForEach(DueDateChoice.allCases, id: \.self) { choice in
                Button(choice.title) { date = choice.date() }
            }
            Button("Pick a Date…", systemImage: "calendar") { picksDate = true }
            if date != nil {
                Divider()
                Button("No Due Date", systemImage: "xmark") { date = nil }
            }
        } label: {
            label
        }
        .holdsLayout(while: picksDate)
        .sheet(isPresented: $picksDate) { DatePickerSheet(date: $date) }
    }
}

private struct DatePickerSheet: View {
    @Binding var date: Date?
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date

    init(date: Binding<Date?>) {
        _date = date
        _picked = State(initialValue: date.wrappedValue ?? Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Due date", selection: $picked, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
            }
            .navigationTitle("Due Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        date = Calendar.current.startOfDay(for: picked)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
