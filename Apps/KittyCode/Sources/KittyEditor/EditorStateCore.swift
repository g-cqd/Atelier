public import AemiCore
import AtelierGit
public import AtelierProcess
public import AtelierTheme
import Foundation
public import KittyApp
public import KittyFileTree
public import KittyGit
public import KittySearch
public import KittySymbols
import KittySyntax
public import KittyWidgets
public import KittyWorkspace
public import Observation
import System
public import TerminalKitCodecs
public import TerminalKitText
import os

public import class AemiRuntime.BlockingOffloadPool

/// Editor signposts around `textDidChange` and the wrap-cache rebuild, so Instruments can attribute frame time.
let editorSignposter = OSSignposter(
    subsystem: "com.kittytui.editor",
    category: "edit"
)

@Observable
@MainActor
public final class EditorState {
    // MARK: - Workspace (domain state)

    public let workspace: WorkspaceSession

    // MARK: - Shell state

    public var config: KittyConfig
    @ObservationIgnored public var fileStatusProvider: (any FileStatusProvider)?
    @ObservationIgnored public var gitLineDecorationProvider: (any GitLineDecorationProvider)?
    /// How git is spawned for one-off queries such as the gitignore filter; nil when git
    /// integration is disabled. Set by the composition root alongside `fileStatusProvider`.
    @ObservationIgnored public var processRunner: (any ProcessRunner)?
    @ObservationIgnored public var gitDecorationManager: GitDecorationManager?
    @ObservationIgnored public var renderRefreshSource: RenderRefreshSource?
    /// Advanced by the `mark*Dirty` calls that dirty something new, so the runtime renders the next frame.
    @ObservationIgnored public var renderClock: RenderClock?
    @ObservationIgnored public weak var fileWatcherIntegration: FileWatcherIntegration?
    public var colorScheme: ColorScheme {
        didSet {
            highlightSession = nil
            cachedSyntaxTheme = nil
        }
    }
    public var tabScrollOffset: Int = 0 {
        didSet { if tabScrollOffset != oldValue { markChromeDirty() } }
    }

    public let bufferManager: BufferManager
    public let treeState: WorkspaceTreeState

    // MARK: - Activity bar & sidebar

    public var activeSidebarPanel: SidebarPanel = .explorer {
        didSet { if activeSidebarPanel != oldValue { markChromeDirty() } }
    }
    public var sidebarCollapsed: Bool = false {
        // Collapsing/expanding the sidebar shifts the editor's horizontal
        // origin, so both chrome and content layout change.
        didSet { if sidebarCollapsed != oldValue { markEverythingDirty() } }
    }
    public var openFilesScrollOffset: Int = 0 {
        didSet { if openFilesScrollOffset != oldValue { markChromeDirty() } }
    }
    public var openFilesSelectedIndex: Int = 0 {
        didSet { if openFilesSelectedIndex != oldValue { markChromeDirty() } }
    }
    public var searchPanelScrollOffset: Int = 0 {
        didSet { if searchPanelScrollOffset != oldValue { markChromeDirty() } }
    }
    public var searchPanelSelectedIndex: Int = -1 {  // -1 = query field focused
        didSet { if searchPanelSelectedIndex != oldValue { markChromeDirty() } }
    }
    public var searchPanelFocus: SearchPanelFocus = .findField {
        didSet { if searchPanelFocus != oldValue { markChromeDirty() } }
    }
    public var searchTarget: SearchTarget = .currentFile {
        didSet { if searchTarget != oldValue { markChromeDirty() } }
    }
    public var workspaceSearchResults: [SearchFileResult] = [] {
        didSet { markChromeDirty() }
    }
    @ObservationIgnored public var workspaceSearchTask: Task<Void, Never>?
    /// The in-file search running on `searchPool`; a newer search, `cancelInFileSearch(state:)` and `shutdown()`
    /// cancel it.
    @ObservationIgnored var inFileSearchTask: Task<Void, Never>?
    /// Advanced by every in-file search started or cancelled: a search applies its result only while it is current.
    @ObservationIgnored var inFileSearchGeneration: UInt64 = 0
    /// The consumer debouncing search as you type: each find-field keystroke signals it, and `bufferingNewest(1)`
    /// turns a burst into one `triggerWorkspaceSearch` after the debounce window.
    @ObservationIgnored public var workspaceSearchDebounceTask: Task<Void, Never>?
    @ObservationIgnored public let workspaceSearchDebounceSignal: AsyncStream<Void>
    @ObservationIgnored public let workspaceSearchDebounceContinuation: AsyncStream<Void>.Continuation
    public var workspaceSearchSummary: String = "" {
        didSet { if workspaceSearchSummary != oldValue { markChromeDirty() } }
    }
    public var isSearchingWorkspace: Bool = false {
        didSet { if isSearchingWorkspace != oldValue { markChromeDirty() } }
    }

    /// The built `syntaxTheme`, read once per rendered line; cleared by a colour scheme change and by
    /// `replaceConfiguredSyntaxTheme(_:)`.
    @ObservationIgnored var cachedSyntaxTheme: Theme?
    /// The theme `syntax.xcodeTheme` names, loaded when the config is applied; nil when none is configured or
    /// the file could not be read, in which case the colour scheme's syntax colours apply.
    @ObservationIgnored var configuredSyntaxTheme: Theme?
    /// The colours the terminal answered for its palette, as `receiveTerminalReply` gathers them.
    @ObservationIgnored public var terminalPalette = TerminalPalette()
    /// Paste requests sent to the terminal whose clipboard reply has not come; a reply none waits for is ignored.
    @ObservationIgnored var pendingClipboardReplies = 0

    public var wrapRowOffset: Int = 0 {
        didSet {
            if wrapRowOffset != oldValue { markContentAllDirty() }
        }
    }

    // MARK: - Remaining shell state

    public var treePanelWidth = 30
    public var fileVisibility: FileVisibility = .defaultHidden
    public var statusMessage = "" {
        didSet { if statusMessage != oldValue { markChromeDirty() } }
    }
    public var prompt: EditorPrompt? {
        didSet { markEverythingDirty() }
    }
    public var vimCommandLine: VimCommandLine? {
        didSet { markChromeDirty() }
    }
    public var inFileSearch: InFileSearch? {
        didSet { markEverythingDirty() }
    }
    public var contextMenu: ContextMenuState? {
        didSet { markEverythingDirty() }
    }
    public var mode: Mode = .tree {
        didSet {
            if mode != oldValue {
                markChromeDirty()
                // Cursor presence depends on mode, so the content area also
                // needs a repaint to remove or add the cursor cell.
                markContentAllDirty()
            }
        }
    }
    public var vimMode: VimMode = .normal {
        // Status bar surfaces the vim mode label; mode changes also re-style
        // the cursor cell so a content repaint is needed alongside chrome.
        didSet {
            if vimMode != oldValue {
                markChromeDirty()
                markContentAllDirty()
            }
        }
    }
    @ObservationIgnored public var vimVisualAnchor: (line: Int, col: Int)?
    public var symbolTheme: TerminalSymbolTheme
    @ObservationIgnored public var lastClickTime: ClockInstant?
    @ObservationIgnored public var lastClickIndex = -1
    @ObservationIgnored public var isScrolling = false
    @ObservationIgnored public var scrollDragState: ScrollDragState?
    @ObservationIgnored public var focusMap: FocusMap?
    /// Whether the frame is drawn with pixel chrome: the pane separator and ribbon underline are one-pixel
    /// placements under the cells instead of a cell column and glyphs. Set by the shell from the pipeline
    /// before each layout, so hit testing and rendering agree.
    @ObservationIgnored public var usesPixelChrome = false
    @ObservationIgnored public var lastRenderColumns = 80
    @ObservationIgnored public var lastRenderRows = 24
    @ObservationIgnored public var lastScrollDirection: MouseButton?
    @ObservationIgnored public var blockedMomentumDirection: MouseButton?
    @ObservationIgnored public var blockedMomentumDeadline: ClockInstant?
    @ObservationIgnored public var scrollAccelerationDirection: MouseButton?
    @ObservationIgnored public var scrollAccelerationTarget: AcceleratedScrollTarget?
    @ObservationIgnored public var scrollAccelerationBurstCount = 0
    @ObservationIgnored public var scrollAccelerationLastEventAt: ClockInstant?
    @ObservationIgnored public var pendingAcceleratedScrollLines = 0
    @ObservationIgnored public var pendingAcceleratedScrollTarget: AcceleratedScrollTarget?
    @ObservationIgnored public var scrollAccelerationTask: Task<Void, Never>?
    public var isLoadingGrammar = false {
        didSet { if isLoadingGrammar != oldValue { markChromeDirty() } }
    }
    @ObservationIgnored public var marqueeTickOffset: Int = 0
    @ObservationIgnored public var marqueeTimer: Task<Void, Never>?
    @ObservationIgnored public var marqueeTargetLabel: String?
    @ObservationIgnored public var wrapCache = WrapCache()

    // MARK: - Dirty tracking
    //
    // Logical dirty state, drained each frame into the pipeline's `DirtyRegions`. `RenderClock.tick` is the observable
    // surface, so these stay observation-ignored and hot edit loops don't fire the registrar on every set.

    /// Buffer-line indices whose content has changed and need repaint.
    @ObservationIgnored public var dirtyContentLines = Set<Int>()
    /// Whole editor content area must be repainted (e.g. scroll, file switch).
    @ObservationIgnored public var dirtyContentAll = true
    /// Sidebar / status bar / tab ribbon must be repainted.
    @ObservationIgnored public var dirtyChrome = true

    public var selection: TextSelection? {
        get { bufferManager.activeBuffer?.selection }
        set {
            bufferManager.activeBuffer?.selection = newValue
            // Selected cells render differently, so any selection change repaints the content.
            markContentAllDirty()
        }
    }
    @ObservationIgnored public var terminalWriter: (([UInt8]) -> Void)?
    public var readOnly: Bool = false
    public var commandFeedback: String? {
        didSet { if commandFeedback != oldValue { markChromeDirty() } }
    }
    @ObservationIgnored public var commandFeedbackExpiry: ClockInstant?
    @ObservationIgnored public var lastKeyRepeatProcessedAt: ClockInstant?
    @ObservationIgnored public var pendingKeySequence: [KeyStroke] = []
    @ObservationIgnored public var pendingKeySequenceTime: ClockInstant?
    /// The consumer of `fullHighlightSignal`, started by `init`. It waits for each full pass before taking the next
    /// request, so passes never overlap, and `bufferingNewest(1)` turns the requests of a burst into one pass.
    @ObservationIgnored public var fullHighlightTask: Task<Void, Never>?
    @ObservationIgnored public let fullHighlightSignal: AsyncStream<Void>
    @ObservationIgnored public let fullHighlightContinuation: AsyncStream<Void>.Continuation
    /// The detached task running the current full pass; `shutdown()` cancels it.
    @ObservationIgnored var fullHighlightWorkTask: Task<Void, Never>?
    /// The pause before a qualified grammar reparses the document after an edit, which the next keystroke cancels.
    @ObservationIgnored var grammarReparseTask: Task<Void, Never>?
    /// How long after the last keystroke a qualified grammar reparses the document: the gutter's debounce.
    nonisolated static let grammarReparseDelay: Duration = .milliseconds(150)
    /// How long a full pass waits for the grammar before it cancels the parse and keeps the lexer's color.
    nonisolated static let grammarPassDeadline: Duration = .milliseconds(250)
    /// Advanced by every `refreshHighlights()`: a pass that read the document before it may style it with a theme, a
    /// language or a setting that no longer holds.
    @ObservationIgnored var highlightGeneration: UInt64 = 0
    /// Hands storage the state no longer shows to a consumer `init` starts and `shutdown()` ends, which frees it off the
    /// main actor; a test substitutes it to see what a close or a reload lets go of.
    @ObservationIgnored var retire: @Sendable (consuming RetiredStorage) -> Void
    @ObservationIgnored let retiredStorage: AsyncStream<RetiredStorage>.Continuation
    /// The full pass itself, run on a detached task; a test substitutes it to see where and when a pass runs.
    @ObservationIgnored var fullHighlightCompute: @Sendable (FullHighlightInput) async -> FullHighlightResult = {
        await EditorState.computeFullHighlight($0)
    }
    public var fileTreeHistory = FileTreeOperationHistory()

    /// The widest line's display width, or 0 while the post-load or full pass is still measuring it: a document is
    /// never measured on the main actor.
    public var maxLineWidth: Int {
        cachedMaxLineWidth ?? 0
    }

    public var hasActiveSelection: Bool {
        selection.map { !$0.isCollapsed } ?? false
    }

    public func clearSelection() {
        selection = nil
    }

    @ObservationIgnored public let taskProvider: any TaskProvider
    @ObservationIgnored public let clock: any Clock<Duration>
    /// The pool the editor's blocking file work runs on, so it never parks a cooperative thread: workspace search's
    /// walk and reads, file loads and reloads, and tree scans. The app's injected pool, or else a one-worker pool of
    /// its own, which `shutdown()` must stop as `deinit` doesn't.
    @ObservationIgnored public let searchPool: BlockingOffloadPool
    /// Whether `searchPool` is this instance's own; an injected pool is stopped by its creator.
    @ObservationIgnored let ownsSearchPool: Bool

    public init(
        rootPath: String,
        config: KittyConfig,
        taskProvider: any TaskProvider = .default,
        clock: any Clock<Duration> = ContinuousClock(),
        searchPool: BlockingOffloadPool? = nil
    ) {
        self.taskProvider = taskProvider
        self.clock = clock
        if let searchPool {
            self.searchPool = searchPool
            self.ownsSearchPool = false
        } else {
            self.searchPool = BlockingOffloadPool(width: 1)
            self.ownsSearchPool = true
        }
        self.workspace = WorkspaceSession(rootPath: rootPath)
        self.bufferManager = workspace.bufferManager
        self.treeState = workspace.treeState
        self.config = config
        self.treePanelWidth = config.treeWidth
        self.colorScheme = Self.makeColorScheme(config: config)
        self.configuredSyntaxTheme = try? Self.resolveConfiguredSyntaxTheme(config: config, palette: TerminalPalette())
        self.symbolTheme = TerminalSymbolTheme.make(symbolsEnabled: config.useSFSymbolsInTerminal) {
            SymbolCatalogLoader.loadOrDiscover()
        }
        let (stream, cont) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.fullHighlightSignal = stream
        self.fullHighlightContinuation = cont
        let (retiredStream, retired) = AsyncStream<RetiredStorage>.makeStream()
        self.retiredStorage = retired
        self.retire = { retired.yield($0) }
        let (searchStream, searchCont) = AsyncStream<Void>
            .makeStream(
                bufferingPolicy: .bufferingNewest(1)
            )
        self.workspaceSearchDebounceSignal = searchStream
        self.workspaceSearchDebounceContinuation = searchCont
        self.fileTreeHistory.maxOperationSteps = config.editor.maxTreeUndoSteps
        let resolver = KeymapResolver(config: config)
        self.statusMessage = "Opened \(rootPath) | \(resolver.openedStatusHints())"

        // Wire up workspace callbacks
        workspace.onTabSwitched = { [weak self] in
            self?.gitDecorationManager?.scheduleRefreshForActiveBuffer(debounced: false)
        }

        startFullHighlightConsumer()
        taskProvider.detachedTask(role: .observation, priority: .utility) {
            // Each array is freed here, on this task's thread, when the loop lets go of it.
            for await _ in retiredStream {}
        }
        startWorkspaceSearchDebounceConsumer()
        refreshHighlights()
    }
}
