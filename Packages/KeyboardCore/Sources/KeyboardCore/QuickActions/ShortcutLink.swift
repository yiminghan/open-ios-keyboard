import Foundation

/// Runs a shortcut through the Shortcuts app, the only way iOS lets another app do it.
public enum ShortcutLink {
    /// Opens the Shortcuts app.
    public static let app = URL(string: "shortcuts://")!

    public static func run(name: String, input: String = "") -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [URLQueryItem(name: "name", value: name)]
        if !input.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "input", value: "text"))
            components.queryItems?.append(URLQueryItem(name: "text", value: input))
        }
        // `URLComponents` leaves “+” alone, which reads back as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}
