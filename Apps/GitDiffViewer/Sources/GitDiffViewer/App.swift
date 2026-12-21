import AppKit
import AtelierProcess
import DiffComparison
import Foundation
import GitDiffViewerUI
import SwiftUI

@main
struct GitDiffViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: ViewerSettings
    @State private var recents = RecentComparisons()
    /// Keeps the app's appearance in sync with the settings; `@State` so one instance outlives every `body` pass.
    @State private var appearanceApplier: AppearanceApplier

    init() {
        let settings = ViewerSettings()
        _settings = State(initialValue: settings)
        _appearanceApplier = State(initialValue: AppearanceApplier(settings: settings))
    }

    var body: some Scene {
        Window("Welcome to Git Diff Viewer", id: GitDiffAppScenes.welcomeWindowID) {
            GitDiffAppScenes.makeWelcomeView(recents: recents, services: appDelegate.services)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(LaunchOptions.hasArguments ? .suppressed : .presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                OpenPatchCommand()
                WelcomeCommand()
            }
            SidebarCommands()
            GitDiffAppScenes.developCommands
        }

        WindowGroup(id: GitDiffAppScenes.comparisonWindowID, for: LaunchConfiguration.self) { $configuration in
            GitDiffAppScenes.makeComparisonWindow(
                configuration: configuration ?? LaunchOptions.configuration,
                recents: recents,
                services: appDelegate.services
            )
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1400, height: 900)
        .defaultLaunchBehavior(LaunchOptions.hasArguments ? .suppressed : .presented)
        .restorationBehavior(.disabled)

        Settings {
            GitDiffAppScenes.makeSettingsView(settings: settings, services: appDelegate.services)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let services = AppServices()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let sequence = services.shutdownSequence()
        Task { @MainActor in
            let outcome = await sequence.run()
            if outcome == .timedOut { PhaseTrace.log("quitting before every shutdown step finished") }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc func newWindowForTab(_ sender: Any?) {
        Self.performWelcomeCommand()
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, Self.isComparison(window) else { return }
        let remaining = NSApp.windows.filter { $0 !== window && $0.isVisible && Self.isComparison($0) }
        guard remaining.isEmpty else { return }
        Task { @MainActor in Self.performWelcomeCommand() }
    }

    private static func performWelcomeCommand() {
        for menu in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) {
            if let index = menu.items.firstIndex(where: { $0.title == WelcomeCommand.title }) {
                menu.performActionForItem(at: index)
                return
            }
        }
    }

    private static func isComparison(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix(GitDiffAppScenes.comparisonWindowID) == true
    }
}

/// File ▸ Open Patch… opens the patch in a window of its own.
private struct OpenPatchCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open Patch…") {
            if let url = PatchOpenPanel.choose() { openWindow(value: LaunchConfiguration.patch(url)) }
        }
        .keyboardShortcut("o")
    }
}
