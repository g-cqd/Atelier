import AppKit
import Testing

@testable import DiffTextKit

/// A pane whose lines wrap to its viewport keeps its vertical scroll bar shown when scroll bars take room: hiding it
/// widened the viewport, which wrapped fewer lines and could hide the bar again, and a split view aligning its sides
/// after each resize went on without end.
@MainActor
@Suite(.mainActorLane)
struct WrappedPaneScrollerTests {
    private func pane(style: NSScroller.Style) throws -> (NSTextView, NSScrollView) {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = style
        return (try #require(scrollView.documentView as? NSTextView), scrollView)
    }

    private func configure(_ wraps: Bool, column: Int = 0, _ textView: NSTextView, _ scrollView: NSScrollView) {
        DiffTextViewCoordinator.configureWrapping(
            wraps,
            column: column,
            font: .monospacedSystemFont(ofSize: 12, weight: .regular),
            textView: textView,
            scrollView: scrollView
        )
    }

    @Test
    func `wrapped to the viewport with scroll bars that take room, the vertical bar stays shown`() throws {
        let (textView, scrollView) = try pane(style: .legacy)
        configure(true, textView, scrollView)
        #expect(!scrollView.autohidesScrollers)
    }

    @Test
    func `overlay scroll bars, a wrap column, or no wrapping hide the bars while the text fits`() throws {
        let (overlayText, overlay) = try pane(style: .overlay)
        overlay.autohidesScrollers = true
        configure(true, overlayText, overlay)
        #expect(overlay.autohidesScrollers, "overlay bars take no room")

        let (columnText, column) = try pane(style: .legacy)
        column.autohidesScrollers = true
        configure(true, column: 80, columnText, column)
        #expect(column.autohidesScrollers, "a fixed column wraps the same at any width")

        let (unwrappedText, unwrapped) = try pane(style: .legacy)
        unwrapped.autohidesScrollers = true
        configure(false, unwrappedText, unwrapped)
        #expect(unwrapped.autohidesScrollers, "lines that do not wrap leave the bars hiding")
    }
}
