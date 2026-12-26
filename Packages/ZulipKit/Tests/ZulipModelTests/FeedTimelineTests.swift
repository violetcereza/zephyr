import Foundation
import Testing
import ZulipAPI
import ZulipTestSupport
import ZulipModel

@Test func timelineActivityRespectsTopicWindow() throws {
    let channel = try (1...7).map { id in
        try ZulipJSON.decoder.decode(Message.self, from: Data(Fixtures.channelMessageJSON(
            id: id, topic: [2, 5].contains(id) ? "Home" : "Other").utf8))
    }
    let focused = [channel[1], channel[4]]
    let groups = FeedTimeline.activity(channel: channel, focused: focused, streamId: 10,
                                       topic: "home", haveOldest: true, haveNewest: true)
    #expect(groups.map { $0.messages.map(\.id) } == [[1], [3, 4], [6, 7]])
    #expect(groups.map(\.nextRow) == [2, 5, nil])
    let partial = FeedTimeline.activity(channel: channel, focused: focused, streamId: 10,
                                        topic: "home", haveOldest: false, haveNewest: false)
    #expect(partial.map { $0.messages.map(\.id) } == [[3, 4]])
}

@Test func timelineAnchorAndInterpolation() {
    let a = CGRect(x: 0, y: 20, width: 80, height: 40)
    let b = CGRect(x: 0, y: 90, width: 80, height: 0)
    let visible = [1: a, 2: b]
    #expect(FeedTimeline.anchor(visible: visible, surviving: [1, 2], preferred: 1, height: 180) == 1)
    #expect(FeedTimeline.anchor(visible: visible, surviving: [2], preferred: 1, height: 180) == 2)
    #expect(FeedTimeline.anchor(visible: visible, surviving: [], preferred: nil, height: 180) == nil)
    #expect(FeedTimeline.frame(from: a, to: b, progress: 0.5) == CGRect(x: 0, y: 55, width: 80, height: 20))
}
