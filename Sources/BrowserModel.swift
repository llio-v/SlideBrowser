import SwiftUI
import WebKit
import Combine

struct ConsoleLine: Identifiable {
    let id = UUID()
    let level: String
    let text: String

    /// Значок строки (системная иконка iOS), nil — без значка.
    var icon: String? {
        switch level {
        case "input": return "chevron.right"
        case "result": return "arrow.turn.down.left"
        case "warn": return "exclamationmark.triangle.fill"
        case "error": return "xmark.octagon.fill"
        default: return nil
        }
    }

    var color: Color {
        switch level {
        case "input": return .blue
        case "result": return .green
        case "warn": return .orange
        case "error": return .red
        default: return .primary
        }
    }
}

@MainActor
final class BrowserModel: NSObject, ObservableObject, Identifiable {
    let id: UUID
    let isPrivate: Bool
    let webView: WKWebView

    /// Общее хранилище для всех вкладок инкогнито: только в памяти, на диск ничего не пишется.
    private(set) static var privateStore = WKWebsiteDataStore.nonPersistent()

    /// Стереть всё, что накопили вкладки инкогнито (куки, кэш, localStorage).
    static func resetPrivateStore() {
        privateStore = WKWebsiteDataStore.nonPersistent()
    }

    @Published var pageURL: URL?
    @Published var title: String = ""
    /// Последний снимок страницы — для карточки во вкладках.
    @Published var snapshot: UIImage?
    /// Показана стартовая страница с ярлыками (вместо сайта).
    @Published var showsStartPage = false
    /// Адрес восстановленной вкладки, которая ещё не загружалась (грузится при открытии).
    var pendingURL: String?
    /// Адрес, к которому мы сами дописали https:// — если не откроется, пробуем http://.
    private var autoHTTPS: URL?
    /// Страница не открылась — показываем свою страницу ошибки, как в Chrome.
    @Published var loadError: LoadError?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var console: [ConsoleLine] = []

    private var scripts: [UserScript] = []

    /// Страница загрузилась — для истории.
    var onPageLoaded: ((URL, String) -> Void)?
    /// Ссылка просит новое окно (target=_blank, window.open).
    var onOpenInNewTab: ((URLRequest) -> Void)?
    /// Пользователь вошёл на сайт — предложить сохранить пароль.
    var onCredentialCaptured: ((CapturedCredential) -> Void)?

    /// Перехватывает console.log/warn/error и ошибки страницы и шлёт их в приложение.
    private let consoleBridge = #"""
    (function () {
      if (window.__slideConsole) return;
      window.__slideConsole = true;
      function fmt(a) {
        if (a === undefined) return 'undefined';
        if (typeof a === 'string') return a;
        if (a instanceof Error) return a.name + ': ' + a.message;
        try { return JSON.stringify(a); } catch (e) { return String(a); }
      }
      function send(level, args) {
        try {
          var msg = Array.prototype.map.call(args, fmt).join(' ');
          window.webkit.messageHandlers.jsConsole.postMessage({ level: level, msg: msg });
        } catch (e) {}
      }
      ['log', 'info', 'warn', 'error', 'debug'].forEach(function (level) {
        var orig = console[level];
        console[level] = function () {
          send(level, arguments);
          if (orig) orig.apply(console, arguments);
        };
      });
      window.addEventListener('error', function (e) {
        send('error', [e.message + ' (' + (e.filename || '') + ':' + (e.lineno || 0) + ')']);
      });
      window.addEventListener('unhandledrejection', function (e) {
        var r = e.reason;
        send('error', ['Unhandled promise: ' + (r && r.message ? r.message : r)]);
      });
    })();
    """#

    init(id: UUID = UUID(), isPrivate: Bool = false) {
        self.id = id
        self.isPrivate = isPrivate
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // Обычные вкладки — постоянное хранилище (куки живут между запусками),
        // инкогнито — временное в памяти.
        config.websiteDataStore = isPrivate ? Self.privateStore : .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true // поиск по странице (как в Safari)
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        self.webView = webView
        super.init()
        if !isPrivate { snapshot = Thumbnails.load(id: id) }

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.configuration.userContentController.add(WeakScriptHandler(self), name: "jsConsole")
        // Пароли перехватываются в изолированном мире: скрипты сайта не видят этот канал и не могут его подделать.
        webView.configuration.userContentController.add(WeakScriptHandler(self),
                                                        contentWorld: .defaultClient,
                                                        name: "slidePasswords")

        webView.publisher(for: \.url).assign(to: &$pageURL)
        webView.publisher(for: \.title).map { $0 ?? "" }.assign(to: &$title)
        webView.publisher(for: \.canGoBack).assign(to: &$canGoBack)
        webView.publisher(for: \.canGoForward).assign(to: &$canGoForward)
        webView.publisher(for: \.isLoading).assign(to: &$isLoading)
        webView.publisher(for: \.estimatedProgress).assign(to: &$progress)

        rebuildUserScripts()
    }

    // MARK: - Навигация

    func load(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // javascript:... в адресной строке — выполнить как букмарклет
        if text.lowercased().hasPrefix("javascript:") {
            let body = String(text.dropFirst("javascript:".count))
            run(body.removingPercentEncoding ?? body)
            return
        }

        let url: URL
        if let parsed = Self.urlFromInput(text) {
            url = parsed.url
            autoHTTPS = parsed.canFallBackToHTTP ? parsed.url : nil
        } else {
            var comps = URLComponents(string: "https://www.google.com/search")!
            comps.queryItems = [URLQueryItem(name: "q", value: text)]
            url = comps.url!
            autoHTTPS = nil
        }
        showsStartPage = false
        loadError = nil
        webView.load(URLRequest(url: url))
    }

    /// Текст из адресной строки или ярлыка → адрес. nil — это не адрес, а поисковый запрос.
    /// canFallBackToHTTP — если по https не откроется, можно попробовать http.
    nonisolated static func urlFromInput(_ input: String) -> (url: URL, canFallBackToHTTP: Bool)? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if let u = URL(string: text), let scheme = u.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme) {
            // Явный https к локальному серверу — разрешаем откат на http
            let local = scheme == "https" && Self.isLocalHost(u.host ?? "")
            return (u, local)
        }
        if let guess = URL(string: "http://" + text), let host = guess.host,
           Self.isLocalHost(host) || guess.port != nil {
            // Локальный сервер (localhost, 192.168.x.x, имя.local, адрес с портом) — по http
            return (guess, false)
        }
        if text.contains("."), let u = URL(string: "https://" + text) {
            return (u, true)
        }
        return nil
    }

    /// Повторить: после ошибки — тот же адрес, иначе обычная перезагрузка.
    func retry() {
        if let error = loadError {
            loadError = nil
            webView.load(URLRequest(url: error.url))
        } else {
            webView.reload()
        }
    }

    /// На странице результатов Google прячет шапку: логотип, меню и «Войти».
    /// Поиск и сами результаты не трогает. Google часто меняет вёрстку, поэтому ищем
    /// элементы по смыслу (ссылка-логотип на /webhp, ссылка входа на accounts.google.com).
    private static let googleHeaderCleanup = #"""
    (function () {
      if (!/(^|\.)google\.[a-z.]+$/.test(location.hostname) || location.pathname !== '/search') return;
      var hiddenRow = null;
      function hideEl(el) { if (el) el.style.setProperty('display', 'none', 'important'); }
      function run() {
        if (hiddenRow && hiddenRow.isConnected) return; // уже спрятано
        var q = document.querySelector('textarea[name=q], input[name=q]');
        var acc = document.querySelector('a[href*="accounts.google.com"]');
        if (!q || !acc) return;
        // Общий контейнер шапки и поиска…
        var common = acc.parentElement;
        while (common && !common.contains(q)) common = common.parentElement;
        if (!common) return;
        // …и в нём строка, где кнопка входа (меню, логотип, «Войти»)
        var row = acc;
        while (row.parentElement && row.parentElement !== common) row = row.parentElement;
        if (row === common || row.contains(q) || row.querySelector('#rso, #search, #center_col')) {
          hideEl(acc);
          return;
        }
        hideEl(row);
        hiddenRow = row;
        // отступ, чтобы поиск не прилипал к адресной строке
        common.style.setProperty('padding-top', '12px', 'important');
      }
      // Срабатывает прямо во время загрузки, до отрисовки — шапка не успевает мелькнуть
      new MutationObserver(run).observe(document, { childList: true, subtree: true });
      document.addEventListener('DOMContentLoaded', run);
    })();
    """#

    /// localhost, IPv4-адрес, *.local / *.lan / *.home
    nonisolated static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home") {
            return true
        }
        let parts = h.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    /// Открыть системную панель поиска по странице.
    func showFind() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func showStartPage() {
        webView.stopLoading()
        showsStartPage = true
    }

    /// Сделать снимок страницы (только видимой вкладки — у скрытых нет окна).
    func captureSnapshot() {
        guard !showsStartPage, webView.window != nil, webView.bounds.width > 0, webView.url != nil else { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: 320)
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self, let image else { return }
            self.snapshot = image
            if !self.isPrivate { Thumbnails.save(image, id: self.id) } // инкогнито — только в памяти
        }
    }

    // MARK: - JavaScript

    /// Выполнить код прямо сейчас на открытой странице.
    func run(_ rawCode: String) {
        let code = rawCode.straightQuotes
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        log("input", code)

        webView.evaluateJavaScript(code) { [weak self] result, error in
            guard let self else { return }
            if let error = error as NSError? {
                if error.domain == WKError.errorDomain,
                   error.code == WKError.Code.javaScriptResultTypeIsUnsupported.rawValue {
                    self.log("result", "(выполнено, результат нельзя показать)")
                } else {
                    let msg = error.userInfo["WKJavaScriptExceptionMessage"] as? String
                        ?? error.localizedDescription
                    self.log("error", msg)
                }
            } else {
                self.log("result", Self.describe(result))
            }
        }
    }

    /// Подставить логин и пароль в форму на открытой странице.
    func fill(username: String, password: String) {
        let js = PasswordScripts.fill(username: username, password: password)
        webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { [weak self] result in
            if case .success(let value) = result, (value as? Bool) == false {
                self?.log("warn", "На странице не найдено поле для пароля")
            }
        }
    }

    /// Обновить автоскрипты. Применяются при следующей загрузке страницы.
    func setScripts(_ scripts: [UserScript]) {
        self.scripts = scripts
        rebuildUserScripts()
    }

    private func rebuildUserScripts() {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: consoleBridge,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: Self.googleHeaderCleanup,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true,
                                       in: .defaultClient))
        ucc.addUserScript(WKUserScript(source: PasswordScripts.capture,
                                       injectionTime: .atDocumentEnd,
                                       forMainFrameOnly: true,
                                       in: .defaultClient))
        for script in scripts where script.enabled {
            ucc.addUserScript(WKUserScript(source: script.injectedSource,
                                           injectionTime: .atDocumentEnd,
                                           forMainFrameOnly: true))
        }
    }

    func log(_ level: String, _ text: String) {
        console.append(ConsoleLine(level: level, text: text))
        if console.count > 500 {
            console.removeFirst(console.count - 500)
        }
    }

    private static func describe(_ value: Any?) -> String {
        guard let value else { return "undefined" }
        if value is NSNull { return "null" }
        if let s = value as? String { return "\"\(s)\"" }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return String(describing: value)
    }

    /// Показать окно поверх всего, пропуская окна, которые сейчас закрываются.
    @discardableResult
    private func present(_ vc: UIViewController) -> Bool {
        guard var top = webView.window?.rootViewController else { return false }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        guard top.viewIfLoaded?.window != nil, !top.isBeingDismissed else { return false }
        top.present(vc, animated: true)
        return true
    }

    private func report(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return } // прерванная загрузка фрейма
        log("error", "Ошибка загрузки: \(ns.localizedDescription)")
    }
}

// MARK: - Сообщения из JS

extension BrowserModel: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if message.name == "slidePasswords" {
            guard let password = body["password"] as? String, !password.isEmpty,
                  let host = message.frameInfo.request.url?.host ?? webView.url?.host else { return }
            let username = body["username"] as? String ?? ""
            onCredentialCaptured?(CapturedCredential(host: PasswordManager.normalize(host),
                                                     username: username,
                                                     password: password))
            return
        }
        log(body["level"] as? String ?? "log", body["msg"] as? String ?? "")
    }
}

/// Прослойка, чтобы WKUserContentController не держал модель сильной ссылкой.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Навигация

extension BrowserModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url {
            onPageLoaded?(url, webView.title ?? "")
        }
        // Снимок для вкладок — чуть позже, когда страница дорисуется.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.captureSnapshot()
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        autoHTTPS = nil
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Сайт без https: мы сами дописали https:// — пробуем http://
        let ns = error as NSError
        let httpsProblems = [NSURLErrorSecureConnectionFailed, NSURLErrorCannotConnectToHost,
                             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
                             NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost]
        if let auto = autoHTTPS, ns.domain == NSURLErrorDomain, httpsProblems.contains(ns.code),
           var comps = URLComponents(url: auto, resolvingAgainstBaseURL: false) {
            autoHTTPS = nil
            comps.scheme = "http"
            if let http = comps.url {
                webView.load(URLRequest(url: http))
                return
            }
        }
        report(error)
        if let failed = ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? webView.url,
           !(ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled),
           !(ns.domain == "WebKitErrorDomain" && ns.code == 102) {
            loadError = LoadError(url: failed, error: ns)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }
}

// MARK: - alert / confirm / prompt и ссылки target=_blank

extension BrowserModel: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            if let open = onOpenInNewTab {
                open(navigationAction.request)
            } else {
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let once = CallOnce<Void>(fallback: ()) { _ in completionHandler() }
        let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in once.call(()) })
        present(alert)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let once = CallOnce<Bool>(fallback: false) { completionHandler($0) }
        let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in once.call(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in once.call(true) })
        present(alert)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let once = CallOnce<String?>(fallback: nil) { completionHandler($0) }
        let alert = UIAlertController(title: frame.request.url?.host, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in once.call(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            once.call(alert?.textFields?.first?.text)
        })
        present(alert)
    }
}

/// WebKit роняет приложение, если ответ на alert/confirm/prompt не был отправлен.
/// Эта обёртка гарантирует ровно один вызов: если окно так и не показалось
/// и было удалено из памяти, отправляется ответ по умолчанию.
final class CallOnce<T> {
    private var handler: ((T) -> Void)?
    private let fallback: T

    init(fallback: T, _ handler: @escaping (T) -> Void) {
        self.fallback = fallback
        self.handler = handler
    }

    func call(_ value: T) {
        let h = handler
        handler = nil
        h?(value)
    }

    deinit {
        handler?(fallback)
    }
}

/// Снимки вкладок на диске (Caches), чтобы карточки были видны и после перезапуска.
enum Thumbnails {
    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func save(_ image: UIImage, id: UUID) {
        guard let data = image.jpegData(compressionQuality: 0.7) else { return }
        try? data.write(to: dir.appendingPathComponent("\(id.uuidString).jpg"), options: .atomic)
    }

    static func load(id: UUID) -> UIImage? {
        UIImage(contentsOfFile: dir.appendingPathComponent("\(id.uuidString).jpg").path)
    }

    static func delete(id: UUID) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id.uuidString).jpg"))
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Ошибка загрузки страницы с понятным текстом.
struct LoadError: Equatable {
    let url: URL
    let code: Int
    let title: String
    let message: String

    init(url: URL, error: NSError) {
        self.url = url
        self.code = error.code
        let local = BrowserModel.isLocalHost(url.host ?? "")
        title = "Не удаётся открыть сайт"
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed):
            message = "Сервер \(url.host ?? "") не найден. Проверь адрес."
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            message = local
                ? "Сервер не отвечает. Проверь, что он запущен и телефон в той же Wi-Fi сети."
                : "Сервер отклонил подключение."
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            message = "Сервер слишком долго не отвечает."
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost):
            message = local
                ? "Нет доступа к локальной сети. Разреши: Настройки → Конфиденциальность и безопасность → Локальная сеть → SlideBrowser."
                : "Нет подключения к интернету."
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed),
             (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted),
             (NSURLErrorDomain, NSURLErrorServerCertificateHasBadDate),
             (NSURLErrorDomain, NSURLErrorServerCertificateHasUnknownRoot),
             (NSURLErrorDomain, NSURLErrorServerCertificateNotYetValid):
            message = "Не удалось установить защищённое соединение (проблема с сертификатом)."
        case (NSURLErrorDomain, NSURLErrorAppTransportSecurityRequiresSecureConnection):
            message = "Сайт требует защищённое соединение."
        default:
            message = error.localizedDescription
        }
    }
}
