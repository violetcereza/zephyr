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
        case .message(let message, _, _): [message.id]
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
        return FeedTransition(anchor: FeedRowPosition(id: id, frame: frame, viewportHeight: height),
                              source: source)
    }
}

private struct ChatActivitySummary: View {
    let store: PerAccountStore
    let count: Int
    let topics: [String]
    let participants: [Int]
    @ScaledMetric(relativeTo: .subheadline) private var countSize: CGFloat = 10.5

    var body: some View {
        HStack(spacing: 8.4) {
            Text(count == 1 ? "1 message" : "\(count) messages")
                .font(.system(size: countSize))
            HStack(spacing: 5.6) {
                ForEach(topics, id: \.self) { topic in
                    Text(topic)
                        .font(.system(size: 11))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .overlay(Capsule().stroke(.secondary.opacity(0.4), lineWidth: 1))
                }
            }
            HStack(spacing: -7) {
                ForEach(participants.prefix(4), id: \.self) { id in
                    AvatarView(store: store, userId: id, size: 22.4)
                        .saturation(0)
                        .overlay(Circle().stroke(.background, lineWidth: 1.4))
                }
            }
        }
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 16)
        .contentShape(.rect)
    }
}

extension MessageFeedList {
    @ViewBuilder
    func activityRow(_ group: FeedTimeline.Activity) -> some View {
        let topics = group.messages.map { $0.subject.isEmpty ? "General chat" : $0.subject }
        let uniqueTopics = orderedUnique(topics)
        let topicLabel = uniqueTopics.formatted(.list(type: .and))
        let names = orderedUnique(group.messages.map(\.senderFullName)).formatted(.list(type: .and))
        let button = Button {
            guard case .topic(let streamId, _) = model.narrow else { return }
            timeline?.preferred = group.nextRow ?? model.messages.last?.id
            expandChannel?(streamId)
        } label: {
            if messageAppearance == .chat {
                ChatActivitySummary(store: store, count: group.messages.count, topics: uniqueTopics,
                                    participants: orderedUnique(group.messages.map(\.senderId)))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.up.chevron.down")
                    Text("\(group.messages.count) · \(topicLabel)").fontWeight(.medium)
                    Text(names).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .lineLimit(1)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .padding(.vertical, 4)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show channel activity, \(group.messages.count) messages in \(topicLabel) by \(names)")
        if messageAppearance == .chat {
            ScrollView(.horizontal) { button }
                .scrollIndicators(.hidden)
                .padding(.vertical, 15)
        } else {
            button
        }
    }

    private func orderedUnique<T: Hashable>(_ values: [T]) -> [T] {
        var seen = Set<T>()
        return values.filter { seen.insert($0).inserted }
    }

    @ViewBuilder
    func snapshotRow(_ item: Item) -> some View {
        switch item {
        case .message(let message, let showHeader, let joinsNext):
            MessageRow(store: store, message: message, showHeader: showHeader,
                       joinsNext: joinsNext, appearance: messageAppearance, cache: cache,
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
                    feed.transition = nil
                    feed.anchorSpace = 0
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting || phase == .decelerating {
                    feed.transition = nil
                    feed.anchorSpace = 0
                }
            }
            .task { await animate() }
    }

    @MainActor
    private func animate() async {
        guard let motion = feed.transition else { return }
        defer { feed.transition = nil }
        let scroll = feed.scroller
        // Bound preparation when a history refresh removes the anchor or native
        // limits prevent exact placement. The measured frames decide readiness.
        let deadline = ContinuousClock.now + .milliseconds(450)
        var previous: CGRect?
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled, feed.transition != nil, !scroll.readerHasScrolled else { return }
            if let frame = scroll.rows[motion.anchor.id], scroll.viewportHeight > 0 {
                if previous == frame, scroll.hasPlaced(motion.anchor) { break }
                if let end = scroll.timelineEnd, feed.anchorSpace == 0 {
                    let target = motion.anchor.wantedTop(rowHeight: frame.height, viewportHeight: scroll.viewportHeight)
                    let missing = scroll.viewportHeight - end + frame.minY - target
                    if missing > 2 { feed.anchorSpace = min(missing, scroll.viewportHeight) }
                }
                previous = frame
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard !Task.isCancelled, feed.transition != nil, !feed.reduceMotion else { return }
        let destination = FeedTransitionCoordinator.snapshot(
            scroll.rows, feed.activityFrames.rows, height: scroll.viewportHeight, memo: feed.sectionsMemo)
        guard destination[FeedScroller.rowId(motion.anchor.id)] != nil else { return }
        feed.transition?.destination = destination
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled, feed.transition != nil else { return }
        withAnimation(.easeInOut(duration: 0.3)) { feed.transition?.progress = 1 }
        try? await Task.sleep(for: .milliseconds(310))
        if !Task.isCancelled, feed.transition != nil, !scroll.hasPlaced(motion.anchor),
           !scroll.readerHasScrolled, feed.keys.highlightMessageId == nil {
            scroll.place(.parked(motion.anchor))
        }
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
