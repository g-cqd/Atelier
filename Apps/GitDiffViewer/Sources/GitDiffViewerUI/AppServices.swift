internal import AemiRuntime
package import AppKit
package import AtelierDiagnostics
package import AtelierLSP
internal import AtelierProcess
package import DiffComparison
internal import DiffCore
package import DiffGit
internal import DiffRendering
internal import DiffTextKit
package import Foundation
package import SwiftUI
package import UniformTypeIdentifiers

/// Command-line options. Paths are passed as `-key value` pairs because AppKit opens positional arguments as
/// documents, which makes SwiftUI skip the main window.
package enum LaunchOptions {
    package static var left: URL? { url(forKey: "left") }
    package static var right: URL? { url(forKey: "right") }
    package static var repository: URL? { url(forKey: "repo") }
    package static var patch: URL? { url(forKey: "patch") }

    /// Whether the command line names something to compare, in which case the welcome window stays out of the way.
    package static var hasArguments: Bool {
        patch != nil || (left != nil && right != nil) || repository != nil || leftRef != nil || rightRef != nil
    }

    package static var configuration: LaunchConfiguration {
        if let patch { return .patch(patch) }
        if let left, let right { return .files(left: left, right: right) }
        let repository =
            self.repository ?? URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
        return .repository(repository, leftRef: leftRef ?? "HEAD", rightRef: rightRef)
    }
    package static var leftRef: String? { UserDefaults.standard.string(forKey: "leftRef") }
    package static var rightRef: String? { UserDefaults.standard.string(forKey: "rightRef") }

    private static func url(forKey key: String) -> URL? {
        guard let path = UserDefaults.standard.string(forKey: key) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return URL(filePath: path, directoryHint: isDirectory.boolValue ? .isDirectory : .notDirectory)
    }
}

/// Applies the shared ``ViewerSettings``' appearance app-wide, following ``AppearancePrecedence``.
package final class AppearanceApplier {
    private let settings: ViewerSettings

    package init(settings: ViewerSettings) {
        self.settings = settings
        apply()
        settings.addObserver(self) { [weak self] change in
            guard change == .appearance || change == .palette else { return }
            self?.apply()
        }
    }

    private func apply() {
        NSApplication.shared.appearance = Self.resolvedAppearance(
            explicit: settings.appearanceScheme,
            matchesTheme: settings.matchesThemeAppearance,
            themeLuminance: settings.themePath.flatMap(XcodeThemeLibrary.theme(at:))?.backgroundLuminance
        )
    }

    package static func resolvedAppearance(
        explicit: AppearanceScheme,
        matchesTheme: Bool,
        themeLuminance: Double?
    ) -> NSAppearance? {
        let themeIsDark = themeLuminance.map { $0 < AppearancePrecedence.darkLuminanceThreshold }
        let resolved = AppearancePrecedence.resolve(
            explicit: explicit,
            matchesTheme: matchesTheme,
            themeIsDark: themeIsDark
        )
        return resolved.nsAppearance
    }
}

extension AppearanceScheme {
    fileprivate var nsAppearance: NSAppearance? {
        switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// What the app or Sunset extension owns for its whole life: the pool git runs on, the loader, diagnostics, and LSP.
package final class AppServices {
    let pool = BlockingOffloadPool(width: 4)
    package let runner: InterruptibleProcessRunner
    package let loader: SourceLoader

    let diagnosticsPool = BlockingOffloadPool(width: 2)
    package let diagnosticsRunner: InterruptibleProcessRunner
    package let toolDiscovery: ToolDiscovery
    package let diagnosticsEngine: DiagnosticsEngine
    package let repositoryTrust = RepositoryTrust()
    package let configurationAllowances = RepositoryConfigurationAllowances()
    package let languageServerPolicy: LanguageServerPolicy
    package let lspRegistry: LanguageServerRegistry
    package let sdkHoverTier: SDKHoverTier
    package let grammarColor = GrammarColorServices.bundled(cacheDirectory: GrammarColorServices.defaultCacheDirectory)

    package init() {
        runner = InterruptibleProcessRunner(base: HardenedProcessRunner(pool: pool))
        loader = SourceLoader(runner: runner, pool: pool)

        diagnosticsRunner = InterruptibleProcessRunner(base: HardenedProcessRunner(pool: diagnosticsPool))
        toolDiscovery = ToolDiscovery(
            runner: diagnosticsRunner,
            bundledDirectory: Bundle.main.bundleURL.appending(path: "Contents/Helpers")
        )
        diagnosticsEngine = DiagnosticsEngine(runner: diagnosticsRunner, discovery: toolDiscovery)

        let policy = LanguageServerPolicy(
            trust: repositoryTrust,
            locate: LanguageServerPolicy.locate(with: toolDiscovery),
            environment: LanguageServerPolicy.environment(with: toolDiscovery)
        )
        languageServerPolicy = policy
        let registry = LanguageServerRegistry(
            admits: { root, server in await policy.admitsSession(at: root, server: server) },
            makeConfiguration: { root, server in await policy.configuration(forRoot: root, server: server) }
        )
        lspRegistry = registry
        policy.stopSessionsOnRevocation(in: registry)
        let sdkRunner = diagnosticsRunner
        sdkHoverTier = SDKHoverTier {
            await policy.resolveSDKTier { platform in await SDKLocation.locate(platform, runner: sdkRunner) }
        }
    }

    package func attachAll(to model: DiffViewerModel, settings: ViewerSettings) {
        model.attachDiagnostics(engine: diagnosticsEngine, settings: settings)
        model.attachSideAnalysis(trust: repositoryTrust, runner: runner)
        model.attachHoverDocs(lspRegistry: lspRegistry, trust: repositoryTrust)
        model.attachGrammarColor(grammarColor)
        model.attachFreshness()
    }

    package func sdkHoverProvider() async -> SDKDocumentationProvider? {
        await sdkHoverTier.provider()
    }

    package func shutdownSequence() -> ShutdownSequence {
        let (runner, diagnosticsRunner, pool, diagnosticsPool) = (runner, diagnosticsRunner, pool, diagnosticsPool)
        let (registry, sdkHoverTier, grammarColor) = (lspRegistry, sdkHoverTier, grammarColor)
        return ShutdownSequence(
            interruptDiagnostics: { diagnosticsRunner.interruptAll() },
            interruptGitWork: { runner.interruptAll() },
            drainLanguageServers: {
                await registry.shutdownAll()
                await sdkHoverTier.shutdown()
            },
            shutdownPools: {
                grammarColor?.shutdown()
                diagnosticsPool.shutdown()
                pool.shutdown()
            }
        )
    }
}

/// File ▸ Welcome to Git Diff Viewer, the way Xcode brings its welcome window back.
package struct WelcomeCommand: View {
    package static let title = "Welcome to Git Diff Viewer"
    @Environment(\.openWindow) private var openWindow

    package init() {}

    package var body: some View {
        Button(Self.title) { openWindow(id: WindowID.welcome) }
            .keyboardShortcut("1", modifiers: [.shift, .command])
    }
}

package enum PatchOpenPanel {
    package static let contentTypes: [UTType] = [
        UTType(filenameExtension: "patch"), UTType(filenameExtension: "diff"), .plainText
    ]
    .compactMap { $0 }

    package static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = contentTypes
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a unified diff or git patch"
        return panel.runModal() == .OK ? panel.url : nil
    }

    package static func isPatch(_ url: URL) -> Bool {
        ["patch", "diff"].contains(url.pathExtension.lowercased())
    }
}
