import SwiftUI
import WebKit

struct BrowserView: View {
    @StateObject private var browser = BrowserModel()
    @StateObject private var store = ScriptStore()

    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var showConsole = false
    @State private var showScripts = false

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            WebView(webView: browser.webView)
            if showConsole {
                Divider()
                ConsoleView(browser: browser)
                    .frame(height: 280)
            }
            Divider()
            bottomBar
        }
        .sheet(isPresented: $showScripts) {
            ScriptsView(store: store, browser: browser) {
                showScripts = false
                showConsole = true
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
                withAnimation { showConsole.toggle() }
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
