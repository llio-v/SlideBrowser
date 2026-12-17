import SwiftUI

struct ScriptsView: View {
    @ObservedObject var store: ScriptStore
    let browser: BrowserModel
    /// Вызывается после «Выполнить сейчас»: закрыть список и показать консоль.
    var onRun: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.scripts) { script in
                        NavigationLink {
                            ScriptEditor(script: script, store: store, browser: browser, onRun: onRun)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: script.enabled ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(script.enabled ? .green : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(script.name)
                                    Text(script.match.isEmpty ? "*" : script.match)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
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
                    }
                    .onDelete { store.scripts.remove(atOffsets: $0) }
                } footer: {
                    Text("Включённые скрипты сами запускаются после загрузки подходящих страниц. Изменения применяются после перезагрузки страницы. Свайп вправо — вкл/выкл, влево — удалить.")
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
                        ScriptEditor(script: nil, store: store, browser: browser, onRun: onRun)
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
    let browser: BrowserModel
    var onRun: () -> Void

    @State private var draft: UserScript
    private let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    init(script: UserScript?, store: ScriptStore, browser: BrowserModel, onRun: @escaping () -> Void) {
        self.store = store
        self.browser = browser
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
                    browser.run(draft.code)
                    onRun()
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
