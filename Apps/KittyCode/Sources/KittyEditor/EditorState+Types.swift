import AemiCore
public import KittyFileTree
public import KittySearch
public import KittyWidgets
public import TerminalKitCodecs
import TerminalKitText

extension EditorState {
    public enum AcceleratedScrollTarget: Sendable {
        case tree
        case editor
    }

    public struct WrapCache: Sendable {
        public var contentWidth: Int = -1
        public var tabSize: Int = -1
        public var documentVersion: Int = 0
        public var totalRowCount: Int = 0
        public var lineWrapCounts: [Int] = []
        public var visualOffsets: [Int] = []

        mutating func invalidate() {
            contentWidth = -1
            tabSize = -1
            documentVersion = 0
            totalRowCount = 0
            lineWrapCounts.removeAll(keepingCapacity: true)
            visualOffsets.removeAll(keepingCapacity: true)
        }

        public func isValid(contentWidth: Int, tabSize: Int, documentVersion: Int, lineCount: Int) -> Bool {
            self.contentWidth == contentWidth && self.tabSize == tabSize
                && self.documentVersion == documentVersion && lineWrapCounts.count == lineCount
        }

        /// The rows `line` wraps into at `contentWidth` columns, tabs reaching the next multiple of `tabSize`; at
        /// least one.
        /// - Complexity: O(n), where n is the length of `line`.
        public static func wrapCount(of line: String, contentWidth: Int, tabSize: Int) -> Int {
            var rowCount = 1
            var currentRowWidth = 0
            for char in line {
                let width: Int =
                    char == "\t"
                    ? tabSize - (currentRowWidth % tabSize)
                    : UnicodeWidth.displayWidth(of: char)
                guard width > 0 else { continue }
                if currentRowWidth > 0, currentRowWidth + width > contentWidth {
                    rowCount += 1
                    currentRowWidth = 0
                }
                currentRowWidth += width
            }
            return rowCount
        }

        /// Re-wraps only the lines `mutation` touched, patching the row total and offsets; invalidates the whole cache
        /// instead when its width, tab size or line count doesn't match.
        mutating func invalidateLines(
            mutation: TextMutation,
            newDocumentVersion: Int,
            tabSize: Int,
            computeWrapCount: (Int) -> Int
        ) {
            guard contentWidth > 0, self.tabSize == tabSize else {
                invalidate()
                return
            }
            let original = mutation.originalLineRange
            let updated = mutation.updatedLineRange
            guard original.upperBound <= lineWrapCounts.count else {
                invalidate()
                return
            }

            // Delta on the row total is `newSum - oldSum` over the spliced range.
            var oldSum = 0
            for index in original { oldSum += lineWrapCounts[index] }
            let newWraps = updated.map(computeWrapCount)
            let newSum = newWraps.reduce(0, +)

            lineWrapCounts.replaceSubrange(original, with: newWraps)
            totalRowCount += newSum - oldSum

            // Visual offsets are a prefix sum of `lineWrapCounts`. Lines below
            // `original.lowerBound` are unchanged; the rest are recomputed.
            let startLine = original.lowerBound
            if visualOffsets.count < startLine {
                invalidate()
                return
            }
            if visualOffsets.count > startLine {
                visualOffsets.removeLast(visualOffsets.count - startLine)
            }
            if startLine == 0 {
                visualOffsets.append(0)
            }
            let newLineCount = lineWrapCounts.count
            while visualOffsets.count < newLineCount {
                let prev = visualOffsets.count - 1
                visualOffsets.append(visualOffsets[prev] + lineWrapCounts[prev])
            }

            documentVersion = newDocumentVersion
        }
    }

    public struct ColorScheme {
        public var bg: Style
        public var treeBg: Style
        public var treeSelected: Style
        public var treeDir: Style
        public var lineNumber: Style
        public var editorText: Style
        public var editorCursorLine: Style
        public var gitModifiedLine: TextStyleOverlay
        public var gitAddedLine: TextStyleOverlay
        public var gitUntrackedLine: TextStyleOverlay
        public var gitDeletedLine: TextStyleOverlay
        public var gitConflictedLine: TextStyleOverlay
        public var statusBar: Style
        public var titleBar: Style
        public var separator: Style
        public var syntaxKeyword: Style
        public var syntaxType: Style
        public var syntaxComment: Style
        public var syntaxString: Style
        public var syntaxNumber: Style
        public var syntaxAttribute: Style
        public var gitModified: Style
        public var gitAdded: Style
        public var gitUntracked: Style
        public var gitDeleted: Style
        public var gitConflicted: Style
        public var whitespaceIndentation: Style
        public var whitespaceSpace: Style
        public var whitespaceLineBreak: Style
        public var whitespaceUnexpected: Style
        public var verticalScrollIndicator: VerticalScrollIndicatorStyle
        public var horizontalScrollIndicator: HorizontalScrollIndicatorStyle
        public var emptyEditorMessage: Style
        public var selection: Style
        public var searchMatch: Style
        public var activeSearchMatch: Style
        public var commandFeedback: Style

        public func gitStatusStyle(for color: FileStatusColor) -> Style {
            switch color {
                case .modified:
                    return gitModified
                case .added:
                    return gitAdded
                case .untracked:
                    return gitUntracked
                case .deleted:
                    return gitDeleted
                case .conflicted:
                    return gitConflicted
                case .clean:
                    return treeBg
            }
        }

        public func gitLineOverlay(for color: FileStatusColor) -> TextStyleOverlay {
            switch color {
                case .modified:
                    return gitModifiedLine
                case .added:
                    return gitAddedLine
                case .untracked:
                    return gitUntrackedLine
                case .deleted:
                    return gitDeletedLine
                case .conflicted:
                    return gitConflictedLine
                case .clean:
                    return TextStyleOverlay()
            }
        }
    }

    public enum Mode {
        case tree
        case editor
        case searchPanel
    }

    public enum VimMode {
        case normal
        case insert
        case visual
        case visualLine
    }

    public enum ContextMenuTarget: Equatable {
        case editor
        case treeNode(index: Int)
    }

    public enum ContextMenuAction: Equatable {
        case openSelected
        case openSelectedPinned
        case toggleSelectedDirectory
        case beginCreateFile(inDirectory: String)
        case beginCreateDirectory(inDirectory: String)
        case beginSavePrompt(inDirectory: String)
        case beginRename(path: String)
        case beginDuplicate(path: String)
        case beginMove(path: String)
        case beginDelete(path: String)
        case undo
        case redo
        case saveFile
        case focusTree
        case closeTab
    }

    public struct ContextMenuItem: Equatable {
        public var title: String
        public var shortcut: String
        public var action: ContextMenuAction
    }

    public struct ContextMenuState: Equatable {
        public var title: String
        public var subtitle: String?
        public var target: ContextMenuTarget
        public var items: [ContextMenuItem]
        public var selectedIndex: Int = 0
    }

    public enum ScrollDragTarget: Equatable {
        case tree
        case editor
        case editorHorizontal
    }

    public struct ScrollDragState: Equatable {
        public var target: ScrollDragTarget
        public var gripOffset: Int
    }

    public enum SearchTarget: Sendable {
        case currentFile
        case workspace
    }

    public enum SearchPanelFocus: Sendable {
        case findField
        case replaceField
        case resultsList
    }

    public struct InFileSearch {
        public var query: String
        public var pattern: SearchPattern?
        public var matches: [SearchMatch]
        public var activeMatchIndex: Int
        public var isCaseSensitive: Bool
        public var isRegex: Bool
        public var isWholeWord: Bool
        public var replaceText: String = ""
        public var showReplace: Bool = false
        var isSearching = false
        var isComplete = false
        var didHitLimit = false
        var resultRequest: InFileSearchRequest? = nil

        public var totalCount: Int { matches.count }
        public var activeMatch: SearchMatch? {
            guard activeMatchIndex >= 0, activeMatchIndex < matches.count else { return nil }
            return matches[activeMatchIndex]
        }
    }

    public enum SidebarPanel {
        case explorer
        case openDocuments
        case search
    }
}
