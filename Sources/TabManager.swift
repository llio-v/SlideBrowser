import SwiftUI
import WebKit
import Combine

/// Сохранённое состояние вкладки.
private struct TabState: Codable {
    var id: UUID
    var url: String
    var title: String
}

private struct TabsFile: Codable {
    var tabs: [TabState]
    var selected: UUID?
}

/// Управляет вкладками: создание, закрытие, переключение и восстановление после перезапуска.
@MainActor
final class TabManager: ObservableObject {
    @Published private(set) var tabs: [BrowserModel] = []
    @Published private(set) var currentID: UUID {
        didSet { if didStartLoading { loadIfPending(current) } }
    }
    /// Сайт предложил сохранить пароль — показать вопрос.
    @Published var pendingCredential: CapturedCredential?

    let history: HistoryStore
    let passwords: PasswordManager
    let adBlocker: AdBlocker

    static let homePage = "https://www.google.com"

    private var scripts: [UserScript] = []
    private var didStartLoading = false
    /// Файл со вкладками есть, но iOS не дала его прочитать — тогда не затираем его.
    private var restoreFailed = false
    private var subscriptions: [UUID: AnyCancellable] = [:]
    private var saveWork: DispatchWorkItem?
    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tabs.json")
    }

    var current: BrowserModel {
        tabs.first { $0.id == currentID } ?? tabs[0]
    }

    init(history: HistoryStore, passwords: PasswordManager, adBlocker: AdBlocker) {
        self.history = history
        self.passwords = passwords
        self.adBlocker = adBlocker

        // Восстанавливаем вкладки (пока без загрузки — сначала вернём куки).
        var restored: [(BrowserModel, String)] = []
        var selected: UUID?
        let fileExists = FileManager.default.fileExists(atPath: Self.fileURL.path)
        let data = try? Data(contentsOf: Self.fileURL)
        if fileExists && data == nil { restoreFailed = true }
        if let data, let file = try? JSONDecoder().decode(TabsFile.self, from: data) {
            for t in file.tabs {
                let tab = BrowserModel(id: t.id)
                if !t.url.isEmpty {
                    tab.pendingURL = t.url   // загрузится, когда вкладку откроют
                    tab.title = t.title
                }
                restored.append((tab, t.url))
            }
            selected = file.selected
        }
        if restored.isEmpty {
            restored = [(BrowserModel(), "")]
        }
        // Пустой адрес = стартовая страница, показываем её сразу.
        for (tab, url) in restored where url.isEmpty {
            tab.showsStartPage = true
        }
        currentID = selected.flatMap { id in restored.first { $0.0.id == id }?.0.id } ?? restored[0].0.id

        for (tab, _) in restored { attach(tab) }
        tabs = restored.map { $0.0 }

        // Сначала возвращаем куки (в т.ч. сессионные), потом открываем текущую вкладку.
        // Если iOS долго не отвечает с куки — не ждём больше 1.5 с.
        adBlocker.onChange = { [weak self] in self?.applyAdBlock(reload: true) }
        Task { [weak self] in
            await adBlocker.compile()          // правила блокировки — до первой загрузки
            self?.applyAdBlock(reload: false)
            await CookieKeeper.restore()
            self?.startLoading()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.startLoading()
        }
    }

    /// Применить блокировщик ко всем вкладкам (после включения/выключения или нового исключения).
    private func applyAdBlock(reload: Bool) {
        for tab in tabs { adBlocker.apply(to: tab.webView) }
        if reload, !current.showsStartPage, current.webView.url != nil {
            current.webView.reload()
        }
    }

    private func startLoading() {
        guard !didStartLoading else { return }
        didStartLoading = true
        loadIfPending(current)
    }

    /// Восстановленные вкладки грузятся только когда их открывают — быстрее старт.
    private func loadIfPending(_ tab: BrowserModel) {
        guard let url = tab.pendingURL, tab.webView.url == nil else { return }
        tab.load(url)
    }

    // MARK: - Вкладки

    @discardableResult
    func newTab(url: String? = nil, request: URLRequest? = nil, isPrivate: Bool = false, select: Bool = true) -> BrowserModel {
        let tab = BrowserModel(isPrivate: isPrivate)
        attach(tab)
        tabs.append(tab)
        if let request {
            tab.webView.load(request)
        } else if let url {
            tab.load(url)
        } else {
            tab.showsStartPage = true
        }
        if select { currentID = tab.id }
        scheduleSave()
        return tab
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        currentID = id
        scheduleSave()
    }

    func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: index)
        tab.webView.stopLoading()
        subscriptions[id] = nil
        Thumbnails.delete(id: id)
        if tab.isPrivate && !tabs.contains(where: \.isPrivate) {
            BrowserModel.resetPrivateStore() // закрыта последняя вкладка инкогнито — всё забываем
        }
        if tabs.isEmpty {
            newTab()
            return
        }
        if currentID == id {
            currentID = tabs[min(index, tabs.count - 1)].id
        }
        scheduleSave()
    }

    /// Закрыть все обычные или все вкладки инкогнито.
    func closeAll(isPrivate: Bool) {
        for id in tabs.filter({ $0.isPrivate == isPrivate }).map(\.id) {
            close(id)
        }
    }

    func closeAll() {
        for tab in tabs { tab.webView.stopLoading() }
        tabs.removeAll()
        subscriptions.removeAll()
        Thumbnails.deleteAll()
        BrowserModel.resetPrivateStore()
        newTab()
    }

    func setScripts(_ scripts: [UserScript]) {
        self.scripts = scripts
        for tab in tabs { tab.setScripts(scripts) }
    }

    private func attach(_ tab: BrowserModel) {
        tab.setScripts(scripts)
        adBlocker.apply(to: tab.webView)
        let isPrivate = tab.isPrivate
        tab.onPageLoaded = { [weak self] url, title in
            if !isPrivate { self?.history.add(url: url, title: title) } // инкогнито не пишет историю
        }
        tab.onOpenInNewTab = { [weak self] request in
            self?.newTab(request: request, isPrivate: isPrivate)
        }
        tab.onCredentialCaptured = { [weak self] cred in
            guard let self, !isPrivate else { return } // в инкогнито пароли не предлагаем сохранять
            // Не спрашиваем, если такой пароль уже сохранён.
            if self.passwords.password(host: cred.host, username: cred.username) == cred.password { return }
            self.pendingCredential = cred
        }
        // Сохраняем вкладки, когда меняется адрес или заголовок.
        subscriptions[tab.id] = tab.$pageURL.combineLatest(tab.$title, tab.$showsStartPage)
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleSave() }
    }

    // MARK: - Сохранение

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Сохранить вкладки и куки прямо сейчас (при уходе приложения в фон).
    func saveNow() {
        saveWork?.cancel()
        guard !restoreFailed else { return }
        // Вкладки инкогнито не сохраняются.
        let normal = tabs.filter { !$0.isPrivate }
        let file = TabsFile(
            tabs: normal.map {
                TabState(id: $0.id,
                         // ещё не загруженная вкладка сохраняет прежний адрес, а не пустой
                         url: $0.showsStartPage ? "" : ($0.pageURL?.absoluteString ?? $0.pendingURL ?? ""),
                         title: $0.showsStartPage ? "" : $0.title)
            },
            selected: normal.contains { $0.id == currentID } ? currentID : normal.first?.id
        )
        if let data = try? JSONEncoder().encode(file) {
            try? data.write(to: Self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        Task { await CookieKeeper.save() }
    }
}

/// WKWebView сам хранит постоянные куки, но сессионные (без срока) теряет при перезапуске.
/// Сохраняем все куки в файл и возвращаем их при старте — входы на сайты не слетают.
enum CookieKeeper {
    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cookies.plist")
    }

    @MainActor
    static func save() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        let list: [[String: Any]] = cookies.compactMap { cookie in
            guard let props = cookie.properties else { return nil }
            var dict: [String: Any] = [:]
            for (key, value) in props {
                // В plist можно только строки, числа, даты и т.п.
                if value is String || value is NSNumber || value is Date {
                    dict[key.rawValue] = value
                } else if let url = value as? URL {
                    dict[key.rawValue] = url.absoluteString
                }
            }
            return dict
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @MainActor
    static func restore() async {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let now = Date()
        for dict in list {
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in dict { props[HTTPCookiePropertyKey(k)] = v }
            if let expires = props[.expires] as? Date, expires < now { continue }
            if let cookie = HTTPCookie(properties: props) {
                await store.setCookie(cookie)
            }
        }
    }

    /// Удалить все куки и данные сайтов.
    @MainActor
    static func clearAll() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        try? FileManager.default.removeItem(at: fileURL)
    }
}
