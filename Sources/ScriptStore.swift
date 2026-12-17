import Foundation

/// Пользовательский скрипт, который автоматически вставляется в подходящие страницы.
struct UserScript: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    /// "*" — все страницы; "youtube.com" — адреса, содержащие текст;
    /// "*://*.example.com/*" — шаблон со звёздочками.
    var match: String
    var code: String
    var enabled: Bool = true

    /// Шаблон адреса → регулярное выражение.
    var regexPattern: String {
        let p = match.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty || p == "*" { return ".*" }
        let special = "\\^$.|?+()[]{}/"
        let escaped = p.map { ch -> String in
            if ch == "*" { return ".*" }
            return special.contains(ch) ? "\\" + String(ch) : String(ch)
        }.joined()
        // Без звёздочек — ищем подстроку, со звёздочками — сравниваем весь адрес.
        return p.contains("*") ? "^" + escaped + "$" : escaped
    }

    /// Код, который реально вставляется в страницу: проверка адреса + защита от ошибок.
    var injectedSource: String {
        """
        (function () {
          try { if (!new RegExp(\(Self.jsString(regexPattern)), "i").test(location.href)) return; } catch (e) { return; }
          try {
        \(code.straightQuotes)
          } catch (e) {
            console.error(\(Self.jsString("[" + name + "] ")) + (e && e.message ? e.message : e));
          }
        })();
        """
    }

    static func jsString(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
final class ScriptStore: ObservableObject {
    @Published var scripts: [UserScript] = [] {
        didSet { save() }
    }

    private let fileURL: URL

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("scripts.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([UserScript].self, from: data) {
            scripts = decoded
        } else {
            scripts = [
                UserScript(name: "Пример: лог в консоль",
                           match: "*",
                           code: "console.log('Скрипт работает на', location.href);",
                           enabled: false),
                UserScript(name: "Пример: тёмная тема",
                           match: "*",
                           code: "document.documentElement.style.filter = 'invert(1) hue-rotate(180deg)';",
                           enabled: false)
            ]
        }
    }

    func upsert(_ script: UserScript) {
        if let i = scripts.firstIndex(where: { $0.id == script.id }) {
            scripts[i] = script
        } else {
            scripts.append(script)
        }
    }

    func toggle(_ id: UUID) {
        if let i = scripts.firstIndex(where: { $0.id == id }) {
            scripts[i].enabled.toggle()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(scripts) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

extension String {
    /// Клавиатура iOS любит заменять кавычки на «умные» — JS от этого ломается.
    var straightQuotes: String {
        self.replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }
}
