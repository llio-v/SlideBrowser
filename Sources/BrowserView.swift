import SwiftUI
import WebKit

struct BrowserView: View {
    @StateObject private var history: HistoryStore
    @StateObject private var passwords: PasswordManager
    @StateObject private var tabs: TabManager
    @StateObject private var adBlocker: AdBlocker
    @StateObject private var store = ScriptStore()
    @StateObject private var shortcuts = ShortcutStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var showConsole = false
    @State private var consoleExpanded = true
    @State private var consoleHeight: CGFloat = 280
    @State private var sheet: Sheet?
    @State private var showTabs = false
    /// Скрипт, который нужно выполнить после закрытия окна скриптов.
    @State private var pendingScript: String?

    enum Sheet: String, Identifiable {
        case scripts, tabs, history, passwords
        var id: String { rawValue }
    }

    init() {
        let history = HistoryStore()
        let passwords = PasswordManager()
        let adBlocker = AdBlocker()
        _history = StateObject(wrappedValue: history)
        _passwords = StateObject(wrappedValue: passwords)
        _adBlocker = StateObject(wrappedValue: adBlocker)
        _tabs = StateObject(wrappedValue: TabManager(history: history, passwords: passwords, adBlocker: adBlocker))
    }

    var body: some View {
        let browser = tabs.current
        VStack(spacing: 0) {
            AddressBar(browser: browser, passwords: passwords)
                .id(browser.id) // у каждой вкладки своя адресная строка; на стартовой странице скрыта
            PageArea(browser: browser, shortcuts: shortcuts) { url in
                tabs.newTab(url: url, isPrivate: browser.isPrivate)
            }
            if showConsole {
                Divider()
                ConsoleView(browser: browser,
                            expanded: $consoleExpanded,
                            height: $consoleHeight) {
                    withAnimation { showConsole = false }
                }
            }
            Divider()
            BottomBar(browser: browser,
                      shortcuts: shortcuts,
                      adBlocker: adBlocker,
                      tabCount: tabs.tabs.count,
                      onConsole: toggleConsole,
                      onSheet: { which in
                          if which == .tabs {
                              browser.captureSnapshot() // свежий снимок для карточки
                              showTabs = true
                          } else {
                              sheet = which
                          }
                      },
                      onNewTab: { tabs.newTab(isPrivate: $0) })
        }
        .preferredColorScheme(browser.isPrivate ? .dark : nil)
        .sheet(item: $sheet, onDismiss: runPendingScript) { which in
            switch which {
            case .scripts:
                ScriptsView(store: store) { code in
                    pendingScript = code
                    sheet = nil
                }
            case .tabs:
                EmptyView()
            case .history:
                HistoryView(history: history) { url in
                    tabs.current.load(url)
                }
            case .passwords:
                PasswordsView(passwords: passwords)
            }
        }
        .fullScreenCover(isPresented: $showTabs) {
            TabsView(tabs: tabs)
        }
        .alert("Сохранить пароль?",
               isPresented: Binding(get: { tabs.pendingCredential != nil },
                                    set: { if !$0 { tabs.pendingCredential = nil } }),
               presenting: tabs.pendingCredential) { cred in
            Button("Сохранить") {
                passwords.save(host: cred.host, username: cred.username, password: cred.password)
                tabs.pendingCredential = nil
            }
            Button("Не сейчас", role: .cancel) { tabs.pendingCredential = nil }
        } message: { cred in
            Text(cred.username.isEmpty ? cred.host : "\(cred.username) на \(cred.host)")
        }
        .onReceive(store.$scripts) { scripts in
            tabs.setScripts(scripts)
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                tabs.saveNow()
                history.saveNow()
            }
        }
    }

    private func toggleConsole() {
        withAnimation {
            if showConsole && !consoleExpanded {
                consoleExpanded = true
            } else {
                showConsole.toggle()
            }
        }
    }

    /// Запуск только после того, как окно скриптов полностью закрылось —
    /// иначе alert() из скрипта не может показаться и приложение падает.
    private func runPendingScript() {
        guard let code = pendingScript else { return }
        pendingScript = nil
        withAnimation {
            showConsole = true
            consoleExpanded = true
        }
        tabs.current.run(code)
    }
}

// MARK: - Адресная строка

struct AddressBar: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var passwords: PasswordManager
    @State private var address = ""
    @FocusState private var focused: Bool

    var body: some View {
        if !browser.showsStartPage {
            bar
        }
    }

    private var bar: some View {
        let logins = passwords.logins(for: browser.pageURL?.host)
        return HStack(spacing: 10) {
            if browser.isPrivate {
                Image(systemName: "theatermasks.fill")
                    .foregroundStyle(.purple)
                    .accessibilityLabel("Инкогнито")
            }
            TextField("Адрес или поиск", text: $address)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { browser.load(address) }

            if !logins.isEmpty {
                Menu {
                    Section("Заполнить") {
                        ForEach(logins) { login in
                            Button(login.username.isEmpty ? "(без логина)" : login.username) {
                                if let pw = passwords.password(host: login.host, username: login.username) {
                                    browser.fill(username: login.username, password: pw)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "key.fill")
                }
            }

            if !browser.showsStartPage {
                Button {
                    if browser.isLoading { browser.webView.stopLoading() } else { browser.retry() }
                } label: {
                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(browser.isPrivate ? Color.purple.opacity(0.18) : Color.clear)
        .overlay(alignment: .bottom) {
            if browser.isLoading && !browser.showsStartPage {
                ProgressView(value: browser.progress)
                    .progressViewStyle(.linear)
            }
        }
        .onAppear { address = Self.display(browser.pageURL) }
        .onReceive(browser.$pageURL) { url in
            if !focused { address = Self.display(url) }
        }
        .onReceive(browser.$loadError) { error in
            if let error, !focused { address = Self.display(error.url) }
        }
        // Нажал на строку — полный адрес (и он выделен), ушёл — снова коротко.
        .onChange(of: focused) { isFocused in
            address = isFocused ? (browser.pageURL?.absoluteString ?? "") : Self.display(browser.pageURL)
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField,
                  let full = browser.pageURL?.absoluteString, field.text == full || field.text == Self.display(browser.pageURL)
            else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
    }

    /// В адресной строке — полная ссылка.
    static func display(_ url: URL?) -> String {
        url?.absoluteString ?? ""
    }
}

// MARK: - Нижняя панель (как в Chrome): ← → ＋ [вкладки] ⋯

struct BottomBar: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject var adBlocker: AdBlocker
    let tabCount: Int
    var onConsole: () -> Void
    var onSheet: (BrowserView.Sheet) -> Void
    var onNewTab: (_ isPrivate: Bool) -> Void

    var body: some View {
        HStack {
            // Назад с первой страницы — на стартовую, вперёд со стартовой — обратно на сайт.
            Button {
                if browser.canGoBack { browser.webView.goBack() } else { browser.showStartPage() }
            } label: {
                Image(systemName: "arrow.left").frame(width: 44, height: 44)
            }
            .disabled(browser.showsStartPage)

            Spacer()

            Button {
                if browser.showsStartPage { browser.showsStartPage = false } else { browser.webView.goForward() }
            } label: {
                Image(systemName: "arrow.right").frame(width: 44, height: 44)
            }
            .disabled(browser.showsStartPage ? browser.pageURL == nil : !browser.canGoForward)

            Spacer()

            Button { onNewTab(false) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 52, height: 52)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .contextMenu {
                Button { onNewTab(true) } label: {
                    Label("Новая вкладка инкогнито", systemImage: "theatermasks")
                }
            }

            Spacer()

            Button { onSheet(.tabs) } label: {
                Text("\(tabCount)")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 24, height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(lineWidth: 2))
                    .frame(width: 44, height: 44)
            }

            Spacer()

            Menu {
                Button { onNewTab(true) } label: { Label("Новая вкладка инкогнито", systemImage: "theatermasks") }
                Divider()
                if !browser.showsStartPage {
                    Button { browser.showFind() } label: {
                        Label("Найти на странице", systemImage: "doc.text.magnifyingglass")
                    }
                }
                Toggle(isOn: $adBlocker.enabled) {
                    Label("Блокировка рекламы", systemImage: "shield.lefthalf.filled")
                }
                if adBlocker.enabled, let host = browser.pageURL?.host, !browser.showsStartPage {
                    Button { adBlocker.toggleException(for: host) } label: {
                        if adBlocker.isAllowed(on: host) {
                            Label("Блокировать рекламу на этом сайте", systemImage: "shield")
                        } else {
                            Label("Разрешить рекламу на этом сайте", systemImage: "shield.slash")
                        }
                    }
                }
                Divider()
                Button(action: onConsole) { Label("Консоль", systemImage: "terminal") }
                Button { onSheet(.scripts) } label: { Label("Скрипты", systemImage: "curlybraces") }
                Divider()
                Button { onSheet(.history) } label: { Label("История", systemImage: "clock.arrow.circlepath") }
                Button { onSheet(.passwords) } label: { Label("Пароли", systemImage: "key") }
                if let url = browser.pageURL, !browser.showsStartPage {
                    Divider()
                    if let existing = shortcuts.item(for: url.absoluteString) {
                        Button(role: .destructive) { shortcuts.remove(existing.id) } label: {
                            Label("Убрать со стартовой страницы", systemImage: "star.slash")
                        }
                    } else {
                        Button {
                            shortcuts.add(title: browser.title.isEmpty ? (url.host ?? url.absoluteString) : browser.title,
                                          url: url.absoluteString)
                        } label: {
                            Label("Добавить на стартовую страницу", systemImage: "star")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
        }
        .font(.system(size: 20, weight: .regular))
        .tint(.primary) // серые неактивные стрелки, как в Chrome
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.bar)
    }
}

// MARK: - Контейнер для WKWebView (умеет менять вкладку)

struct WebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        attach(webView, to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if webView.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            attach(webView, to: container)
        }
    }

    private func attach(_ webView: WKWebView, to container: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
    }
}
