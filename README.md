# SlideBrowser для iOS

Браузер на WKWebView, в котором можно вставлять JavaScript в страницы.

## Что умеет

- Адресная строка: URL, поиск в Google или `javascript:код` (как букмарклет).
- **Консоль** (кнопка терминала): ввёл JS → ▶ → код выполняется на открытой странице, результат и ошибки видны сразу. Сюда же падают `console.log/warn/error` страницы и необработанные ошибки.
- **Скрипты** (кнопка `{ }`): сохраняешь скрипты с шаблоном адреса, и включённые сами вставляются при каждой загрузке подходящей страницы (как Tampermonkey).
  - `*` — все сайты
  - `youtube.com` — все адреса, где есть этот текст
  - `*://*.example.com/*` — шаблон со звёздочками
- Работают `alert` / `confirm` / `prompt`, ссылки `target=_blank`, свайпы назад/вперёд.
- В редакторе кода выключены «умные» кавычки iOS, чтобы JS не ломался.

## Сборка без Mac (через GitHub)

1. Залей проект в репозиторий на GitHub (workflow лежит в `.github/workflows/build.yml`).
2. Открой вкладку **Actions** → workflow **Build IPA** запустится сам (или нажми *Run workflow*).
3. Через пару минут готовые файлы появятся в **Releases** (справа на странице репозитория): `SlideBrowser.ipa` для айфона и `SlideBrowser-simulator.zip` для appetize.io (загружать как есть, не распаковывая).

## Установка на iPhone с Windows

1. Поставь [Sideloadly](https://sideloadly.io) и iTunes (версию с сайта Apple, не из Microsoft Store).
2. Подключи iPhone кабелем, перетащи `SlideBrowser.ipa` в Sideloadly, введи Apple ID → Start.
3. На iPhone: Настройки → Основные → VPN и управление устройством → доверять своему Apple ID.
4. На iOS 16+ включи **Режим разработчика** (Настройки → Конфиденциальность и безопасность).

С бесплатным Apple ID приложение работает 7 дней, потом нужно переподписать через Sideloadly (данные сохраняются).

## Если есть Mac

```
brew install xcodegen
xcodegen generate
open SlideBrowser.xcodeproj
```

Выбери свою команду в Signing & Capabilities и запусти на устройстве.
