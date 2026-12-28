#if DEBUG
import SwiftUI

/// Per-scroll-view storage, deliberately outside SwiftUI observation.
@MainActor
final class FeedLayoutDebug {
    static let trace = ProcessInfo.processInfo.environment["ZEPHYR_TIMELINE_TRACE"] == "1"
    static let overlay = ProcessInfo.processInfo.environment["ZEPHYR_TIMELINE_OVERLAY"] == "1"
    static func make() -> FeedLayoutDebug? { trace || overlay ? FeedLayoutDebug() : nil }

    private let id = UUID().uuidString.prefix(8)
    private let start = ProcessInfo.processInfo.systemUptime
    private var history: [String] = []
    private var revealedAt: TimeInterval?
    private var revealY: CGFloat?
    private var snapshotY: CGFloat?
    private var peak: CGFloat = 0
    private var lastFrame: CGRect?
    private(set) var anchor: FeedRowPosition?
    private(set) var stage = "idle"
    var geometry = FeedScroller.Geometry()
    var phase = "idle"
    var spacer: CGFloat = 0

    func log(_ event: String) {
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let line = "timeline \(id) +\(elapsed)ms \(event)"
        if history.count >= 512 { history.removeFirst(128) }
        history.append(line)
        if Self.trace { print(line) }
    }

    /// Available from LLDB even in overlay-only mode.
    func dumpHistory() { print(history.joined(separator: "\n")) }

    func begin(_ motion: FeedTransition, reduced: Bool) {
        anchor = motion.anchor
        stage = "prepare"
        log("BEGIN anchor=\(motion.anchor.id) sourceY=\(motion.source[FeedScroller.rowId(motion.anchor.id)]?.frame.minY ?? .nan) rows=\(motion.source.count) reduced=\(reduced)")
    }

    func animate(_ destination: FeedTransition.Rows) {
        guard let anchor else { return }
        snapshotY = destination[FeedScroller.rowId(anchor.id)]?.frame.minY
        stage = "animation"
        log("ANIMATE rows=\(destination.count) snapshotY=\(snapshotY ?? .nan)")
    }

    func finish(_ scroll: FeedScroller, reason: String) {
        guard let anchor else { return }
        stage = reason
        revealY = scroll.rows[anchor.id]?.minY
        if let snapshotY, let revealY {
            log("HANDOFF dy=\(revealY - snapshotY)")
        }
        revealedAt = ProcessInfo.processInfo.systemUptime
        log("END reason=\(reason) y=\(revealY ?? .nan) spacer=\(spacer)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.stop("elapsed")
        }
    }

    func stop(_ reason: String) {
        guard anchor != nil else { return }
        log("STOP reason=\(reason) peakPostRevealDrift=\(revealY == nil ? "unknown" : String(describing: peak))")
        anchor = nil
        stage = "idle"
    }

    func sample(_ scroll: FeedScroller) {
        guard let anchor else { return }
        let frame = scroll.rows[anchor.id]
        guard frame != lastFrame else { return }
        lastFrame = frame
        guard let frame else { log("MISSING"); return }
        let wanted = anchor.wantedTop(rowHeight: frame.height, viewportHeight: scroll.viewportHeight)
        log("ROW stage=\(stage) y=\(frame.minY) h=\(frame.height) wanted=\(wanted) error=\(frame.minY - wanted)")
        if let revealY, let revealedAt {
            let delta = frame.minY - revealY
            peak = max(peak, abs(delta))
            if abs(delta) > 2 {
                log("DRIFT dy=\(delta) afterMs=\(Int((ProcessInfo.processInfo.systemUptime - revealedAt) * 1000))")
            }
        }
    }
}

struct FeedLayoutInspector: View {
    let feed: MessageFeedList
    let debug: FeedLayoutDebug

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let scroll = feed.scroller
            let g = debug.geometry
            Canvas { context, size in
                for frame in scroll.rows.values {
                    context.stroke(Path(frame), with: .color(.blue.opacity(0.6)))
                }
                for (key, frame) in feed.activityFrames.rows where key.hasPrefix("activity-") {
                    context.stroke(Path(frame), with: .color(.yellow), lineWidth: 2)
                }
                if let end = scroll.timelineEnd {
                    context.fill(Path(CGRect(x: 0, y: end - debug.spacer, width: size.width,
                                             height: debug.spacer)), with: .color(.purple.opacity(0.35)))
                }
                if let anchor = debug.anchor, let frame = scroll.rows[anchor.id] {
                    let wanted = anchor.wantedTop(rowHeight: frame.height, viewportHeight: scroll.viewportHeight)
                    for (y, color) in [(wanted, Color.green), (frame.minY, Color.red)] {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2)), with: .color(color))
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                Text("\(debug.stage) · \(debug.phase)\noffset \(g.offset, specifier: "%.1f") · extent \(g.contentHeight, specifier: "%.1f")")
                    .font(.caption.monospaced()).padding(5).background(.regularMaterial)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
