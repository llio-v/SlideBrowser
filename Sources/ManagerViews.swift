import SwiftUI
import WebKit

// MARK: - Вкладки: карточки со снимком страницы и названием

struct TabsView: View {
    @ObservedObject var tabs: TabManager
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(tabs.tabs) { tab in
                        TabCard(tab: tab, isCurrent: tab.id == tabs.currentID) {
                            withAnimation { tabs.close(tab.id) }
                        }
                        .onTapGesture {
                            tabs.select(tab.id)
                            dismiss()
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Вкладки: \(tabs.tabs.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        tabs.newTab()
                        dismiss()
                    } label: { Image(systemName: "plus") }
                    .contextMenu {
                        Button {
                            tabs.newTab(isPrivate: true)
                            dismiss()
                        } label: { Label("Новая вкладка инкогнито", systemImage: "theatermasks") }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Закрыть все", role: .destructive) {
                        tabs.closeAll()
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct TabCard: View {
    @ObservedObject var tab: BrowserModel
    let isCurrent: Bool
    var onClose: () -> Void

    private var title: String {
        if tab.showsStartPage { return "Новая вкладка" }
        if !tab.title.isEmpty { return tab.title }
        return tab.pageURL?.host ?? "Новая вкладка"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isCurrent ? Color.accentColor : Color(.separator),
                                    lineWidth: isCurrent ? 3 : 0.5)
                    )

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .padding(7)
            }

            HStack(spacing: 5) {
                if tab.isPrivate {
                    Image(systemName: "theatermasks.fill")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if tab.showsStartPage {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let image = tab.snapshot {
            // Верх страницы, обрезанный по карточке
            Color.clear.overlay(alignment: .top) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
        } else {
            VStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                Text(tab.pageURL?.host ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - История

struct HistoryView: View {
    @ObservedObject var history: HistoryStore
    var onOpen: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var confirmClear = false

    private var filtered: [HistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return history.entries }
        return history.entries.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { entry in
                    Button {
                        onOpen(entry.url)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title.isEmpty ? entry.url : entry.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            HStack {
                                Text(URL(string: entry.url)?.host ?? entry.url)
                                Spacer()
                                Text(entry.date, format: .dateTime.day().month().hour().minute())
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }
                }
                .onDelete { offsets in
                    history.delete(Set(offsets.map { filtered[$0].id }))
                }
            }
            .overlay {
                if history.entries.isEmpty {
                    Text("История пуста").foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, prompt: "Поиск в истории")
            .navigationTitle("История")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Очистить", role: .destructive) { confirmClear = true }
                        .disabled(history.entries.isEmpty)
                }
            }
            .confirmationDialog("Удалить всю историю?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Удалить историю", role: .destructive) { history.clear() }
            }
        }
    }
}

// MARK: - Пароли и куки

struct PasswordsView: View {
    @ObservedObject var passwords: PasswordManager
    @Environment(\.dismiss) private var dismiss
    @State private var unlocked = false
    @State private var showAdd = false
    @State private var confirmCookies = false

    private var grouped: [(host: String, logins: [SavedLogin])] {
        Dictionary(grouping: passwords.logins, by: \.host)
            .map { (host: $0.key, logins: $0.value) }
            .sorted { $0.host < $1.host }
    }

    var body: some View {
        NavigationStack {
            Group {
                if unlocked {
                    List {
                        if passwords.logins.isEmpty {
                            Text("Пока нет сохранённых паролей. Войди на любой сайт — браузер предложит сохранить пароль.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(grouped, id: \.host) { group in
                            Section(group.host) {
                                ForEach(group.logins) { login in
                                    NavigationLink {
                                        PasswordDetail(passwords: passwords, login: login)
                                    } label: {
                                        Text(login.username.isEmpty ? "(без логина)" : login.username)
                                    }
                                }
                                .onDelete { offsets in
                                    offsets.map { group.logins[$0] }.forEach(passwords.delete)
                                }
                            }
                        }
                        Section {
                            Button("Удалить все куки и данные сайтов", role: .destructive) {
                                confirmCookies = true
                            }
                        } footer: {
                            Text("Пароли хранятся в связке ключей iOS только на этом устройстве. Куки сохраняются между запусками, поэтому входы на сайты не слетают.")
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                        Button("Разблокировать") { Task { await unlock() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Пароли")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                if unlocked {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showAdd = true } label: { Image(systemName: "plus") }
                    }
                }
            }
            .sheet(isPresented: $showAdd) {
                AddPasswordView(passwords: passwords)
            }
            .confirmationDialog("Удалить все куки? Ты выйдешь из аккаунтов на всех сайтах.",
                                isPresented: $confirmCookies, titleVisibility: .visible) {
                Button("Удалить куки", role: .destructive) {
                    Task { await CookieKeeper.clearAll() }
                }
            }
            .task { await unlock() }
        }
    }

    private func unlock() async {
        if await PasswordManager.authenticate() {
            unlocked = true
        }
    }
}

private struct PasswordDetail: View {
    @ObservedObject var passwords: PasswordManager
    let login: SavedLogin
    @State private var reveal = false
    @State private var password = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Сайт") { Text(login.host) }
            Section("Логин") {
                Text(login.username.isEmpty ? "—" : login.username)
                    .textSelection(.enabled)
            }
            Section("Пароль") {
                HStack {
                    Text(reveal ? password : String(repeating: "•", count: max(password.count, 8)))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    Button { reveal.toggle() } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                }
                Button("Скопировать пароль") { UIPasteboard.general.string = password }
            }
            Section {
                Button("Удалить", role: .destructive) {
                    passwords.delete(login)
                    dismiss()
                }
            }
        }
        .navigationTitle(login.host)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            password = passwords.password(host: login.host, username: login.username) ?? ""
        }
    }
}

private struct AddPasswordView: View {
    @ObservedObject var passwords: PasswordManager
    @Environment(\.dismiss) private var dismiss
    @State private var site = ""
    @State private var username = ""
    @State private var password = ""

    private var host: String {
        let s = site.trimmingCharacters(in: .whitespaces)
        return URL(string: s.contains("://") ? s : "https://" + s)?.host ?? s
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Сайт, например example.com", text: $site)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Логин", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Пароль", text: $password)
            }
            .navigationTitle("Новый пароль")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        passwords.save(host: host, username: username, password: password)
                        dismiss()
                    }
                    .disabled(host.isEmpty || password.isEmpty)
                }
            }
        }
    }
}
