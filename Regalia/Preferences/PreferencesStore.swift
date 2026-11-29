import Foundation

struct PreferencesStore {
    var textURLTemplate: String { UserDefaults.standard.string(forKey: "textURLTemplate") ?? "https://www.google.com/search?q={q}" }
    var aiModeURLTemplate: String { UserDefaults.standard.string(forKey: "aiModeURLTemplate") ?? "https://www.google.com/search?udm=50&q={q}" }
    var lensEntryURL: String { UserDefaults.standard.string(forKey: "lensEntryURL") ?? "https://lens.google.com/" }
}
