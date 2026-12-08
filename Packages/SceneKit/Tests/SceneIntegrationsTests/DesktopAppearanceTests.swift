import Foundation
import SceneEngine
import SceneFoundation
import SceneIntegrations
import SceneThemes
import SceneTestSupport
import Testing

@Suite("Desktop appearance integrations")
struct DesktopAppearanceTests {
    private static let codexConfig = ".codex/config.toml"
    private static let chromeRoot = "Library/Application Support/Google/Chrome/"
    private static let chromeProfile = chromeRoot + "Profile 1/Preferences"
    private static let chromePreferences = """
        {"untouched":9007199254740993,"browser":{"theme":{"color_scheme2":2,"color_variant2":1,"user_color2":-16774913},"other":"é"},"extensions":{"theme":{"id":"user_color_theme_id"}},"ntp":{"background":"keep.png"}}
        """

    @Test func codexAppliesOnlyThemeColorsAndRestoresWithoutOverwritingLaterEdits() async throws {
        let home = try FixtureHome()
        let app = try home.fakeApp("ChatGPT", version: "26.1201")
        let integration = CodexDesktopIntegration(configHome: nil)
        let env = SceneEnvironment(home: home.url, locateApp: { $0 == CodexDesktopIntegration.bundleID ? app : nil }, locateExecutable: { _ in nil })
        let original = """
            [desktop]
            appearanceTheme = "system"
            appearanceDarkCodeThemeId = "codex"

            [desktop.appearanceDarkChromeTheme]
            surface = "#161616"
            ink = "#efefef"
            accent = "#cc9966"
            opaqueWindows = true

            [desktop.appearanceDarkChromeTheme.fonts]
            ui = "Inter"

            [desktop.appearanceDarkChromeTheme.semanticColors]
            diffAdded = "#00ff00"
            diffRemoved = "#ff0000"
            skill = "#bebefe"

            [features]
            memories = true

            """
        try home.write(Self.codexConfig, original)
        let services = FakeServices()
        services.running = [CodexDesktopIntegration.bundleID: [1234]]
        let engine = Engine(env: env, services: services, integrations: [integration])
        let request = ApplyRequest(theme: try Fixtures.theme("catppuccin"), mode: .system, systemIsDark: true)
        let report = await engine.apply(request, planned: await engine.plan(request, detections: await engine.detectAll()), selected: [integration.id])
        guard case .appliedRestartNeeded? = report.results.first?.outcome else { Issue.record("Expected Codex to need reopening"); return }

        let applied = try #require(home.read(Self.codexConfig))
        let config = KeyValueDocument(text: applied)
        for appearance in Appearance.allCases {
            let variant = try #require(request.theme.variants[appearance])
            let name = appearance == .dark ? "Dark" : "Light"
            let table = "desktop.appearance\(name)ChromeTheme"
            #expect(config.value(forKey: table + ".surface") == KeyValueDocument.quoted(variant.interface.background.hex))
            #expect(config.value(forKey: table + ".ink") == KeyValueDocument.quoted(variant.interface.foreground.hex))
            #expect(config.value(forKey: table + ".accent") == KeyValueDocument.quoted(variant.interface.accent.hex))
            #expect(config.value(forKey: table + ".semanticColors.diffAdded") == KeyValueDocument.quoted(variant.interface.success.hex))
            #expect(config.value(forKey: table + ".semanticColors.diffRemoved") == KeyValueDocument.quoted(variant.interface.error.hex))
        }
        #expect(config.value(forKey: "desktop.appearanceTheme") == "\"system\"")
        #expect(config.value(forKey: "desktop.appearanceDarkCodeThemeId") == "\"codex\"")
        #expect(config.value(forKey: "desktop.appearanceDarkChromeTheme.fonts.ui") == "\"Inter\"")
        #expect(config.value(forKey: "desktop.appearanceDarkChromeTheme.opaqueWindows") == "true")
        #expect(config.value(forKey: "desktop.appearanceDarkChromeTheme.semanticColors.skill") == "\"#bebefe\"")
        var edited = config
        edited.set("\"#222222\"", forKey: "accent", inTable: "desktop.appearanceDarkChromeTheme")
        edited.set("false", forKey: "memories", inTable: "features")
        try home.write(Self.codexConfig, edited.text)
        _ = await engine.restoreOriginal()
        let restored = KeyValueDocument(text: try #require(home.read(Self.codexConfig)))
        #expect(restored.keys == KeyValueDocument(text: original).keys)
        #expect(restored.value(forKey: "desktop.appearanceDarkChromeTheme.surface") == "\"#161616\"")
        #expect(restored.value(forKey: "desktop.appearanceDarkChromeTheme.accent") == "\"#222222\"")
        #expect(restored.value(forKey: "features.memories") == "false")
        #expect(services.calls.isEmpty)
    }

    @Test func codexSingleLookSupportsDottedKeysAndSkipsConflictingInlineTables() async throws {
        let home = try FixtureHome()
        let app = try home.fakeApp("ChatGPT", version: "26.1201")
        let integration = CodexDesktopIntegration(configHome: nil)
        let env = SceneEnvironment(home: home.url, locateApp: { _ in app }, locateExecutable: { _ in nil })
        let engine = Engine(env: env, services: FakeServices(), integrations: [integration])
        var theme = try Fixtures.theme("catppuccin")
        theme.variants[.light] = nil
        let request = ApplyRequest(theme: theme, mode: .system, systemIsDark: true)
        let dotted = """
            [desktop]
            appearanceDarkChromeTheme.surface = "#161616"
            appearanceDarkChromeTheme.semanticColors.skill = "#bebefe"
            """
        try home.write(Self.codexConfig, dotted)
        let plan = await engine.plan(request, detections: await engine.detectAll())
        #expect(plan.first?.plan?.operations.count == 5)
        let report = await engine.apply(request, planned: plan, selected: [integration.id])
        #expect(report.results.first?.outcome == .applied)
        let applied = try #require(home.read(Self.codexConfig))
        #expect(!applied.contains("[desktop.appearanceDarkChromeTheme"))
        #expect(!applied.contains("appearanceLightChromeTheme"))
        #expect(applied.contains("appearanceDarkChromeTheme.semanticColors.diffAdded ="))
        _ = await engine.restoreOriginal()
        #expect(home.read(Self.codexConfig) == dotted)

        let inline = "[desktop]\nappearanceDarkChromeTheme = { surface = \"#161616\" }\n"
        try home.write(Self.codexConfig, inline)
        let unsupported = await engine.plan(request, detections: await engine.detectAll())
        #expect(unsupported.first?.plan == nil)
        _ = await engine.apply(request, planned: unsupported, selected: [integration.id])
        #expect(home.read(Self.codexConfig) == inline)
    }

    @Test func undoingACodexLookRestoresPreviouslyManagedColors() async throws {
        let home = try FixtureHome()
        let app = try home.fakeApp("ChatGPT", version: "26.1201")
        let integration = CodexDesktopIntegration(configHome: nil)
        let env = SceneEnvironment(home: home.url, locateApp: { _ in app }, locateExecutable: { _ in nil })
        let engine = Engine(env: env, services: FakeServices(), integrations: [integration])
        let first = try Fixtures.theme("catppuccin")
        let darkOnly = try Fixtures.theme("blueprint")
        #expect(darkOnly.availableAppearances == [.dark])

        let original = "[desktop.appearanceLightChromeTheme]\naccent = \"#123456\"\n"
        try home.write(Self.codexConfig, original)
        for theme in [first, darkOnly] {
            let request = ApplyRequest(theme: theme, mode: .system, systemIsDark: true)
            let planned = await engine.plan(request, detections: await engine.detectAll())
            let report = await engine.apply(request, planned: planned, selected: [integration.id])
            #expect(report.results.first?.outcome == .applied)
        }
        let lightAccent = "desktop.appearanceLightChromeTheme.accent"
        let dark = KeyValueDocument(text: try #require(home.read(Self.codexConfig)))
        #expect(dark.value(forKey: lightAccent) == "\"#123456\"")

        _ = await engine.undo(resolveTheme: { id, _ in id == first.id ? first : nil }, systemIsDark: true)
        let restored = KeyValueDocument(text: try #require(home.read(Self.codexConfig)))
        let accent = try #require(first.variants[.light]?.interface.accent.hex)
        #expect(restored.value(forKey: lightAccent) == KeyValueDocument.quoted(accent))
    }

    @Test func chromeReplacesOneNumberAndUndoWaitsUntilBrowserQuits() async throws {
        let home = try FixtureHome()
        let app = try home.fakeApp("Google Chrome", version: "153.0")
        let integration = ChromeAccentIntegration()
        let env = SceneEnvironment(home: home.url, locateApp: { $0 == ChromeAccentIntegration.bundleID ? app : nil }, locateExecutable: { _ in nil })
        try home.write(Self.chromeRoot + "Local State", #"{"profile":{"last_used":"Profile 1"}}"#)
        try home.write(Self.chromeRoot + "Default/Preferences", Self.chromePreferences)
        try home.write(Self.chromeProfile, Self.chromePreferences)
        let services = FakeServices()
        let engine = Engine(env: env, services: services, integrations: [integration])
        let request = ApplyRequest(theme: try Fixtures.theme("catppuccin"), mode: .dark, systemIsDark: true)
        let plan = await engine.plan(request, detections: await engine.detectAll())
        let plannedOperation = try #require(plan.first?.plan?.operations.first)
        guard case .setChromeAccent(_, let color) = plannedOperation else { Issue.record("Expected a Chrome accent change"); return }

        services.running = [ChromeAccentIntegration.bundleID: [1234]]
        let rejected = await engine.apply(request, planned: plan, selected: [integration.id])
        guard case .failed? = rejected.results.first?.outcome else { Issue.record("Expected apply to refuse to write while Chrome runs"); return }
        #expect(home.read(Self.chromeProfile) == Self.chromePreferences)
        #expect(await engine.ledgerEntries().isEmpty)

        services.running = [:]
        let applied = await engine.apply(request, planned: plan, selected: [integration.id])
        #expect(applied.results.first?.outcome == .applied)
        let expected = Self.chromePreferences.replacingOccurrences(of: "-16774913", with: String(color))
        #expect(home.read(Self.chromeProfile) == expected)
        #expect(home.read(Self.chromeRoot + "Default/Preferences") == Self.chromePreferences)

        services.running = [ChromeAccentIntegration.bundleID: [1234]]
        let blocked = await engine.undo(resolveTheme: { _, _ in nil }, systemIsDark: true)
        guard case .needsAction? = blocked?.results.first?.outcome else { Issue.record("Expected Undo to wait for Chrome"); return }
        #expect(await engine.history().count == 1)
        let restoreWhileOpen = await engine.restoreOriginal(only: [integration.id])
        #expect(restoreWhileOpen.first?.result.hasPrefix("Could not restore") == true)
        #expect(home.read(Self.chromeProfile) == expected)
        #expect(await engine.ledgerEntries().count == 1)

        services.running = [:]
        _ = await engine.undo(resolveTheme: { _, _ in nil }, systemIsDark: true)
        #expect(home.read(Self.chromeProfile) == Self.chromePreferences)
        #expect(await engine.ledgerEntries().isEmpty)
    }

    @Test func chromeKeepsANewerUserColorAndRejectsAnExtensionTheme() async throws {
        let home = try FixtureHome()
        let app = try home.fakeApp("Google Chrome", version: "153.0")
        let integration = ChromeAccentIntegration()
        let env = SceneEnvironment(home: home.url, locateApp: { _ in app }, locateExecutable: { _ in nil })
        try home.write(Self.chromeRoot + "Local State", #"{"profile":{"last_used":"Profile 1"}}"#)
        let extensionTheme = Self.chromePreferences.replacingOccurrences(of: "user_color_theme_id", with: "extension-theme-id")
        try home.write(Self.chromeProfile, extensionTheme)
        let engine = Engine(env: env, services: FakeServices(), integrations: [integration])
        let request = ApplyRequest(theme: try Fixtures.theme("catppuccin"), mode: .light, systemIsDark: false)
        let unsupported = await engine.plan(request, detections: await engine.detectAll())
        #expect(unsupported.first?.plan == nil)
        _ = await engine.apply(request, planned: unsupported, selected: [integration.id])
        #expect(home.read(Self.chromeProfile) == extensionTheme)

        try home.write(Self.chromeProfile, Self.chromePreferences)
        let applied = await engine.apply(request, planned: await engine.plan(request, detections: await engine.detectAll()), selected: [integration.id])
        #expect(applied.results.first?.outcome == .applied)
        let edited = Self.chromePreferences.replacingOccurrences(of: "-16774913", with: "-16777000")
        try home.write(Self.chromeProfile, edited)
        let restored = await engine.restoreOriginal()
        #expect(restored.first?.keptUserChange == true)
        #expect(home.read(Self.chromeProfile) == edited)
    }
}
