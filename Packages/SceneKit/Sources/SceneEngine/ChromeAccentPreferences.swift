import Foundation
import SceneFoundation

/// the built-in Chrome custom color, stored as a signed ARGB integer
public enum ChromeAccentPreferences {
    public static let bundleID = "com.google.Chrome"
    public static let integrationID = "chrome-accent"
    public static let quitMessage = "Quit Google Chrome before changing its accent color."
    private static let colorKey = ["browser", "theme", "user_color2"]

    public static func isRunning(_ services: SystemServices) -> Bool {
        !services.processes(bundleID: bundleID).isEmpty || !services.processes(named: "Google Chrome").isEmpty
    }

    public static func color(in url: URL) -> Int32? {
        guard let data = FileOps.read(url), let document = try? read(data) else { return nil }
        return color(in: document)
    }

    static func setColor(_ newColor: Int32, expected: Int32, in url: URL, services: SystemServices) throws {
        guard !isRunning(services) else { throw SceneError.failed(quitMessage) }
        guard url.path == url.resolvingSymlinksInPath().path, let original = FileOps.read(url) else { throw SceneError.failed("Could not read the Chrome profile") }
        var document = try read(original)
        guard color(in: document) == expected,
              try document.replaceExisting(.number(Double(newColor)), at: colorKey) else {
            throw SceneError.failed("The Chrome profile's custom color changed. Check Chrome and try again.")
        }
        guard Data(document.text.utf8) != original else { return }
        guard !isRunning(services) else { throw SceneError.failed(quitMessage) }
        guard FileOps.read(url) == original else { throw SceneError.failed("Chrome's preferences changed during the update. Try again.") }
        try FileOps.write(document.text, to: url)
    }

    private static func read(_ data: Data) throws -> JSONCDocument {
        guard let text = String(data: data, encoding: .utf8) else { throw SceneError.failed("Chrome's preferences are not UTF-8") }
        return try JSONCDocument(text: text)
    }

    private static func color(in document: JSONCDocument) -> Int32? {
        guard document.value(at: ["extensions", "theme", "id"]) == .string("user_color_theme_id"),
              case .number(let value)? = document.value(at: colorKey),
              let color = Int32(exactly: value), UInt32(bitPattern: color) >> 24 == 255 else { return nil }
        return color
    }
}
