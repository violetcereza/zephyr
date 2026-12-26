import Foundation
import ZulipAPI

/// Channel activity is supplemental. Only the topic model supplies selectable rows.
public enum FeedTimeline {
    public struct Activity {
        public let messages: [Message]
        public let nextRow: Int?
        public var id: String { "activity-\(messages[0].id)" }
    }

    public static func activity(
        channel: [Message], focused: [Message], streamId: Int, topic: String,
        haveOldest: Bool, haveNewest: Bool
    ) -> [Activity] {
        guard let first = focused.first, let last = focused.last else { return [] }
        var result: [Activity] = []
        var pending: [Message] = []
        var index = 0
        // Both model windows are already ordered by server message ID.
        for message in channel {
            guard message.streamId == streamId,
                  haveOldest || message.id >= first.id,
                  haveNewest || message.id <= last.id,
                  !TopicName.matches(message.subject, topic) else { continue }
            while index < focused.count, focused[index].id < message.id {
                if !pending.isEmpty {
                    result.append(Activity(messages: pending, nextRow: focused[index].id))
                    pending = []
                }
                index += 1
            }
            if index == focused.count || focused[index].id != message.id {
                pending.append(message)
            }
        }
        if !pending.isEmpty {
            result.append(Activity(messages: pending, nextRow: index < focused.count ? focused[index].id : nil))
        }
        return result
    }

    public static func anchor(
        visible: [Int: CGRect], surviving: Set<Int>, preferred: Int?, height: CGFloat
    ) -> Int? {
        let y = preferred.flatMap { visible[$0]?.minY } ?? height / 2
        return visible.keys.filter { surviving.contains($0) }.min {
            (abs((visible[$0]?.minY ?? y) - y), $0) < (abs((visible[$1]?.minY ?? y) - y), $1)
        }
    }

    public static func frame(from a: CGRect, to b: CGRect, progress: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * progress,
               y: a.minY + (b.minY - a.minY) * progress,
               width: a.width + (b.width - a.width) * progress,
               height: a.height + (b.height - a.height) * progress)
    }
}
