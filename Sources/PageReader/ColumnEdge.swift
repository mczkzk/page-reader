import SwiftUI

/// The edge between two columns: wide enough to find, thick and gray while the pointer is on it,
/// dragged to make a column wider or narrower. A double click gives the column its first width back.
struct ColumnEdge: View {
    @Binding var width: Double
    let first: Double
    let limits: ClosedRange<Double>
    @State private var before: Double?
    @State private var isHeld = false

    var body: some View {
        Divider()
            .overlay { EdgeMark(isShown: isHeld) }
            // Less of it over the pages, whose scroll bar is there.
            .overlay(alignment: .leading) {
                EdgeHandle(isHeld: $isHeld) { moved, _ in
                    let start = before ?? min(max(width, limits.lowerBound), limits.upperBound)
                    before = start
                    width = min(max(start - moved, limits.lowerBound), limits.upperBound)
                } ended: { before = nil } reset: { _ in width = first }
                .frame(width: 12).offset(x: -4)
            }
            .zIndex(1)
    }
}

/// The edge of the left column. The column and its line are the system's, whose own handle is only a
/// few points wide, so there is one on each side of the line.
struct LeftEdge: View {
    @Binding var isHeld: Bool
    let width: Double
    static let first = 260.0
    @State private var before: Double?

    var body: some View {
        EdgeHandle(isHeld: $isHeld) { moved, view in
            guard let columns = Self.columns(around: view), let left = columns.arrangedSubviews.first else { return }
            let start = before ?? left.frame.width
            before = start
            // The system keeps to the limits given for the column.
            columns.setPosition(start + moved, ofDividerAt: 0)
        } ended: { before = nil } reset: { Self.columns(around: $0)?.setPosition(Self.first, ofDividerAt: 0) }
        .frame(width: width)
    }

    static func columns(around view: NSView) -> NSSplitView? {
        var next = view.superview
        while let here = next { if let found = here as? NSSplitView { return found }; next = here.superview }
        return nil
    }
}

struct EdgeMark: View {
    let isShown: Bool
    var body: some View { Color.primary.opacity(isShown ? 0.2 : 0).frame(width: 6).frame(maxHeight: .infinity).allowsHitTesting(false) }
}

private struct EdgeHandle: NSViewRepresentable {
    @Binding var isHeld: Bool
    let moved: (Double, NSView) -> Void
    let ended: () -> Void
    let reset: (NSView) -> Void

    func makeNSView(context: Context) -> EdgeView { EdgeView() }
    func updateNSView(_ view: EdgeView, context: Context) {
        (view.moved, view.ended, view.reset) = (moved, ended, reset)
        view.held = { if isHeld != $0 { isHeld = $0 } }
    }
    static func dismantleNSView(_ view: EdgeView, coordinator: ()) { view.letGo() }
}

/// Of AppKit, because the pages and the texts below go on setting the pointer whatever lies over
/// them. They ask `isPointedAt` first.
final class EdgeView: NSView {
    private(set) static weak var pointedAt: EdgeView?
    static var isPointedAt: Bool { pointedAt != nil }
    var moved: (Double, NSView) -> Void = { _, _ in }
    var ended: () -> Void = {}
    var reset: (NSView) -> Void = { _ in }
    var held: (Bool) -> Void = { _ in }
    private var pressedAt: Double?
    private var isInside = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    }

    private func take() {
        Self.pointedAt = self
        NSCursor.resizeLeftRight.set()
        held(true)
    }

    func letGo() {
        guard Self.pointedAt === self else { return }
        Self.pointedAt = nil
        NSCursor.arrow.set()
        held(false)
    }

    override func mouseEntered(with event: NSEvent) {
        isInside = true
        // Dragging something else across, like a selection, is not about the edge.
        if NSEvent.pressedMouseButtons == 0 { take() }
    }
    override func mouseMoved(with event: NSEvent) { take() }
    override func cursorUpdate(with event: NSEvent) { if NSEvent.pressedMouseButtons == 0 { take() } }
    override func mouseExited(with event: NSEvent) {
        isInside = false
        // The pointer may run ahead of the edge while it is dragged.
        if pressedAt == nil { letGo() }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return reset(self) }
        pressedAt = event.locationInWindow.x
        take()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt else { return }
        moved(event.locationInWindow.x - pressedAt, self)
    }
    override func mouseUp(with event: NSEvent) {
        pressedAt = nil
        ended()
        if !isInside { letGo() }
    }
}
