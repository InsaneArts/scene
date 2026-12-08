import Foundation
import SceneEngine
import SceneFoundation
import SceneThemes

public struct CodexDesktopIntegration: Integration {
    public let id = "codex-desktop"
    public let displayName = "Codex Desktop"
    public let kind = IntegrationKind.tool
    public static let bundleID = "com.openai.codex"
    private let configHome: URL?

    public init(configHome: URL? = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }) {
        self.configHome = configHome
    }

    public func detect(_ env: SceneEnvironment, _ services: SystemServices) async -> Detection {
        guard let app = env.locateApp(Self.bundleID) else { return .notInstalled() }
        let config = (configHome ?? env.path(".codex")).appendingPathComponent("config.toml")
        let detail = Operation.tilde(config.path)
        let setup: SetupState
        if !FileOps.isWritable(config) {
            setup = .blocked("\(detail) is read-only.")
        } else if let problem = Self.configProblem(config) {
            setup = .blocked(problem)
        } else {
            setup = .ready
        }
        return Detection(installed: true, version: Processes.appVersion(at: app), detail: detail, support: .experimental(tested: false),
                         setup: setup, context: ["config": config.path], liveUpdate: false)
    }

    public func plan(_ request: ApplyRequest, _ detection: Detection, _ env: SceneEnvironment) throws -> IntegrationPlan {
        guard let path = detection.context["config"] else { return IntegrationPlan() }
        if let problem = Self.configProblem(URL(fileURLWithPath: path)) { throw SceneError.failed(problem) }

        let operations: [Operation] = Appearance.allCases.flatMap { appearance -> [Operation] in
            guard let variant = request.theme.variants[appearance] else { return [] }
            let table = Self.themeTable(appearance)
            let colors = variant.interface
            let settings = [
                (table, "surface", colors.background), (table, "ink", colors.foreground), (table, "accent", colors.accent),
                (table + ".semanticColors", "diffAdded", colors.success), (table + ".semanticColors", "diffRemoved", colors.error),
            ]
            return settings.map { table, key, color in
                .setConfigValue(path: path, table: table, key: key, value: KeyValueDocument.quoted(color.hex))
            }
        }
        return IntegrationPlan(operations: operations,
                               notes: ["Codex keeps its appearance mode, fonts, and code theme. Reopen Codex if it is running."],
                               restoresUnplannedResources: true)
    }

    public func reload(_ detection: Detection, _ env: SceneEnvironment, _ services: SystemServices) async -> ReloadResult {
        services.processes(bundleID: Self.bundleID).isEmpty ? .notRunning : .needsRestart("Quit and reopen Codex to load the new colors.")
    }

    public func verify(_ plan: IntegrationPlan, _ detection: Detection, _ env: SceneEnvironment, _ services: SystemServices) async -> Verification {
        guard let path = detection.context["config"],
              let data = FileOps.read(URL(fileURLWithPath: path)) else { return .mismatch("Could not read the Codex configuration") }
        let document = KeyValueDocument(text: String(decoding: data, as: UTF8.self))
        for case let .setConfigValue(_, table?, key, value) in plan.operations {
            guard document.value(forKey: table + "." + key) == value else { return .mismatch("Codex did not save \(key)") }
        }
        return .matches
    }

    private static func themeTable(_ appearance: Appearance) -> String {
        appearance == .dark ? "desktop.appearanceDarkChromeTheme" : "desktop.appearanceLightChromeTheme"
    }

    private static func configProblem(_ config: URL) -> String? {
        guard FileOps.exists(config) else { return nil }
        guard let data = FileOps.read(config), let text = String(data: data, encoding: .utf8) else {
            return "Could not read the Codex configuration."
        }
        let document = KeyValueDocument(text: text)
        let tables = ["desktop"] + Appearance.allCases.flatMap { [themeTable($0), themeTable($0) + ".semanticColors"] }
        guard !tables.contains(where: { document.value(forKey: $0) != nil }) else {
            return "Codex’s appearance settings use inline TOML tables. Use separate tables to let Scene edit individual colors."
        }
        return nil
    }
}
