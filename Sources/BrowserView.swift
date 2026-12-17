import SwiftUI
import WebKit

struct BrowserView: View {
    @StateObject private var browser = BrowserModel()
    @StateObject private var store = ScriptStore()

    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var showConsole = false
    @State private var showScripts = false
    @State private var consoleExpanded = true
    @State private var consoleHeight: CGFloat = 280
    /// Скрипт, который нужно выполнить после закрытия окна скриптов.
    @State private var pendingScript: String?

    var body: some View {
        VStack(spacing: 0) {
            addressBar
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
            bottomBar
        }
        .sheet(isPresented: $showScripts, onDismiss: runPendingScript) {
            ScriptsView(store: store) { code in
                pendingScript = code
                showScripts = false
            }
        }
        .onReceive(browser.$pageURL) { url in
            if !addressFocused { address = url?.absoluteString ?? "" }
        }
        .onReceive(store.$scripts) { scripts in
            browser.setScripts(scripts)
        }
        .onAppear {
            browser.setScripts(store.scripts)
            if browser.webView.url == nil {
                browser.load("https://www.google.com")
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
        browser.run(code)
    }

    private var addressBar: some View {
        HStack(spacing: 10) {
            TextField("Адрес, поиск или javascript:…", text: $address)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { browser.load(address) }

            Button {
                if browser.isLoading { browser.webView.stopLoading() } else { browser.webView.reload() }
            } label: {
                Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            if browser.isLoading {
                ProgressView(value: browser.progress)
                    .progressViewStyle(.linear)
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!browser.canGoBack)
            Spacer()
            Button { browser.webView.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!browser.canGoForward)
            Spacer()
            Button {
                withAnimation {
                    if showConsole && !consoleExpanded {
                        consoleExpanded = true
                    } else {
                        showConsole.toggle()
                    }
                }
            } label: {
                Image(systemName: showConsole ? "terminal.fill" : "terminal")
            }
            Spacer()
            Button { showScripts = true } label: { Image(systemName: "curlybraces") }
        }
        .font(.title3)
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct WebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
