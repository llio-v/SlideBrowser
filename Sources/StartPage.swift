import SwiftUI

// MARK: - Ярлыки

struct Shortcut: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var url: String
}

/// Ярлыки сайтов на стартовой странице (как плитки в Chrome). Хранятся в файле.
@MainActor
final class ShortcutStore: ObservableObject {
    @Published var items: [Shortcut] = [] {
        didSet { save() }
    }

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("shortcuts.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = try? JSONDecoder().decode([Shortcut].self, from: data) {
            items = decoded
        } else {
            items = [
                Shortcut(title: "Google", url: "https://www.google.com"),
                Shortcut(title: "YouTube", url: "https://www.youtube.com"),
                Shortcut(title: "GitHub", url: "https://github.com"),
                Shortcut(title: "Википедия", url: "https://ru.wikipedia.org")
            ]
        }
    }

    private static func key(_ url: String) -> String {
        var s = url.lowercased()
        for p in ["https://", "http://", "www."] where s.hasPrefix(p) { s.removeFirst(p.count) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func item(for url: String) -> Shortcut? {
        let k = Self.key(url)
        return items.first { Self.key($0.url) == k }
    }

    func add(title: String, url: String) {
        guard item(for: url) == nil else { return }
        items.append(Shortcut(title: title, url: url))
    }

    func rename(_ id: UUID, to title: String) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].title = title }
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

// MARK: - Область страницы: сайт или стартовая страница

struct PageArea: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var shortcuts: ShortcutStore
    var onOpenInNewTab: (String) -> Void

    var body: some View {
        ZStack {
            WebView(webView: browser.webView)
            if let error = browser.loadError, !browser.showsStartPage {
                ErrorPageView(error: error) { browser.retry() }
            }
            if browser.showsStartPage {
                StartPageView(browser: browser, shortcuts: shortcuts,
                              onOpenInNewTab: onOpenInNewTab)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Стартовая страница

struct StartPageView: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var shortcuts: ShortcutStore
    var onOpenInNewTab: (String) -> Void

    @State private var query = ""
    @State private var showAdd = false
    @State private var renaming: Shortcut?
    @State private var newName = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                header
                searchField
                shortcutsCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 70)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .sheet(isPresented: $showAdd) {
            AddShortcutView(store: shortcuts)
        }
        .alert("Переименовать", isPresented: Binding(get: { renaming != nil },
                                                     set: { if !$0 { renaming = nil } })) {
            TextField("Название", text: $newName)
            Button("Готово") {
                if let r = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                    shortcuts.rename(r.id, to: newName)
                }
                renaming = nil
            }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
    }

    /// Надпись в стиле иконки: светлый текст + сиреневый квадрат-точка.
    private var header: some View {
        VStack(spacing: 10) {
            if browser.isPrivate {
                Image(systemName: "theatermasks.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.purple)
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(browser.isPrivate ? "Инкогнито" : "SlideBrowser")
                    .font(.system(size: 36, weight: .medium))
                    .tracking(-0.5)
                    .foregroundStyle(.primary)
                Rectangle()
                    .fill(Color(red: 0.62, green: 0.67, blue: 0.96))
                    .frame(width: 9, height: 9)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Запрос в Google или URL", text: $query)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit {
                    browser.load(query)
                    query = ""
                }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }

    private var shortcutsCard: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(shortcuts.items) { item in
                Button {
                    browser.load(item.url)
                } label: {
                    VStack(spacing: 7) {
                        SiteIcon(url: item.url, title: item.title, size: 52)
                        Text(item.title)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { onOpenInNewTab(item.url) } label: {
                        Label("Открыть в новой вкладке", systemImage: "plus.square.on.square")
                    }
                    Button {
                        newName = item.title
                        renaming = item
                    } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }
                    Button(role: .destructive) { shortcuts.remove(item.id) } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                }
            }

            Button { showAdd = true } label: {
                VStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.title2.weight(.medium))
                        .frame(width: 52, height: 52)
                        .background(Color(.tertiarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    Text("Добавить")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 10)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

}

// MARK: - Иконка сайта (favicon, а если её нет — первая буква)

struct SiteIcon: View {
    let url: String
    let title: String
    var size: CGFloat = 44

    private var host: String { URL(string: url)?.host ?? url }

    var body: some View {
        AsyncImage(url: URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=128")) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.2)
                    .frame(width: size, height: size)
                    .background(Color(.tertiarySystemFill))
            } else {
                letter
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
    }

    private var letter: some View {
        let source = title.isEmpty ? host : title
        return Text(String(source.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.gray)
    }
}

// MARK: - Добавить ярлык вручную

struct AddShortcutView: View {
    @ObservedObject var store: ShortcutStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var url = ""

    private var normalizedURL: String {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return BrowserModel.urlFromInput(s)?.url.absoluteString ?? ("https://" + s)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title)
                TextField("Адрес, например youtube.com", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle("Новый ярлык")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        let name = title.trimmingCharacters(in: .whitespaces)
                        store.add(title: name.isEmpty ? (URL(string: normalizedURL)?.host ?? url) : name,
                                  url: normalizedURL)
                        dismiss()
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Страница ошибки (как в Chrome)

struct ErrorPageView: View {
    let error: LoadError
    var onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text(error.title)
                    .font(.title2.bold())
                Text(error.url.host ?? error.url.absoluteString)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(error.message)
                    .font(.body)
                Text("Код ошибки: \(error.code)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(action: onRetry) {
                    Text("Повторить")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
            .padding(24)
            .padding(.top, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemBackground))
    }
}
