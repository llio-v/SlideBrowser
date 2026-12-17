import SwiftUI
import WebKit

struct BrowserView: View {
    @StateObject private var history: HistoryStore
    @StateObject private var passwords: PasswordManager
    @StateObject private var tabs: TabManager
    @StateObject private var store = ScriptStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var showConsole = false
    @State private var consoleExpanded = true
    @State private var consoleHeight: CGFloat = 280
    @State private var sheet: Sheet?
    /// Скрипт, который нужно выполнить после закрытия окна скриптов.
    @State private var pendingScript: String?

    enum Sheet: String, Identifiable {
        case scripts, tabs, history, passwords
        var id: String { rawValue }
    }

    init() {
        let history = HistoryStore()
        let passwords = PasswordManager()
        _history = StateObject(wrappedValue: history)
        _passwords = StateObject(wrappedValue: passwords)
        _tabs = StateObject(wrappedValue: TabManager(history: history, passwords: passwords))
    }

    var body: some View {
        let browser = tabs.current
        VStack(spacing: 0) {
            AddressBar(browser: browser, passwords: passwords)
                .id(browser.id) // у каждой вкладки своя адресная строка
            WebView(webView: browser.webView)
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
                      tabCount: tabs.tabs.count,
                      showConsole: showConsole,
                      onConsole: toggleConsole,
                      onSheet: { sheet = $0 },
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
                TabsView(tabs: tabs)
            case .history:
                HistoryView(history: history) { url in
                    tabs.current.load(url)
                }
            case .passwords:
                PasswordsView(passwords: passwords)
            }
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
        let logins = passwords.logins(for: browser.pageURL?.host)
        HStack(spacing: 10) {
            if browser.isPrivate {
                Image(systemName: "theatermasks.fill")
                    .foregroundStyle(.purple)
                    .accessibilityLabel("Инкогнито")
            }
            TextField(browser.isPrivate ? "Инкогнито: адрес или поиск" : "Адрес, поиск или javascript:…",
                      text: $address)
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

            Button {
                if browser.isLoading { browser.webView.stopLoading() } else { browser.webView.reload() }
            } label: {
                Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(browser.isPrivate ? Color.purple.opacity(0.18) : Color.clear)
        .overlay(alignment: .bottom) {
            if browser.isLoading {
                ProgressView(value: browser.progress)
                    .progressViewStyle(.linear)
            }
        }
        .onAppear { address = browser.pageURL?.absoluteString ?? "" }
        .onReceive(browser.$pageURL) { url in
            if !focused { address = url?.absoluteString ?? "" }
        }
    }
}

// MARK: - Нижняя панель

struct BottomBar: View {
    @ObservedObject var browser: BrowserModel
    let tabCount: Int
    let showConsole: Bool
    var onConsole: () -> Void
    var onSheet: (BrowserView.Sheet) -> Void
    var onNewTab: (_ isPrivate: Bool) -> Void

    var body: some View {
        HStack {
            Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!browser.canGoBack)
            Spacer()
            Button { browser.webView.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!browser.canGoForward)
            Spacer()
            Button(action: onConsole) {
                Image(systemName: showConsole ? "terminal.fill" : "terminal")
            }
            Spacer()
            Button { onSheet(.scripts) } label: { Image(systemName: "curlybraces") }
            Spacer()
            Button { onSheet(.tabs) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(lineWidth: 1.8)
                        .frame(width: 22, height: 22)
                    Text("\(tabCount)")
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .contextMenu {
                Button { onNewTab(false) } label: { Label("Новая вкладка", systemImage: "plus") }
                Button { onNewTab(true) } label: { Label("Новая вкладка инкогнито", systemImage: "theatermasks") }
            }
            Spacer()
            Menu {
                Button { onNewTab(false) } label: { Label("Новая вкладка", systemImage: "plus.square.on.square") }
                Button { onNewTab(true) } label: { Label("Новая вкладка инкогнито", systemImage: "theatermasks") }
                Button { onSheet(.history) } label: { Label("История", systemImage: "clock.arrow.circlepath") }
                Button { onSheet(.passwords) } label: { Label("Пароли", systemImage: "key") }
                Button { onSheet(.scripts) } label: { Label("Скрипты", systemImage: "curlybraces") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .font(.title3)
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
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
