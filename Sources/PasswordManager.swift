import Foundation
import Security
import LocalAuthentication

struct CapturedCredential: Identifiable, Equatable {
    var id: String { host + "|" + username }
    let host: String
    let username: String
    let password: String
}

struct SavedLogin: Identifiable, Hashable {
    var id: String { host + "|" + username }
    let host: String
    let username: String
}

/// Пароли хранятся в связке ключей iOS (Keychain) — зашифрованы системой, только на этом устройстве.
@MainActor
final class PasswordManager: ObservableObject {
    @Published private(set) var logins: [SavedLogin] = []

    private let label = "SlideBrowser"

    init() { reload() }

    /// "www.Example.com" → "example.com"
    nonisolated static func normalize(_ host: String) -> String {
        var h = host.lowercased()
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    func logins(for host: String?) -> [SavedLogin] {
        guard let host else { return [] }
        let h = Self.normalize(host)
        return logins.filter { $0.host == h }
    }

    func reload() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrLabel as String: label,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else {
            logins = []
            return
        }
        logins = items.compactMap { item in
            guard let host = item[kSecAttrServer as String] as? String else { return nil }
            return SavedLogin(host: host, username: item[kSecAttrAccount as String] as? String ?? "")
        }
        .sorted { ($0.host, $0.username) < ($1.host, $1.username) }
    }

    func password(host: String, username: String) -> String? {
        var query = baseQuery(host: host, username: username)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(host: String, username: String, password: String) {
        let host = Self.normalize(host)
        let data = Data(password.utf8)
        let query = baseQuery(host: host, username: username)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
        reload()
    }

    func delete(_ login: SavedLogin) {
        SecItemDelete(baseQuery(host: login.host, username: login.username) as CFDictionary)
        reload()
    }

    private func baseQuery(host: String, username: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrLabel as String: label,
            kSecAttrServer as String: Self.normalize(host),
            kSecAttrAccount as String: username
        ]
    }

    /// Face ID / Touch ID / код-пароль перед показом паролей.
    /// Если на устройстве нет ни кода, ни биометрии — защитить нечем, пропускаем.
    static func authenticate() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                  localizedReason: "Показать сохранённые пароли")) ?? false
    }
}

/// JS для перехвата входа и автозаполнения. Работает в изолированном мире (.defaultClient):
/// DOM общий со страницей, но её скрипты не видят ни этот код, ни пароли.
enum PasswordScripts {
    static let capture = #"""
    (function () {
      if (window.__slidePw) return;
      window.__slidePw = true;
      function isText(i) {
        var t = (i.type || 'text').toLowerCase();
        return t === 'text' || t === 'email' || t === 'tel';
      }
      function creds() {
        var pw = Array.prototype.filter.call(document.querySelectorAll('input[type=password]'), function (i) { return i.value; });
        if (!pw.length) return null;
        var p = pw[0];
        var root = p.form || document;
        var user = '';
        Array.prototype.forEach.call(root.querySelectorAll('input'), function (i) {
          if (isText(i) && i.value && (i.compareDocumentPosition(p) & Node.DOCUMENT_POSITION_FOLLOWING)) user = i.value;
        });
        return { username: user, password: p.value };
      }
      var last = null;
      function report() {
        var c = creds();
        if (!c) return;
        var key = c.username + '\u0000' + c.password;
        if (key === last) return;
        last = key;
        window.webkit.messageHandlers.slidePasswords.postMessage(c);
      }
      document.addEventListener('submit', report, true);
      document.addEventListener('click', function (e) {
        var t = e.target;
        if (t && t.closest && t.closest('button, input[type=submit], input[type=button], [role=button]')) setTimeout(report, 0);
      }, true);
      document.addEventListener('keydown', function (e) {
        if (e.key === 'Enter' && e.target && e.target.tagName === 'INPUT') report();
      }, true);
      window.addEventListener('pagehide', report);
    })();
    """#

    static func fill(username: String, password: String) -> String {
        """
        (function (u, p) {
          function setVal(el, v) {
            var d = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
            d.set.call(el, v);
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          }
          function isText(i) {
            var t = (i.type || 'text').toLowerCase();
            return (t === 'text' || t === 'email' || t === 'tel') && i.offsetParent !== null;
          }
          var pw = document.querySelector('input[type=password]');
          var root = (pw && pw.form) || document;
          var userEl = null;
          var inputs = Array.prototype.filter.call(root.querySelectorAll('input'), isText);
          if (pw) {
            inputs.forEach(function (i) { if (i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING) userEl = i; });
          }
          if (!userEl) userEl = document.querySelector('input[autocomplete=username], input[type=email]') || inputs[0] || null;
          if (userEl && u) setVal(userEl, u);
          if (pw) setVal(pw, p);
          return !!(pw || userEl);
        })(\(UserScript.jsString(username)), \(UserScript.jsString(password)));
        """
    }
}
