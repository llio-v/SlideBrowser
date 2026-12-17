import Foundation

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: String
    var title: String
    var date: Date
}

/// История посещений, хранится в файле между запусками.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = [] // новые сверху

    private let limit = 2000
    private var saveWork: DispatchWorkItem?
    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }()

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = decoded
        }
    }

    func add(url: URL, title: String) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let urlString = url.absoluteString
        // Перезагрузка той же страницы — просто обновляем запись.
        if let first = entries.first, first.url == urlString {
            entries[0].title = title.isEmpty ? first.title : title
            entries[0].date = Date()
        } else {
            entries.insert(HistoryEntry(url: urlString, title: title, date: Date()), at: 0)
            if entries.count > limit { entries.removeLast(entries.count - limit) }
        }
        scheduleSave()
    }

    func delete(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        scheduleSave()
    }

    func clear() {
        entries.removeAll()
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
