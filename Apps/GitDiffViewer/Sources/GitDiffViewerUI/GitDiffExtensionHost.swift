package import DiffComparison
internal import DiffGit
internal import DiffTextKit
internal import Foundation
public import SwiftUI

/// Opaque, long-lived runtime shared across all Sunset extension scenes (`"pane"` and `"settings"`) inside one
/// `GitDiffSunsetExtension.appex` process.
public final class GitDiffHostRuntime {
    let services: AppServices

    public init() {
        self.services = AppServices()
    }

    public func shutdown() async {
        _ = await services.shutdownSequence().run()
    }
}

/// Embeddable SwiftUI pane view hosting the full `GitDiffViewer` comparison engine inside an external host
/// such as a Sunset ExtensionKit `"pane"` scene.
public struct GitDiffEmbeddedPaneView: View {
    public let runtime: GitDiffHostRuntime
    public let state: [String: String]
    public let fallbackDirectory: String?
    public let onTitleChange: ((String, String?) -> Void)?
    public let onPersistState: (([String: String]) -> Void)?
    public let onOpenFileInHost: ((String) -> Void)?
    public let onSendToAsk: ((String, String?, String?) -> Void)?
    public let onStatusChange: ((String?, String?) -> Void)?

    @State private var settings: ViewerSettings
    @State private var model: DiffViewerModel
    @State private var recents = RecentComparisons()
    @State private var textBackend = TextBackendKind.developerDefault()
    @State private var hasStarted = false

    public init(
        runtime: GitDiffHostRuntime,
        state: [String: String] = [:],
        fallbackDirectory: String? = nil,
        onTitleChange: ((String, String?) -> Void)? = nil,
        onPersistState: (([String: String]) -> Void)? = nil,
        onOpenFileInHost: ((String) -> Void)? = nil,
        onSendToAsk: ((String, String?, String?) -> Void)? = nil,
        onStatusChange: ((String?, String?) -> Void)? = nil
    ) {
        self.runtime = runtime
        self.state = state
        self.fallbackDirectory = fallbackDirectory
        self.onTitleChange = onTitleChange
        self.onPersistState = onPersistState
        self.onOpenFileInHost = onOpenFileInHost
        self.onSendToAsk = onSendToAsk
        self.onStatusChange = onStatusChange
        let windowSettings = ViewerSettings()
        _settings = State(initialValue: windowSettings)
        _model = State(
            initialValue: DiffViewerModel(
                settings: windowSettings,
                reader: runtime.services.loader,
                history: CommitHistory(runner: runtime.services.runner)
            )
        )
    }

    private var resolvedConfiguration: LaunchConfiguration? {
        Self.configuration(from: state, fallbackDirectory: fallbackDirectory)
    }

    private var selectedAbsoluteFilePath: String? {
        guard let rel = model.selectedPath, !rel.isEmpty else { return nil }
        if rel.hasPrefix("/") { return rel }
        return model.currentProjectRoot?.appending(path: rel).path
    }

    private var changedFileCount: Int {
        Set(model.comparison.leftEntries.keys).union(model.comparison.rightEntries.keys).count
    }

    public var body: some View {
        let services = runtime.services
        VStack(spacing: 0) {
            if onOpenFileInHost != nil || onSendToAsk != nil {
                hostActionStrip
                Divider()
            }
            ContentView(settings: settings, model: model)
        }
        .environment(\.diffTextBackend, textBackend)
        .environment(services.repositoryTrust)
        .repositoryTrustPrompt(services.repositoryTrust)
        .onChange(of: model.windowTitle, initial: true) { _, title in
            onTitleChange?(title, model.currentProjectRoot?.path)
        }
        .onChange(of: model.currentProjectRoot, initial: true) { _, root in
            guard let root else { return }
            settings.adoptProject(ProjectIdentity(root: root))
            onTitleChange?(model.windowTitle, root.path)
            onStatusChange?("\(root.lastPathComponent) (\(changedFileCount))", "arrow.left.arrow.right.square")
        }
        .onChange(of: changedFileCount) { _, count in
            let repoName = model.currentProjectRoot?.lastPathComponent ?? "Git Diff"
            onStatusChange?("\(repoName) (\(count))", "arrow.left.arrow.right.square")
        }
        .onChange(of: model.currentConfiguration) { _, current in
            guard let current else { return }
            recents.record(current)
            onPersistState?(Self.encodeState(current))
        }
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            services.attachAll(to: model, settings: settings)
            if let initial = resolvedConfiguration {
                model.start(initial)
                recents.record(initial)
            }
        }
        .onChange(of: resolvedConfiguration) { _, next in
            guard hasStarted, let next, next != model.currentConfiguration else { return }
            model.start(next)
            recents.record(next)
        }
        .onDisappear {
            onStatusChange?(nil, nil)
        }
        .task {
            model.hoverDocs?.sdkProvider = await services.sdkHoverProvider()
        }
    }

    private var hostActionStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.left.arrow.right.square")
                .foregroundStyle(.secondary)
            Text(model.currentProjectRoot?.lastPathComponent ?? "Git Diff")
                .font(.caption.weight(.medium))
            if changedFileCount > 0 {
                Text("\(changedFileCount) changed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let path = selectedAbsoluteFilePath, let onOpenFileInHost {
                Button {
                    onOpenFileInHost(path)
                } label: {
                    Label("Open in Split", systemImage: "rectangle.split.2x1")
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            if let onSendToAsk {
                Button {
                    let target = model.selectedPath ?? model.currentProjectRoot?.lastPathComponent ?? "repository"
                    let prompt = "Review the Git diff for \(target) and flag any bugs, security issues, or regressions."
                    onSendToAsk(prompt, "Git Diff: \(target)", model.currentProjectRoot?.path)
                } label: {
                    Label("Ask about Diff", systemImage: "sparkles")
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    package static func configuration(from state: [String: String], fallbackDirectory: String?) -> LaunchConfiguration?
    {
        if let patch = state["patch"], !patch.isEmpty {
            return .patch(URL(filePath: patch))
        }
        if let left = state["left"], let right = state["right"], !left.isEmpty, !right.isEmpty {
            return .files(left: URL(filePath: left), right: URL(filePath: right))
        }
        let repoPath = state["repo"] ?? state["directory"] ?? fallbackDirectory
        guard let repoPath, !repoPath.isEmpty else { return nil }
        return .repository(
            URL(filePath: repoPath, directoryHint: .isDirectory),
            leftRef: state["leftRef"] ?? "HEAD",
            rightRef: state["rightRef"]
        )
    }

    package static func encodeState(_ configuration: LaunchConfiguration) -> [String: String] {
        switch configuration {
            case .repository(let url, let leftRef, let rightRef):
                var state: [String: String] = ["repo": url.path, "leftRef": leftRef]
                if let rightRef { state["rightRef"] = rightRef }
                return state
            case .files(let left, let right):
                return ["left": left.path, "right": right.path]
            case .patch(let url):
                return ["patch": url.path]
        }
    }
}

/// Embeddable SwiftUI settings view hosting `GitDiffViewer`'s full Settings UI inside Sunset Settings (`"settings"` scene).
public struct GitDiffEmbeddedSettingsView: View {
    public let runtime: GitDiffHostRuntime
    @State private var settings = ViewerSettings()

    public init(runtime: GitDiffHostRuntime) {
        self.runtime = runtime
    }

    public var body: some View {
        SettingsView(
            settings: settings,
            runner: runtime.services.runner,
            discovery: runtime.services.toolDiscovery
        )
        .environment(runtime.services.repositoryTrust)
    }
}

/// Package-scoped facade over the standalone app's Welcome, Comparison, Settings, and Develop commands.
package enum GitDiffAppScenes {
    package static func makeWelcomeView(recents: RecentComparisons, services: AppServices) -> some View {
        WelcomeView(
            recents: recents,
            reader: services.loader,
            allowances: services.configurationAllowances
        )
        .background(
            WindowTabbingConfigurator { window in window.tabbingMode = .disallowed }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }

    package static func makeComparisonWindow(
        configuration: LaunchConfiguration,
        recents: RecentComparisons,
        services: AppServices
    ) -> some View {
        ComparisonWindow(
            configuration: configuration,
            recents: recents,
            reader: services.loader,
            services: services
        )
        .frame(minWidth: 900, minHeight: 600)
        .repositoryTrustPrompt(services.repositoryTrust)
        .environment(services.repositoryTrust)
    }

    package static func makeSettingsView(settings: ViewerSettings, services: AppServices) -> some View {
        SettingsView(
            settings: settings,
            runner: services.runner,
            discovery: services.toolDiscovery
        )
        .environment(services.repositoryTrust)
    }

    package static var developCommands: some Commands {
        DevelopCommands()
    }

    package static var comparisonWindowID: String { WindowID.comparison }
    package static var welcomeWindowID: String { WindowID.welcome }
}
