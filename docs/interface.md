# Zephyr interface guide

## Design patterns

### What counts as a conversation?

Messages and Signal and lots of modern interfaces generally use circles to signify a user or a conversation. This mental model of circle = unit (either unit of person or conversation) helps new users understand the conceptual model of your app. Zulip is unique because it splits the idea of conversation into two concepts: (1) who's having the conversation (channel) and (2) what it's about (topic).

What is the conversation unit here? Because Zulip opens conversations as in topic view by default, we'll use topic as our conversation "unit". Topic avatars are circles, but with ragged edges to signify that they are basically "conversations" but the mapping is not completely exact. Topic avatars are colored with the channel color.

### Moving between a thread and its context

The presence of both channel timeline and topic timeline implicates this "unit of conversation" ambiguity and can be a source of confusion for new users. In Zephyr, the topic timeline has "channel summary rows" that link to the channel view to encourage users to move and read fluidly between the two without getting lost.

## Screen atlas

### iPhone

| Root screen | Timeline screen |
| --- | --- |
| ![Realm toolbar above the topic navigator](interface/labels-ios-root.webp) | ![Timeline enclosing its navigation bar, transcript and composer](interface/labels-ios-timeline.webp) |
| [SVG](interface/ios-navigator-recents.svg) | [SVG](interface/ios-timeline-topic.svg) |

The root screen contains the realm toolbar and topic navigator. Selecting a conversation opens a timeline. Its green frame includes the timeline nav at the top and the composer at the bottom. Only the transcript scrolls between them.

### macOS

![Proposed Mac window: realm toolbar and topic navigator on the left, timeline containing its nav and composer on the right](interface/labels-osx-main.webp)

The Mac window shows both screens side by side. Selecting a conversation changes the timeline without replacing the navigator. The timeline nav and composer span only the detail column.

## Component library

### Topic navigator

| Recents | Channels |
| --- | --- |
| ![Recents navigator with quick actions, filter and conversations grouped by following status](interface/labels-components/navigator-recents.webp) | ![Channels navigator with quick actions, filter and conversations grouped by folder and channel](interface/labels-components/navigator-channels.webp) |
| [SVG](interface/ios-navigator-recents.svg) | [SVG](interface/ios-navigator-channels.svg) |

**Quick actions** open Combined, Mentions, Starred, Drafts or Search. The **filter** row controls which conversations appear and how they’re grouped. Switching between Recents and Channels preserves the filter.

**Recents** puts followed topics and DMs first. Each topic preview starts with a subdued channel outline and the sender’s name. A DM shows the person’s portrait and a presence dot instead of a channel pill. The preview omits the name already shown in the title.

**Channels** groups conversations by folder and channel. Expand a channel to browse topics or select its pill to read the channel timeline. Topic previews omit the channel pill because the parent already identifies it.

In both modes, the title and two preview lines fit beside one avatar. The right column pairs the title with the time, the first preview line with the unread count, and the second with the participant stack. When a count is zero, leave its space empty.

### Timeline

| Topic | Channel |
| --- | --- |
| ![Topic timeline with its navigation bar, Other topics summary and composer](interface/labels-components/timeline-topic.webp) | ![Channel timeline with its navigation bar, sticky topic heading and composer](interface/labels-components/timeline-channel.webp) |
| [SVG](interface/ios-timeline-topic.svg) | [SVG](interface/ios-timeline-channel.svg) |

**Topic** keeps one discussion in focus. The channel pill overlaps the topic title in the timeline nav. An **Other topics** summary row marks intervening conversations. Select it to open the channel at that point. The composer replies to the open topic.

**Channel** interleaves discussions. The channel pill stays centered in the timeline nav. A **topic heading** starts each run and sticks below the nav until the next heading pushes it away. Select a heading to focus that topic. The sticky heading does not determine the composer’s destination.

## Coverage and open decisions

The atlas covers three screens and the library covers four component modes. It does not define every secondary screen. Add an example and platform placement for each new component before mapping it to code.

- **DM rows:** included by default, with no Messages shortcut. Specify placement in Channels and how group DMs replace channel identity.
- **Search and filtering:** show recent searches on focus rather than as a permanent section. Capture the filter panel, active filters, empty results and keyboard navigation.
- **Channel access:** distinguish the grouped navigator from browsing unsubscribed channels. Settle where channel management and the full topic list open.
- **Other surfaces:** capture Combined, Mentions, Starred, Drafts, conditional Outbox and Reminders, compose sheets, attachments, reactions, message menus, settings, sign-in, loading and offline states.
- **Platform checks:** document large text, long names, narrow Mac sidebars and regular-width iPad before treating the drafts as final. SwiftUI mappings are deferred.

## Sources and maintenance

- [Product specification](spec.md) §§4–7 records the earlier navigation, transcript and desktop model. [Summary study](summary_view_study.md) explains topic signals and history. [Architecture](architecture.md) §6 covers scrolling behavior.
- [Current app screenshots](../readme.md) and [capture instructions](development.md#screenshots) document the existing app. The Mac kit currently captures Combined, not the proposed Mac layout.
- The four linked SVGs are editable design sources. The [figure directory](interface/) contains static snapshots, not live embeds. Refresh affected figures and component crops after layout changes. Replace the desktop composite with demo captures when those screens exist.
- Example conversations and participants come from [Zulip Community](https://chat.zulip.org/). Topic artwork adapts [Hasharium’s public cabinet](https://hasharium.croft.click/). The Maren Holt DM is fictional. Counts and selection states illustrate the design.
