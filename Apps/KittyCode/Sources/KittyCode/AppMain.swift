import AemiCore
import AemiIO
import AtelierProcess
import Foundation
import KittyApp
import KittyEditor
import KittyFileTree
import KittyGit
import KittyWorkspace
import TerminalKitCodecs
import TerminalKitIO
import TerminalKitRender

import class AemiRuntime.BlockingOffloadPool

@main
struct KittyCodeEntry {
    static func main() async {
        let action = CLIArguments.parse()

        switch action {
            case .printVersion:
                print(CLIArguments.versionString)
                return
            case .printHelp:
                print(CLIArguments.helpText)
                return
            case .run(let launchConfig):
                do {
                    try await runEditor(launchConfig: launchConfig)
                } catch {
                    writeCrashLog(error: error)
                    TerminalLogger.stderr("CRASH: \(error)")
                }
        }
    }

    /// Writes the error to a new owner-only `kittycode-crash-<pid>.log` in the temporary directory and logs its path;
    /// when anything already sits at that path, a planted symlink included, it logs the failure and writes nothing.
    private static func writeCrashLog(error: any Error) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("kittycode-crash-\(pid).log")
            .path
        let body = "CRASH: \(error)\n"

        // POSIX, because Foundation can't combine an exclusive create with a permission mask.
        let fd = path.withCString { Darwin.open($0, O_CREAT | O_EXCL | O_WRONLY, 0o600) }
        guard fd >= 0 else {
            TerminalLogger.fault(public: "kittycode crash log open failed at \(path)")
            return
        }
        defer { Darwin.close(fd) }
        body.withCString { ptr in
            let len = strlen(ptr)
            var written = 0
            while written < len {
                let n = Darwin.write(fd, ptr.advanced(by: written), len - written)
                if n <= 0 { break }
                written += n
            }
        }
        TerminalLogger.fault(public: "kittycode crash log at \(path)")
    }

    /// The config file's watcher, when the file exists: it reloads after every save, another editor's atomic ones
    /// included, applying the launch overrides again.
    @MainActor static func watchConfig(
        launchConfig: CLIArguments.LaunchConfig,
        state: EditorState,
        refreshSource: RenderRefreshSource,
        taskProvider: any TaskProvider
    ) async -> WatchedFileMonitor? {
        let configURL = launchConfig.configPath.map { URL(fileURLWithPath: $0) } ?? KittyConfig.configURL
        guard FileManager.default.fileExists(atPath: configURL.path) else { return nil }
        let monitor = WatchedFileMonitor(path: configURL.path, watcher: FileWatcher(), taskProvider: taskProvider) {
            var newConfig = KittyConfig.load(from: configURL)
            applyOverrides(from: launchConfig, to: &newConfig)
            state.applyConfig(newConfig)
            refreshSource.invalidate()
        }
        await monitor.start()
        return monitor
    }

    /// The cursor at the launch's line and column, once the initial file has opened, scrolled to show it.
    @MainActor static func placeInitialCursor(state: EditorState, launchConfig: CLIArguments.LaunchConfig) {
        guard let line = launchConfig.initialLine else { return }
        state.cursorRow = min(max(0, line - 1), max(0, state.fileLineCount - 1))
        state.cursorCol = max(0, (launchConfig.initialColumn ?? 1) - 1)
        state.scrollOffset = max(0, state.cursorRow - 10)
    }

    /// The process's shared services, built once at the composition root and threaded explicitly into every type that
    /// needs one instead of letting each default separately.
    @MainActor struct Services {
        let taskProvider: any TaskProvider = .default
        let clock: any Clock<Duration> = ContinuousClock()
        let offloadPool = BlockingOffloadPool(width: 4)
        let processRunner: HardenedProcessRunner
        let refreshSource = RenderRefreshSource()

        init() {
            processRunner = HardenedProcessRunner(pool: offloadPool, clock: clock)
        }
    }

    /// The services that run beside the editor, stopped together when it ends.
    @MainActor struct BackgroundServices {
        var fileWatcher: FileWatcherIntegration?
        var autoSave: AutoSaveManager?
        var gitRefresh: GitRefreshManager?

        func stop(state: EditorState) {
            autoSave?.stop()
            gitRefresh?.stop()
            state.gitDecorationManager?.stop()
            state.shutdown()
            fileWatcher?.stop()
        }
    }

    /// Git status and line decorations for the repository holding `rootPath`, when git is on and there is one.
    @MainActor static func connectGit(state: EditorState, config: KittyConfig, rootPath: String, services: Services)
        async
    {
        guard config.git.enabled,
            let repositoryRoot = await GitStatusProvider.repositoryRoot(for: rootPath, runner: services.processRunner)
        else { return }
        let gitProvider = GitStatusProvider(rootPath: repositoryRoot, runner: services.processRunner)
        state.fileStatusProvider = gitProvider
        state.gitLineDecorationProvider = gitProvider
        state.processRunner = services.processRunner
        state.gitDecorationManager = GitDecorationManager(
            workspace: state.workspace,
            gitConfig: GitDecorationConfig(
                showGitStatus: config.git.enabled,
                showLineChanges: config.git.decorations.showLineChanges,
                lineChangeDebounceMilliseconds: config.git.decorations.lineChangeDebounceMilliseconds,
                maxLineDiffBytes: config.git.decorations.maxLineDiffBytes
            ),
            gitLineDecorationProvider: gitProvider,
            invalidateRender: { [refreshSource = services.refreshSource] in refreshSource.invalidate() },
            taskProvider: services.taskProvider,
            clock: services.clock
        )
    }

    /// Starts the file watcher, auto-save (not in read-only mode) and git refresh, as the config asks.
    @MainActor static func startBackground(
        state: EditorState,
        config: KittyConfig,
        readOnly: Bool,
        services: Services
    ) -> BackgroundServices {
        var background = BackgroundServices()
        let (pool, refreshSource) = (services.offloadPool, services.refreshSource)
        if config.fileWatcherEnabled {
            let integration = FileWatcherIntegration(
                watcher: FileWatcher(),
                workspace: state.workspace,
                delegate: state,
                offloadFileRead: { read in try await pool.run(read) },
                taskProvider: services.taskProvider
            )
            integration.start()
            state.fileWatcherIntegration = integration
            background.fileWatcher = integration
        }
        if config.autoSave.enabled && !readOnly {
            let manager = AutoSaveManager(
                workspace: state.workspace,
                fileWatcherIntegration: background.fileWatcher,
                autoSaveInterval: config.autoSave.interval,
                saveActiveBuffer: { [weak state] in state?.writeBufferToDisk() },
                offloadDiskWrite: { write in try await pool.run(write) },
                reportFailure: { [weak state] message in
                    state?.statusMessage = message
                    refreshSource.invalidate()
                },
                taskProvider: services.taskProvider,
                clock: services.clock
            )
            manager.start()
            background.autoSave = manager
        }
        if config.git.enabled, state.fileStatusProvider != nil {
            let manager = GitRefreshManager(
                fileStatusProvider: state.fileStatusProvider,
                gitDecorationManager: state.gitDecorationManager,
                refreshInterval: config.git.refreshInterval,
                invalidateRender: { refreshSource.invalidate() },
                taskProvider: services.taskProvider,
                clock: services.clock
            )
            manager.refreshNow()
            manager.start()
            background.gitRefresh = manager
        }
        return background
    }

    @MainActor static func runEditor(launchConfig: CLIArguments.LaunchConfig) async throws {
        var config = loadConfig(launchConfig: launchConfig)
        applyOverrides(from: launchConfig, to: &config)

        let services = Services()
        defer { services.offloadPool.shutdown() }
        let refreshSource = services.refreshSource

        let state = EditorState(
            rootPath: launchConfig.rootPath,
            config: config,
            taskProvider: services.taskProvider,
            clock: services.clock,
            searchPool: services.offloadPool
        )
        state.readOnly = launchConfig.readOnly

        await state.loadInitialTree()
        state.renderRefreshSource = refreshSource
        let renderClock = RenderClock()
        state.renderClock = renderClock

        await connectGit(state: state, config: config, rootPath: launchConfig.rootPath, services: services)
        let configMonitor = await watchConfig(
            launchConfig: launchConfig,
            state: state,
            refreshSource: refreshSource,
            taskProvider: services.taskProvider
        )
        let background = startBackground(
            state: state,
            config: config,
            readOnly: launchConfig.readOnly,
            services: services
        )

        // Open initial file if specified
        if let filePath = launchConfig.initialFile {
            state.openFilePath(filePath, name: URL(fileURLWithPath: filePath).lastPathComponent)
        }

        let connection = POSIXTerminalConnection()
        let runtime = ApplicationRuntime(connection: connection, taskProvider: services.taskProvider)
        state.terminalWriter = { bytes in
            try? connection.write(Array(Data(bytes)))
        }

        placeInitialCursor(state: state, launchConfig: launchConfig)

        // Cleanup runs even when `runtime.run` throws; `configMonitor.stop()` is awaited below, as a `defer` can't
        // suspend.
        defer { background.stop(state: state) }

        do {
            try await runtime.run(
                render: { pipeline in
                    renderFrame(pipeline: pipeline, state: state)
                },
                onEvent: { event, pipeline in
                    let shouldContinue = handleEvent(event: event, state: state, pipeline: pipeline)
                    if shouldContinue {
                        renderFrame(pipeline: pipeline, state: state)
                    }
                    return shouldContinue
                },
                configureInputSource: { inputSource in
                    refreshSource.bind(inputSource: inputSource)
                    // The terminal is in raw mode by now, so its palette answers land in the input stream
                    // as undecoded replies that `handleEvent` feeds to the palette collector.
                    if config.syntax.themeFromTerminal {
                        try? connection.write(OSCPalette.query())
                    }
                },
                renderClock: renderClock
            )
            await configMonitor?.stop()
        } catch {
            await configMonitor?.stop()
            throw error
        }
    }

    // MARK: - Private helpers

    private static func loadConfig(launchConfig: CLIArguments.LaunchConfig) -> KittyConfig {
        if let customPath = launchConfig.configPath {
            return KittyConfig.load(from: URL(fileURLWithPath: customPath))
        }
        return KittyConfig.load()
    }

    private static func applyOverrides(
        from launchConfig: CLIArguments.LaunchConfig,
        to config: inout KittyConfig
    ) {
        if let gitEnabled = launchConfig.gitEnabled {
            config.git.enabled = gitEnabled
        }
        if let syntaxEnabled = launchConfig.syntaxEnabled {
            config.syntax.enabled = syntaxEnabled
        }
        if let fileWatcherEnabled = launchConfig.fileWatcherEnabled {
            config.fileWatcherEnabled = fileWatcherEnabled
        }
        if let symbolsEnabled = launchConfig.symbolsEnabled {
            config.useSFSymbolsInTerminal = symbolsEnabled
        }
        if let mode = launchConfig.keybindingMode {
            config.keybindingMode =
                KittyConfig.KeybindingMode(rawValue: mode) ?? config.keybindingMode
        }
        if let tabSize = launchConfig.tabSize {
            config.editor.tabSize = tabSize
        }
        if let wrapLines = launchConfig.wrapLines {
            config.editor.wrapLines = wrapLines
        }
        if let hexFg = launchConfig.themeForeground,
            let color = ColorRGB(hex: hexFg.hasPrefix("#") ? hexFg : "#\(hexFg)")
        {
            config.theme.editorForeground = color
        }
    }
}
