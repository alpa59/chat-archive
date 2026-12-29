import ArchiveCore
import SwiftUI

struct FilterBar: View {
    @Bindable var model: SearchModel
    var searchIsFocused: FocusState<Bool>.Binding
    let importAgain: () -> Void
    @State private var showsDates = false
    @State private var showsPhones = false

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            TextField("Search", text: $model.text)
                .textFieldStyle(.roundedBorder)
                .focused(searchIsFocused)
                .onChange(of: model.text) { model.textChanged() }
                .onSubmit { Task { if model.openChat == nil { await model.move(by: 0) } } }
                .onExitCommand { model.text = "" }

            if model.phones.count > 1 {
                Picker("Phone", selection: $model.phoneID) {
                    Text(verbatim: "Any phone").tag(Int64?.none)
                    ForEach(model.phones) { Text(verbatim: $0.title).tag(Int64?.some($0.id)) }
                }
                .frame(maxWidth: Theme.Size.chatMenu)
                .onChange(of: model.phoneID) {
                    model.chatID = nil
                    update()
                }
            }
            Picker("Chat", selection: $model.chatID) {
                Text(verbatim: "Any chat").tag(Int64?.none)
                ForEach(model.chats.filter { model.phoneID == nil || $0.phoneID == model.phoneID }) {
                    Text(verbatim: $0.name).tag(Int64?.some($0.id))
                }
            }
            .frame(maxWidth: Theme.Size.chatMenu)
            .onChange(of: model.chatID) { update() }

            Button(dateLabel) { showsDates = true }
                .disabled(model.words.isEmpty)
                .help(model.words.isEmpty ? "Search for a word first" : "")
                .popover(isPresented: $showsDates, arrowEdge: .bottom) { DateFilter(model: model) }
            Button("Phones") { showsPhones = true }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.medium)
        .sheet(isPresented: $showsPhones) {
            PhonesView(model: model) {
                showsPhones = false
                importAgain()
            }
        }
    }

    private var dateLabel: String {
        switch (model.fromDay, model.toDay) {
        case (nil, nil): "Any date"
        case (let from?, nil): "From \(Stamp.day(from))"
        case (nil, let to?): "Until \(Stamp.day(to))"
        case (let from?, let to?): "\(Stamp.day(from)) to \(Stamp.day(to))"
        }
    }

    private func update() { Task { await model.update() } }
}

private struct DateFilter: View {
    @Bindable var model: SearchModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            day("From", $model.fromDay)
            day("Until", $model.toDay)
        }
        .padding(Theme.Space.large)
        .onChange(of: model.fromDay) { Task { await model.update() } }
        .onChange(of: model.toDay) { Task { await model.update() } }
    }

    private func day(_ label: String, _ value: Binding<Date?>) -> some View {
        HStack(spacing: Theme.Space.medium) {
            Toggle(label, isOn: Binding(
                get: { value.wrappedValue != nil },
                set: { value.wrappedValue = $0 ? Calendar.current.startOfDay(for: .now) : nil }))
                .frame(width: Theme.Size.dateLabel, alignment: .leading)
            DatePicker(label, selection: Binding(
                get: { value.wrappedValue ?? .now }, set: { value.wrappedValue = $0 }),
                displayedComponents: .date)
                .labelsHidden()
                .disabled(value.wrappedValue == nil)
        }
        .font(Theme.body)
    }
}
