import Foundation

enum L10n {
    static let options: [(code: String, name: String)] = [
        ("en", "English"), ("ko", "한국어"), ("zh-Hans", "简体中文"),
        ("zh-Hant", "繁體中文"), ("ja", "日本語"), ("es", "Español")
    ]

    static let preferenceKey = "BlinkNoteLanguage"
    static let selectedLanguage = UserDefaults.standard.string(forKey: preferenceKey)
    static let language = resolve(selected: selectedLanguage, system: Locale.preferredLanguages.first)

    static func resolve(selected: String?, system: String?) -> String {
        if let selected, options.contains(where: { $0.code == selected }) { return selected }
        let components = (system ?? "").lowercased().split { $0 == "-" || $0 == "_" }
        switch components.first {
        case "ko": return "ko"
        case "ja": return "ja"
        case "es": return "es"
        case "zh":
            if components.contains("hans") { return "zh-Hans" }
            if components.contains("hant") || components.contains(where: { ["tw", "hk", "mo"].contains($0) }) {
                return "zh-Hant"
            }
            return "zh-Hans"
        default: return "en"
        }
    }

    private static let resources: Bundle = {
        #if BLINKNOTE_TESTS
        if let path = ProcessInfo.processInfo.environment["BLINKNOTE_TEST_BUNDLE"],
           let bundle = Bundle(path: path) { return bundle }
        #endif
        return .main
    }()

    static func text(_ key: String) -> String {
        text(key, language: language)
    }

    static func text(_ key: String, language: String) -> String {
        for code in [language, "en"] {
            if let url = resources.url(forResource: code, withExtension: "lproj"),
               let bundle = Bundle(url: url) {
                let value = bundle.localizedString(forKey: key, value: nil, table: nil)
                if value != key { return value }
            }
        }
        return key
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
}
