import Foundation
import WebKit

/// Блокировщик рекламы на правилах WebKit (WKContentRuleList):
/// реклама и трекеры даже не загружаются, а рекламные блоки на странице скрываются.
@MainActor
final class AdBlocker: ObservableObject {
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            onChange?()
        }
    }

    /// Сайты, где реклама разрешена (если без неё сайт ломается).
    @Published private(set) var exceptions: [String] {
        didSet {
            UserDefaults.standard.set(exceptions, forKey: Self.exceptionsKey)
            Task { await compile(); onChange?() }
        }
    }

    /// Вызывается, когда правила поменялись — TabManager применяет их ко всем вкладкам.
    var onChange: (() -> Void)?

    private(set) var ruleList: WKContentRuleList?

    private static let enabledKey = "adblock.enabled"
    private static let exceptionsKey = "adblock.exceptions"
    private static let identifier = "SlideBrowserAdBlock"

    init() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        exceptions = defaults.stringArray(forKey: Self.exceptionsKey) ?? []
    }

    // MARK: - Исключения

    func isAllowed(on host: String?) -> Bool {
        guard let host else { return false }
        return exceptions.contains(PasswordManager.normalize(host))
    }

    func toggleException(for host: String?) {
        guard let host else { return }
        let h = PasswordManager.normalize(host)
        if let i = exceptions.firstIndex(of: h) {
            exceptions.remove(at: i)
        } else {
            exceptions.append(h)
        }
    }

    // MARK: - Применение к вкладке

    func apply(to webView: WKWebView) {
        let ucc = webView.configuration.userContentController
        ucc.removeAllContentRuleLists()
        if enabled, let ruleList {
            ucc.add(ruleList)
        }
    }

    // MARK: - Компиляция правил

    func compile() async {
        let json = Self.rulesJSON(exceptions: exceptions)
        do {
            ruleList = try await WKContentRuleListStore.default()
                .compileContentRuleList(forIdentifier: Self.identifier, encodedContentRuleList: json)
        } catch {
            ruleList = nil
        }
    }

    // MARK: - Правила

    /// Рекламные сети и трекеры. Блокируются только как сторонние (third-party),
    /// чтобы не ломать сами эти сайты, если зайти на них напрямую.
    private static let blockedDomains = [
        // Google
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
        "pagead2.googlesyndication.com", "googletagservices.com", "google-analytics.com",
        // Крупные сети
        "amazon-adsystem.com", "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "pubmatic.com", "rubiconproject.com", "openx.net", "adform.net", "smartadserver.com",
        "media.net", "casalemedia.com", "advertising.com", "yieldmo.com", "sharethrough.com",
        "teads.tv", "33across.com", "indexww.com", "contextweb.com", "bidswitch.net",
        "adsrvr.org", "mathtag.com", "quantserve.com", "scorecardresearch.com", "moatads.com",
        "zedo.com", "revcontent.com", "mgid.com", "propellerads.com", "popads.net", "popcash.net",
        "adcash.com", "exoclick.com", "juicyads.com", "trafficjunky.net", "hilltopads.net",
        "adsterra.com", "a-ads.com", "bidvertiser.com", "infolinks.com", "buysellads.com",
        "carbonads.net", "adroll.com", "doubleverify.com", "adsafeprotected.com",
        // Соцсети — пиксели слежки
        "connect.facebook.net", "ads-twitter.com", "analytics.tiktok.com", "ads.linkedin.com",
        // Рунет
        "an.yandex.ru", "yandexadexchange.net", "adfox.ru", "ads.adfox.ru", "mc.yandex.ru",
        "ad.mail.ru", "rs.mail.ru", "top-fwz1.mail.ru", "ads.vk.com", "adriver.ru",
        "begun.ru", "directadvert.ru", "relap.io", "smi2.ru", "lentainform.com", "marketgid.com",
        // Трекеры
        "hotjar.com", "mouseflow.com", "crazyegg.com", "clarity.ms", "mixpanel.com",
        "segment.io", "amplitude.com", "branch.io", "adjust.com", "appsflyer.com"
    ]

    /// Типичные рекламные блоки на страницах.
    private static let hiddenSelectors = [
        "ins.adsbygoogle", ".adsbygoogle", "[id^=\"google_ads_iframe\"]", "[id^=\"div-gpt-ad\"]",
        "[data-ad-slot]", "[data-google-query-id]", "amp-ad", "amp-embed[type=\"taboola\"]",
        ".ad-slot", ".adslot", ".ad-banner", ".banner-ad", ".advertisement", ".ad-container",
        "[id^=\"taboola-\"]", ".trc_related_container", ".OUTBRAIN", "[data-widget-id^=\"AR_\"]",
        "[id^=\"yandex_rtb\"]", "[id^=\"adfox_\"]", ".ya-partner", "[id^=\"mgid\"]"
    ]

    private static let googleDomains = [
        "*google.com", "*google.ru", "*google.lt", "*google.de", "*google.co.uk", "*google.com.ua", "*google.by"
    ]

    static func rulesJSON(exceptions: [String]) -> String {
        var rules: [[String: Any]] = []

        for domain in blockedDomains {
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            rules.append([
                "trigger": [
                    "url-filter": "^https?://([^/]+\\.)?\(escaped)[/:?]",
                    "load-type": ["third-party"]
                ],
                "action": ["type": "block"]
            ])
        }

        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": ["type": "css-display-none", "selector": hiddenSelectors.joined(separator: ", ")]
        ])

        // Спонсорские результаты в поиске Google
        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": googleDomains],
            "action": ["type": "css-display-none", "selector": "#tads, #tadsb, #bottomads, [data-text-ad]"]
        ])

        // Исключения — в конце: отменяют всё выше на этих сайтах
        if !exceptions.isEmpty {
            rules.append([
                "trigger": ["url-filter": ".*", "if-domain": exceptions.map { "*" + $0 }],
                "action": ["type": "ignore-previous-rules"]
            ])
        }

        let data = (try? JSONSerialization.data(withJSONObject: rules)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
