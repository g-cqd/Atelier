import ExtensionFoundation
import ExtensionKit
import Foundation
import GitDiffViewerUI
import SunsetExtensionKit
import SwiftUI

/// ExtensionKit entry point exposing Atelier's `GitDiffViewer` as a native Sunset extension.
///
/// Provides two live scenes hosted inside Sunset:
/// - `"pane"`: full interactive `GitDiffEmbeddedPaneView` (CoreText/TextKit 2 diff viewer, file explorer, LSP
///   diagnostics, commit history) with state persistence and active terminal CWD discovery.
/// - `"settings"`: `GitDiffEmbeddedSettingsView` embedded directly inside Sunset Settings ▸ Extensions ▸ Git Diff.
@main
struct GitDiffSunsetExtension: SunsetPaneAppExtension {
    static let manifest = SunsetExtensionManifest(
        id: "atelier.git-diff",
        displayName: "Git Diff",
        summary: "High-performance Git diff, commit review, and static-analysis viewer from Atelier.",
        version: "1.0.0",
        symbol: "arrow.left.arrow.right.square",
        paneKinds: [
            .init(
                kind: "atelier.git-diff",
                displayName: "Git Diff",
                symbol: "arrow.left.arrow.right.square",
                newTabTitle: "New Git Diff",
                supportsDirectory: true
            )
        ],
        hasSettings: true,
        settingsKeywords: ["git", "diff", "patch", "intraline", "atelier", "diagnostics", "lsp"],
        hasSidebar: false,
        commands: [
            .init(
                id: "open-active-repo",
                title: "Open Git Diff for Current Folder",
                subtitle: "Inspect Git changes in the active terminal's repository",
                symbol: "arrow.left.arrow.right.square",
                defaultShortcut: "cmd+shift+g"
            )
        ],
        fileHandlers: [
            .init(
                paneKind: "atelier.git-diff",
                extensions: ["diff", "patch"],
                filenames: [".git"],
                handlesDirectories: true
            )
        ],
        requestedScopes: [
            .uiPane, .uiSettings, .uiTheme, .uiDialogs, .storageOwn,
            .commandsRegister, .shortcutsRegister, .filesHandlers,
            .terminalCwdRead, .workspaceManage, .statusItem, .askBridge
        ]
    )

    @AppExtensionPoint.Bind
    var extensionPoint: AppExtensionPoint {
        #if SUNSET_DEV_HOST
            AppExtensionPoint.Identifier(host: "studio.aemi.sunset.dev", name: "sunset-pane")
        #else
            AppExtensionPoint.Identifier(host: "studio.aemi.sunset", name: "sunset-pane")
        #endif
    }

    @MainActor
    private enum Shared {
        static let runtime = GitDiffHostRuntime()
        static let manifestBridge = SunsetExtensionBridge(manifest: GitDiffSunsetExtension.manifest)
        static let paneBridge = SunsetExtensionBridge(manifest: GitDiffSunsetExtension.manifest)
        static let settingsBridge = SunsetExtensionBridge(manifest: GitDiffSunsetExtension.manifest)
    }

    var configuration: AppExtensionSceneConfiguration {
        MainActor.assumeIsolated {
            AppExtensionSceneConfiguration(
                GitDiffExtensionScenes(
                    runtime: Shared.runtime,
                    paneBridge: Shared.paneBridge,
                    settingsBridge: Shared.settingsBridge
                ),
                configuration: SunsetManifestConfiguration(bridge: Shared.manifestBridge)
            )
        }
    }
}

private struct GitDiffExtensionScenes: AppExtensionScene {
    let runtime: GitDiffHostRuntime
    let paneBridge: SunsetExtensionBridge
    let settingsBridge: SunsetExtensionBridge

    @AppExtensionSceneBuilder
    var body: some AppExtensionScene {
        PrimitiveAppExtensionScene(id: SunsetExtensionPointID.paneSceneID) {
            GitDiffPaneRootView(runtime: runtime, bridge: paneBridge)
        } onConnection: { connection in
            paneBridge.accept(connection: connection)
        }

        PrimitiveAppExtensionScene(id: SunsetExtensionPointID.settingsSceneID) {
            GitDiffSettingsRootView(runtime: runtime, bridge: settingsBridge)
        } onConnection: { connection in
            settingsBridge.accept(connection: connection)
        }
    }
}

@MainActor
private struct GitDiffSettingsRootView: View {
    let runtime: GitDiffHostRuntime
    let bridge: SunsetExtensionBridge

    var body: some View {
        GitDiffEmbeddedSettingsView(runtime: runtime)
            .frame(minWidth: 520, minHeight: 420)
            .preferredColorScheme(bridge.theme.isDark ? .dark : .light)
    }
}

@MainActor
private struct GitDiffPaneRootView: View {
    let runtime: GitDiffHostRuntime
    let bridge: SunsetExtensionBridge
    @State private var session: SunsetPaneSession
    @State private var resolvedDirectory: String?

    init(runtime: GitDiffHostRuntime, bridge: SunsetExtensionBridge) {
        self.runtime = runtime
        self.bridge = bridge
        _session = State(initialValue: bridge.claimSession())
    }

    var body: some View {
        GitDiffEmbeddedPaneView(
            runtime: runtime,
            state: session.state,
            fallbackDirectory: resolvedDirectory ?? session.initialDirectory,
            onTitleChange: { title, projectRoot in
                session.updateMetadata(
                    SunsetPaneMetadata(
                        title: title.isEmpty ? "Git Diff" : title,
                        detail: projectRoot.map { URL(filePath: $0).lastPathComponent },
                        symbol: "arrow.left.arrow.right.square",
                        searchTerms: ["git", "diff", title, projectRoot ?? ""].filter { !$0.isEmpty },
                        activeDirectory: projectRoot
                    )
                )
            },
            onPersistState: { newState in
                session.persistState(newState)
            },
            onOpenFileInHost: { absolutePath in
                Task { _ = await session.openFileInSunset(absolutePath, split: true) }
            },
            onSendToAsk: { prompt, contextTitle, workingDir in
                Task {
                    _ = await session.send(
                        .sendToAsk(prompt: prompt, contextTitle: contextTitle, workingDirectory: workingDir)
                    )
                }
            },
            onStatusChange: { text, symbol in
                Task {
                    _ = await session.send(
                        .updateStatusItem(text: text, symbol: symbol, tooltip: "Active Git Diff pane")
                    )
                }
            }
        )
        .preferredColorScheme(session.theme.isDark ? .dark : .light)
        .task(id: session.sessionID) {
            if session.state["repo"] == nil && session.state["directory"] == nil && session.initialDirectory == nil {
                resolvedDirectory = await session.activeTerminalDirectory()
            }
        }
        .onAppear {
            session.onCommand = { commandID, _ in
                guard commandID == "open-active-repo" else { return }
                Task { @MainActor in
                    if let dir = await session.activeTerminalDirectory() {
                        resolvedDirectory = dir
                        session.persistState(["repo": dir, "leftRef": "HEAD"])
                    }
                }
            }
        }
        .onDisappear {
            bridge.releaseSession(session)
        }
    }
}
