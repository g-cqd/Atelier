public import KittyFileTree
public import KittySyntax
import KittyWorkspace
public import TerminalKitText

extension EditorState {
    // MARK: - Forwarding properties to workspace

    public var rootPath: String {
        get { workspace.rootPath }
        set { workspace.rootPath = newValue }
    }

    // `textBuffer`, `textCursor` and `highlightedLines` yield the workspace's own storage to a mutation. Through `get`
    // and `set` alone, `&state.textBuffer` or `state.highlightedLines.replaceSubrange(…)` mutates a copy that shares
    // the storage, so every edit copies a whole document's worth of lines. SE-0474's `yielding mutate` still needs an
    // experimental feature in Swift 6.4, hence `_modify`.

    public var textBuffer: TextBuffer {
        get { workspace.textBuffer }
        set { workspace.textBuffer = newValue }
        _modify { yield &workspace.textBuffer }
    }

    public var textCursor: TextCursor {
        get { workspace.textCursor }
        set { workspace.textCursor = newValue }
        _modify { yield &workspace.textCursor }
    }

    public var currentLanguage: String? {
        get { workspace.currentLanguage }
        set {
            if workspace.currentLanguage != newValue {
                workspace.highlightSession = nil
            }
            workspace.currentLanguage = newValue
        }
    }

    public var highlightedLines: LineHighlights {
        get { workspace.highlightedLines }
        // Marks nothing: per-line `replaceSubrange` edits pass through here too, so wholesale assignments mark dirty
        // themselves.
        set { workspace.highlightedLines = newValue }
        _modify { yield &workspace.highlightedLines }
    }

    public var highlightSession: LanguageHighlighter.Session? {
        get { workspace.highlightSession }
        set { workspace.highlightSession = newValue }
    }

    public var currentLineEnding: TextDocument.LineEnding {
        get { workspace.currentLineEnding }
        set {
            workspace.currentLineEnding = newValue
            workspace.cachedSerializedByteCount = nil
        }
    }

    var cachedFileLines: [String]? {
        get { workspace.cachedFileLines }
        set { workspace.cachedFileLines = newValue }
    }

    var cachedDocumentText: String? {
        get { workspace.cachedDocumentText }
        set { workspace.cachedDocumentText = newValue }
    }

    var cachedSerializedByteCount: Int? {
        get { workspace.cachedSerializedByteCount }
        set { workspace.cachedSerializedByteCount = newValue }
    }

    public var cachedMaxLineWidth: Int? {
        get { workspace.cachedMaxLineWidth }
        set { workspace.cachedMaxLineWidth = newValue }
    }

    public var fileName: String {
        get { workspace.fileName }
        set { workspace.fileName = newValue }
    }

    public var filePath: String {
        get { workspace.filePath }
        set { workspace.filePath = newValue }
    }

    // MARK: - Tree state forwarding

    public var treeNodes: [FileNode] {
        get { treeState.treeNodes }
        set {
            treeState.treeNodes = newValue
            markChromeDirty()
        }
    }
    public var cachedFlatTree: [(depth: Int, node: FileNode)] {
        get { treeState.cachedFlatTree }
        set {
            treeState.cachedFlatTree = newValue
            markChromeDirty()
        }
    }
    public var selectedTreeIndex: Int {
        get { treeState.selectedTreeIndex }
        set {
            guard treeState.selectedTreeIndex != newValue else { return }
            treeState.selectedTreeIndex = newValue
            markChromeDirty()
        }
    }
    public var treeScrollOffset: Int {
        get { treeState.treeScrollOffset }
        set {
            guard treeState.treeScrollOffset != newValue else { return }
            treeState.treeScrollOffset = newValue
            // Tree lives in the sidebar (chrome rect).
            markChromeDirty()
        }
    }
    public var lastSelectedDirectoryPath: String? {
        get { treeState.lastSelectedDirectoryPath }
        set { treeState.lastSelectedDirectoryPath = newValue }
    }
}
