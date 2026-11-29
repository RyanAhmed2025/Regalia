import Foundation

/// Classifies where the web view actually ended up.
enum GooglePage: Equatable {
    case textResults(query: String)
    case visualResults(query: String?)
    case consent
    case challenge
    case other

    static func classify(_ url: URL) -> GooglePage {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "https",
              let host = c.host?.lowercased(),
              // google.com, google.co.in, google.com.au, google.de, with known subdomains
              host.range(of: #"^((www|lens|consent)\.)?google\.(com|[a-z]{2}|(co|com)\.[a-z]{2})$"#,
                         options: .regularExpression) != nil
        else { return .other }

        if host.hasPrefix("consent.") { return .consent }
        if c.path.hasPrefix("/sorry") { return .challenge }
        guard c.path == "/search" else { return .other }

        // Google form encoding uses "+" for spaces; URLComponents does not decode it.
        var items: [String: String] = [:]
        for item in c.percentEncodedQueryItems ?? [] {
            let raw = (item.value ?? "").replacingOccurrences(of: "+", with: " ")
            items[item.name] = raw.removingPercentEncoding ?? raw
        }
        let query = items["q"].flatMap { $0.isEmpty ? nil : $0 }

        // Lens uses its own /search route for uploaded image results and often
        // carries an opaque image token instead of a q parameter.
        if host.hasPrefix("lens."), c.path == "/search" {
            return .visualResults(query: query)
        }

        // Visual markers. Confirm against the URLs you log on a live run.
        let isVisual = items["vsrid"] != nil
            || ["un", "mu"].contains(items["lns_mode"] ?? "")
            || ["24", "26"].contains(items["udm"] ?? "")
        if isVisual { return .visualResults(query: query) }
        if let query { return .textResults(query: query) }
        return .other
    }

    static func sameQuery(_ a: String?, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return a.map { norm($0) == norm(b) } ?? false
    }
}
