import SwiftUI

struct ScriptsView: View {
    @ObservedObject var store: ScriptStore
    /// «Выполнить сейчас»: передаёт код наружу, окно закрывается, код запускается после закрытия.
    var onRun: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.scripts) { script in
                        NavigationLink {
                            ScriptEditor(script: script, store: store, onRun: onRun)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: script.enabled ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(script.enabled ? .green : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(script.name)
                                    // Шаблон показываем, только если скрипт не для всех сайтов
                                    let m = script.match.trimmingCharacters(in: .whitespaces)
                                    if !m.isEmpty && m != "*" {
                                        Text(m)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                store.toggle(script.id)
                            } label: {
                                Label(script.enabled ? "Выкл" : "Вкл",
                                      systemImage: script.enabled ? "pause" : "play")
                            }
                            .tint(script.enabled ? .gray : .green)
                        }
                        .contextMenu {
                            Button { store.toggle(script.id) } label: {
                                Label(script.enabled ? "Выключить" : "Включить",
                                      systemImage: script.enabled ? "pause" : "play")
                            }
                            Button(role: .destructive) {
                                store.scripts.removeAll { $0.id == script.id }
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { store.scripts.remove(atOffsets: $0) }
                } footer: {
                    Text("Включённые скрипты сами запускаются после загрузки подходящих страниц. Изменения применяются после перезагрузки страницы. Долгое нажатие или свайп влево — удалить.")
                }
            }
            .navigationTitle("Скрипты")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        ScriptEditor(script: nil, store: store, onRun: onRun)
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
    }
}

struct ScriptEditor: View {
    @ObservedObject var store: ScriptStore
    var onRun: (String) -> Void

    @State private var draft: UserScript
    private let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    init(script: UserScript?, store: ScriptStore, onRun: @escaping (String) -> Void) {
        self.store = store
        self.onRun = onRun
        self.isNew = script == nil
        _draft = State(initialValue: script ?? UserScript(name: "Новый скрипт", match: "*", code: ""))
    }

    var body: some View {
        Form {
            Section("Название") {
                TextField("Название", text: $draft.name)
            }

            Section {
                TextField("*", text: $draft.match)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Toggle("Автозапуск", isOn: $draft.enabled)
            } header: {
                Text("На каких страницах")
            } footer: {
                Text("* — на всех. youtube.com — на адресах, где есть этот текст. *://*.example.com/* — шаблон со звёздочками.")
            }

            Section("Код") {
                CodeEditor(text: $draft.code)
                    .frame(minHeight: 260)
            }

            Section {
                Button {
                    onRun(draft.code)
                } label: {
                    Label("Выполнить на текущей странице", systemImage: "play.fill")
                }
                .disabled(draft.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .navigationTitle(isNew ? "Новый скрипт" : "Скрипт")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    var s = draft
                    s.code = s.code.straightQuotes
                    store.upsert(s)
                    dismiss()
                }
            }
        }
    }
}
