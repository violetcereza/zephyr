import SwiftUI
import ZulipAPI
import ZulipModel

@MainActor
final class ActivityFrames {
    var rows: [String: CGRect] = [:]
}

extension View {
    func timelineFrame(_ id: String, in frames: ActivityFrames) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: {
            frames.rows[id] = $0
        }
        .onDisappear { frames.rows[id] = nil }
    }
}

struct FeedSnapshot {
    let item: MessageFeedList.Item
    let frame: CGRect

    var messageIDs: Set<Int> {
        switch item {
        case .message(let message, _): [message.id]
        case .activity(let group): Set(group.messages.map(\.id))
        default: []
        }
    }
}

struct FeedTransition {
    typealias Rows = [String: FeedSnapshot]
    let anchor: FeedRowPosition
    let source: Rows
    var destination: Rows = [:]
    var progress: CGFloat = 0

    func collapsed(_ sample: FeedSnapshot, in rows: Rows) -> CGRect {
        let ids = sample.messageIDs
        let related = ids.isEmpty ? [] : rows.values.filter { !$0.messageIDs.isDisjoint(with: ids) }
        let candidates = related.isEmpty ? Array(rows.values) : related
        let nearest = candidates.min {
            abs($0.frame.midY - sample.frame.midY) < abs($1.frame.midY - sample.frame.midY)
        }
        var frame = sample.frame
        frame.origin.y = nearest?.frame.minY ?? frame.minY
        frame.size.height = 0
        return frame
    }
}

/// Keep the last laid-out viewport across the detail column's identity change.
/// Geometry updates never invalidate SwiftUI or retain the departing scroll view.
@MainActor
final class FeedTransitionCoordinator {
    weak var store: PerAccountStore?
    private weak var owner: FeedScroller?
    private var narrow: Narrow?
    private var memo: MessageFeedList.SectionsMemo?
    private var height: CGFloat = 0
    private var frames: [Int: CGRect] = [:]
    private var summaries: [String: CGRect] = [:]
    var preferred: Int?

    func navigationChanged(to selection: Destination?) {
        switch selection {
        case .channel, .conversation(.topic): break
        default:
            narrow = nil
            memo = nil
            preferred = nil
            owner = nil
        }
    }

    func register(model: MessageListModel, store: PerAccountStore, scroller: FeedScroller,
                  memo: MessageFeedList.SectionsMemo, activity: ActivityFrames) {
        self.store = store
        owner = scroller
        narrow = model.narrow
        self.memo = memo
        preferred = nil
        frames = [:]
        summaries = [:]
        record(scroller, activity)
    }

    func record(_ scroller: FeedScroller, _ activity: ActivityFrames) {
        guard owner === scroller, !scroller.rows.isEmpty else { return }
        height = scroller.viewportHeight
        frames = scroller.rows
        summaries = activity.rows
    }

    static func snapshot(_ frames: [Int: CGRect], _ summaries: [String: CGRect],
                         height: CGFloat, memo: MessageFeedList.SectionsMemo) -> FeedTransition.Rows {
        var result: FeedTransition.Rows = [:]
        func add(_ key: String, _ frame: CGRect) {
            guard frame.maxY > 0, frame.minY < height, let item = memo.rendered[key] else { return }
            result[key] = FeedSnapshot(item: item, frame: frame)
        }
        for (id, frame) in frames { add(FeedScroller.rowId(id), frame) }
        for (id, frame) in summaries { add(id, frame) }
        return result
    }

    func prepare(for model: MessageListModel, store: PerAccountStore) -> FeedTransition? {
        guard self.store === store, let memo, height > 0 else { return nil }
        switch (narrow, model.narrow) {
        case (.channel(let a), .topic(let b, _)), (.topic(let a, _), .channel(let b)):
            guard a == b else { return nil }
        default: return nil
        }
        let visible = frames.filter { $0.value.maxY > 0 && $0.value.minY < height }
        guard let id = FeedTimeline.anchor(visible: visible, surviving: Set(model.messages.map(\.id)),
                                           preferred: preferred, height: height),
              let frame = visible[id] else { return nil }
        let source = Self.snapshot(visible, summaries, height: height, memo: memo)
        guard source[FeedScroller.rowId(id)] != nil else { return nil }
        return FeedTransition(anchor: FeedRowPosition(id: id, frame: frame, viewportHeight: height,
                                                      preserveTop: true),
                              source: source)
    }
}

extension MessageFeedList {
    func activityRow(_ group: FeedTimeline.Activity) -> some View {
        let topics = group.messages.map { $0.subject.isEmpty ? "General chat" : $0.subject }
        let names = group.messages.map(\.senderFullName)
        let labels = [topics, names].map { values in
            var seen = Set<String>()
            return values.filter { seen.insert($0).inserted }.formatted(.list(type: .and))
        }
        return Button {
            guard case .topic(let streamId, _) = model.narrow else { return }
            timeline?.preferred = group.nextRow ?? model.messages.last?.id
            expandChannel?(streamId)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.up.chevron.down")
                Text("\(group.messages.count) · \(labels[0])").fontWeight(.medium)
                Text(labels[1]).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .lineLimit(1)
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show channel activity, \(group.messages.count) messages in \(labels[0]) by \(labels[1])")
    }

    @ViewBuilder
    func snapshotRow(_ item: Item) -> some View {
        switch item {
        case .message(let message, let showHeader):
            MessageRow(store: store, message: message, showHeader: showHeader, cache: cache,
                       useMatchHighlights: false, showsConversationJump: false,
                       offersConversationJump: offersConversationJump, isTimelineSnapshot: true)
        default: feedRow(item)
        }
    }
}

struct FeedMotion: ViewModifier {
    let feed: MessageFeedList

    func body(content: Content) -> some View {
        content
            .overlay {
                if let motion = feed.transition, !feed.reduceMotion {
                    FeedMotionOverlay(feed: feed, motion: motion)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { old, new in
                if old != .zero, old != new {
                    // On iPhone the toolbar can change height while the new
                    // feed is still hidden. Settle against the new bounds.
                    if old.width == new.width, feed.transition?.destination.isEmpty == true { return }
                    feed.topAnchorSpace = 0
                    #if DEBUG
                    feed.scroller.layoutDebug?.stop("resize")
                    #endif
                    feed.transition = nil
                    feed.anchorSpace = 0
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting || phase == .decelerating {
                    feed.transition = nil
                    feed.topAnchorSpace = 0
                    feed.anchorSpace = 0
                }
            }
            #if DEBUG
            .overlay {
                if FeedLayoutDebug.overlay, let debug = feed.scroller.layoutDebug {
                    FeedLayoutInspector(feed: feed, debug: debug)
                }
            }
            .onDisappear { feed.scroller.layoutDebug?.stop("disappear") }
            #endif
            .task { await animate() }
    }

    @MainActor
    private func animate() async {
        guard let motion = feed.transition else { return }
        defer { feed.transition = nil }
        let scroll = feed.scroller
        #if DEBUG
        let debug = scroll.layoutDebug
        debug?.begin(motion, reduced: feed.reduceMotion)
        debug?.sample(scroll)
        var result = "cancelled"
        defer { debug?.finish(scroll, reason: result) }
        #endif
        // Bound preparation when a history refresh removes the anchor or native
        // limits prevent exact placement. The measured frames decide readiness.
        let deadline = ContinuousClock.now + .milliseconds(450)
        var previous: CGRect?
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled, feed.transition != nil, !scroll.readerHasScrolled else { return }
            if let frame = scroll.rows[motion.anchor.id], scroll.viewportHeight > 0 {
                if previous == frame, scroll.hasPlaced(motion.anchor) {
                    #if DEBUG
                    debug?.log("SETTLED")
                    #endif
                    break
                }
                // Collapsing earlier messages can leave too little content
                // above the anchor. Project its top at the start of history
                // only after the row and scroll geometry have caught up.
                if feed.topAnchorSpace == 0, previous == frame,
                   feed.model.haveOldest || feed.model.awaitsServer {
                    let target = motion.anchor.wantedTop(rowHeight: frame.height, viewportHeight: scroll.viewportHeight)
                    let missing = target - frame.minY - max(0, scroll.distanceFromStart)
                    if missing > 2 {
                        feed.topAnchorSpace = min(missing, scroll.viewportHeight)
                    }
                }
                if let end = scroll.timelineEnd, feed.anchorSpace == 0 {
                    let target = motion.anchor.wantedTop(rowHeight: frame.height, viewportHeight: scroll.viewportHeight)
                    let missing = scroll.viewportHeight - end + frame.minY - target
                    if missing > 2 {
                        feed.anchorSpace = min(missing, scroll.viewportHeight)
                        #if DEBUG
                        debug?.log("SPACER requested=\(feed.anchorSpace)")
                        #endif
                    }
                }
                previous = frame
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        #if DEBUG
        if ContinuousClock.now >= deadline { debug?.log("TIMEOUT") }
        if feed.reduceMotion { result = "reduced" }
        #endif
        guard !Task.isCancelled, feed.transition != nil, !feed.reduceMotion else { return }
        #if DEBUG
        result = "missing-anchor"
        #endif
        let destination = FeedTransitionCoordinator.snapshot(
            scroll.rows, feed.activityFrames.rows, height: scroll.viewportHeight, memo: feed.sectionsMemo)
        guard destination[FeedScroller.rowId(motion.anchor.id)] != nil else { return }
        #if DEBUG
        result = "cancelled"
        debug?.animate(destination)
        debug?.log("SUMMARY count=\(feed.sectionsMemo.rendered.keys.filter { $0.hasPrefix("activity-") }.count)")
        #endif
        feed.transition?.destination = destination
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled, feed.transition != nil else { return }
        withAnimation(.easeInOut(duration: 0.3)) { feed.transition?.progress = 1 }
        try? await Task.sleep(for: .milliseconds(310))
        if !Task.isCancelled, feed.transition != nil, !scroll.hasPlaced(motion.anchor),
           !scroll.readerHasScrolled, feed.keys.highlightMessageId == nil {
            scroll.place(.parked(motion.anchor))
        }
        #if DEBUG
        if !Task.isCancelled, feed.transition != nil { result = "reveal" }
        #endif
    }
}

private struct FeedMotionOverlay: View {
    let feed: MessageFeedList
    let motion: FeedTransition

    var body: some View {
        GeometryReader { _ in
            let keys = Set(motion.source.keys).union(motion.destination.keys).sorted()
            ForEach(keys, id: \.self) { key in
                if let sample = motion.source[key] ?? motion.destination[key] {
                    let start = motion.source[key]?.frame ?? motion.collapsed(sample, in: motion.source)
                    let end = motion.destination[key]?.frame ?? motion.collapsed(sample, in: motion.destination)
                    let frame = FeedTimeline.frame(from: start, to: end, progress: motion.progress)
                    feed.snapshotRow(sample.item)
                        .frame(width: frame.width)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(height: frame.height, alignment: .top)
                        .clipped()
                        .opacity(start.height == 0 ? motion.progress : end.height == 0 ? 1 - motion.progress : 1)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .clipped()
    }
}
