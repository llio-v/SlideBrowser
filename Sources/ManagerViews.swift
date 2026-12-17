import SwiftUI
import WebKit

// MARK: - Вкладки: тёмный экран, переключатель инкогнито/обычные, карточки

struct TabsView: View {
    @ObservedObject var tabs: TabManager
    @Environment(\.dismiss) private var dismiss
    @State private var showPrivate: Bool
    @State private var confirmCloseAll = false

    init(tabs: TabManager) {
        self.tabs = tabs
        _showPrivate = State(initialValue: tabs.current.isPrivate)
    }

    private var list: [BrowserModel] { tabs.tabs.filter { $0.isPrivate == showPrivate } }
    private var normalCount: Int { tabs.tabs.filter { !$0.isPrivate }.count }
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                if list.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: showPrivate ? "theatermasks" : "square.on.square")
                            .font(.system(size: 40))
                        Text(showPrivate ? "Нет вкладок инкогнито" : "Нет вкладок")
                            .font(.headline)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.top, 120)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(list) { tab in
                            TabCard(tab: tab, isCurrent: tab.id == tabs.currentID) {
                                withAnimation { tabs.close(tab.id) }
                            }
                            .onTapGesture {
                                tabs.select(tab.id)
                                dismiss()
                            }
                        }
                    }
                    .padding(14)
                }
            }
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .confirmationDialog(showPrivate ? "Закрыть все вкладки инкогнито?" : "Закрыть все вкладки?",
                            isPresented: $confirmCloseAll, titleVisibility: .visible) {
            Button("Закрыть все", role: .destructive) {
                tabs.closeAll(isPrivate: showPrivate)
            }
        }
    }

    // Сверху: [инкогнито | число] по центру и меню справа
    private var topBar: some View {
        HStack(spacing: 4) {
            segment(selected: showPrivate) {
                Image(systemName: "theatermasks")
                    .font(.system(size: 19, weight: .medium))
            } action: { showPrivate = true }

            segment(selected: !showPrivate) {
                Text("\(normalCount)")
                    .font(.system(size: 15, weight: .bold))
                    .frame(minWidth: 26, minHeight: 26)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(lineWidth: 2.2))
            } action: { showPrivate = false }
        }
        .padding(4)
        .background(Color.white.opacity(0.14), in: Capsule())
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            Menu {
                Button { tabs.newTab(isPrivate: true); dismiss() } label: {
                    Label("Новая вкладка инкогнито", systemImage: "theatermasks")
                }
                Button(role: .destructive) { confirmCloseAll = true } label: {
                    Label("Закрыть все", systemImage: "xmark.square")
                }
                .disabled(list.isEmpty)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func segment<Content: View>(selected: Bool,
                                        @ViewBuilder content: () -> Content,
                                        action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        } label: {
            content()
                .foregroundStyle(selected ? Color.black : Color.white)
                .frame(width: 64, height: 40)
                .background(selected ? Color.white : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // Снизу: закрыть все, ＋, готово
    private var bottomBar: some View {
        HStack {
            Button("Закрыть все") { confirmCloseAll = true }
                .disabled(list.isEmpty)
            Spacer()
            Button {
                tabs.newTab(isPrivate: showPrivate)
                dismiss()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 52, height: 52)
            }
            Spacer()
            Button("Готово") { dismiss() }
                .fontWeight(.semibold)
                .disabled(tabs.tabs.isEmpty)
        }
        .tint(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
    }
}

private struct TabCard: View {
    @ObservedObject var tab: BrowserModel
    let isCurrent: Bool
    var onClose: () -> Void

    private var title: String {
        if tab.showsStartPage { return "Новая вкладка" }
        if !tab.title.isEmpty { return tab.title }
        return tab.pageURL?.host ?? URL(string: tab.pendingURL ?? "")?.host ?? "Новая вкладка"
    }

    private var urlString: String {
        tab.pageURL?.absoluteString ?? tab.pendingURL ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            // Шапка: иконка, название, крестик
            HStack(spacing: 8) {
                icon
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.55))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 42)

            preview
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
        }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(4)
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(isCurrent ? Color.blue : Color.clear, lineWidth: 3)
        )
    }

    @ViewBuilder
    private var icon: some View {
        if tab.isPrivate {
            Image(systemName: "theatermasks.fill")
                .font(.system(size: 15))
                .foregroundStyle(.purple)
                .frame(width: 22, height: 22)
        } else if tab.showsStartPage || urlString.isEmpty {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 14))
                .foregroundStyle(Color.black.opacity(0.5))
                .frame(width: 22, height: 22)
        } else {
            SiteIcon(url: urlString, title: title, size: 22)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if tab.showsStartPage {
            Color(white: 0.95).overlay(
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.black.opacity(0.3))
            )
        } else if let image = tab.snapshot {
            Color.white.overlay(alignment: .top) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
        } else {
            Color(white: 0.95).overlay(
                Image(systemName: "globe")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.black.opacity(0.3))
            )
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
