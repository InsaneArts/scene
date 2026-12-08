import Foundation
import SceneEngine
import SceneFoundation

public struct ChromeAccentIntegration: Integration {
    public let id = ChromeAccentPreferences.integrationID
    public let displayName = "Google Chrome accent"
    public let kind = IntegrationKind.tool
    public static let bundleID = ChromeAccentPreferences.bundleID
    public init() {}

    public func detect(_ env: SceneEnvironment, _ services: SystemServices) async -> Detection {
        guard let app = env.locateApp(Self.bundleID) else { return .notInstalled() }
        var detection = Detection(installed: true, version: Processes.appVersion(at: app),
                                  support: .experimental(tested: false), liveUpdate: false)
        let root = env.path("Library/Application Support/Google/Chrome").resolvingSymlinksInPath()
        guard let data = FileOps.read(root.appendingPathComponent("Local State")),
              let state = try? JSONCDocument(text: String(decoding: data, as: UTF8.self)) else {
            detection.setup = .blocked("Open Google Chrome once to set up a profile.")
            return detection
        }
        let profile: String
        switch state.value(at: ["profile", "last_used"]) {
        case .string(let name): profile = name
        case nil: profile = "Default"
        default: profile = ""
        }
        guard !profile.isEmpty, profile != ".", profile != "..", !profile.contains("/"), !profile.utf8.contains(0) else {
            detection.setup = .blocked("Could not find Chrome's last-used profile.")
            return detection
        }
        let url = root.appendingPathComponent(profile).appendingPathComponent("Preferences")
        guard url.resolvingSymlinksInPath().path == url.path, ChromeAccentPreferences.color(in: url) != nil else {
            detection.setup = .blocked("Choose a custom color in Chrome's Appearance for the last-used profile first.")
            return detection
        }
        detection.detail = Operation.tilde(url.path)
        detection.context = ["preferences": url.path]
        if ChromeAccentPreferences.isRunning(services) {
            detection.setup = .blocked(ChromeAccentPreferences.quitMessage)
        } else if !FileOps.isWritable(url) {
            detection.setup = .blocked("Chrome's profile preferences are read-only.")
        }
        return detection
    }

    public func plan(_ request: ApplyRequest, _ detection: Detection, _ env: SceneEnvironment) throws -> IntegrationPlan {
        guard let path = detection.context["preferences"] else { return IntegrationPlan() }
        let color = request.current.interface.accent
        let argb = 0xff00_0000 | UInt32(color.r) << 16 | UInt32(color.g) << 8 | UInt32(color.b)
        return IntegrationPlan(operations: [.setChromeAccent(path: path, color: Int32(bitPattern: argb))],
                               notes: ["Scene changes only the custom accent of Chrome's last-used profile while Chrome is closed."])
    }

    public func verify(_ plan: IntegrationPlan, _ detection: Detection, _ env: SceneEnvironment, _ services: SystemServices) async -> Verification {
        for case let .setChromeAccent(path, color) in plan.operations {
            guard ChromeAccentPreferences.color(in: URL(fileURLWithPath: path)) == color else {
                return .mismatch("Could not read back the Chrome accent color")
            }
        }
        return .matches
    }
}
