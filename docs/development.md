# Developing Zephyr

The [readme.md](../readme.md) doubles as the app page on
[twarge.com](https://twarge.com/zephyr/).

## About

**Zephyr** is an independent [Zulip](https://zulip.com) client named after MIT's
Zephyr messaging system. It pairs a two-pane layout inspired by Apple Messages
with Zulip's channels, folders, topics and views. Development started on macOS.

### Status through M4

M4 includes the M2 messaging core. Scheduled messages are deferred.

- **Accounts and channels.** Switch between accounts, browse channels, subscribe,
  unsubscribe and mute channels.
- **Notifications.** While running, Zephyr supports inline replies to DMs and
  mentions. Zulip has no desktop push. Zephyr updates the Dock badge and plays
  Zulip's sounds, louder by default for DMs and mentions. Adjust sounds in Settings (⌘,).
- **Messages.** Topic moves support propagation. Zephyr also shows read receipts
  and edit history.

### Offline storage

Zephyr opens a cached snapshot while it reconnects ("stale → live"). Each account
has a SQLite archive (GRDB) for offline transcripts, scrollback and full-text search.
Drafts and the outbox survive relaunch. On reconnect, Zephyr resends queued messages
that never reached the server and replays reactions and read-state changes.
See [ARCHITECTURE](architecture.md) §9.

### Navigation and composing

On Mac and with a hardware keyboard on iPad or iPhone, use j/k to select messages,
r to reply, s/S to narrow, n/p to navigate unreads and +/\* to react and star.
Press ? for the full keymap.

A Recent Conversations view (t) mirrors the web app's:
recency-ordered conversations with unread counts and
include-DMs/unread/participated filters. Conversations open at the first
unread with a NEW marker and jump-to-latest; message links (/near/) land on
and highlight their target. Sign-in supports SSO (Google/GitHub/SAML) via
the mobile web-auth flow, plus password and manual API key. Topics can be
muted/followed, polls and to-do lists are interactive, GIFs animate, and a
Format menu (⌘B/⌘I/⌘K) wraps compose selections in markdown.

### Targets and signing

The Zephyr scheme builds and runs on macOS 27+, iOS/iPadOS 27+ and visionOS 27+; AppKit-specific
behavior (Quick Look, popover search, Settings scene, dock badge) is gated behind
a small `Platform` shim. A separate `ZephyrTV` scheme builds the tvOS 27+ monitor.
Share and widget extensions ship on macOS and iOS. Preferences that describe
the person rather than the device (badge policy, sounds, sidebar order, send
key) sync between devices through iCloud's key-value store
(`Zephyr/SettingsSync.swift`); the App IDs `com.twarge.zephyr` and
`com.twarge.zephyr.tv` need the iCloud capability with key-value storage, and
the tvOS monitor prefills its server and email from the same store. Builds go to App Store Connect
(TestFlight) for iOS and macOS through `.github/workflows/appstore.yml`.

## Building

Open `Zephyr.xcodeproj` and run the `Zephyr` scheme, or from the command line:

```bash
xcodebuild -project Zephyr.xcodeproj -scheme Zephyr build   # the app
make                                                        # tests + every platform build
swift test --package-path Packages/ZulipKit                 # package tests
swift run --package-path Packages/ZulipKit zulip-harness    # headless harness
```

The harness signs in (env vars, or `… zulip-harness login` to fetch a key interactively),
syncs, prints recent messages, and streams live events until ^C.

## Why

The official desktop client wraps the web app in Electron. The official mobile
client (zulip-flutter) supports macOS only as a development target. Zephyr uses
SwiftUI for native text rendering and integrates with Keychain, system notifications,
the menu bar and the Dock.

### Summary

Summary, at the top of the sidebar, summarizes recent channel topics using Apple's
on-device model on eligible Apple Intelligence devices — on-device AI summaries can be
wrong, so each row opens the real conversation. Red dots identify personal mentions
awaiting a response, blue dots identify unseen messages, and green checks show that you
replied or reacted. It refreshes itself: rows follow live events, edits and moves
re-check within the second, and a failed pass retries on a backoff. Devices without the
model show message previews. See the
[Summary implementation notes](summary_view_study.md) for response rules and
history limits.

## Documents

- [spec.md](spec.md) — product specification: vision, the Messages-style
  information architecture, UX spec, and milestones.
- [architecture.md](architecture.md) — technical architecture: module layout,
  sync engine, content-rendering pipeline, concurrency, persistence, recovery, testing.
- [protocol.md](protocol.md) — notes on the Zulip server API
  as this client uses it (auth, event system, endpoints, feature-level gates, HTML dialect).

## Ground rules

- Platforms: macOS 27+, iOS/iPadOS 27+, visionOS 27+ (tvOS 27+ for the monitor app), Swift 6.x, SwiftUI-first (AppKit interop only where measured needs demand it).
- Servers: Zulip Server 9.0+ (API feature level 277+), matching zulip-flutter's floor.
- License: [Apache-2.0](../LICENSE) — matching the entire Zulip ecosystem (server, flutter,
  mobile, desktop are all Apache-2.0), so adapting or porting their code is license-clean
  with attribution.
- Sounds: Zephyr/Sounds are the Zulip web app's notification sounds (CC0, Stefan Mertens;
  "Zulip" by Vidsyn), except "Ding" (CC BY 3.0, [InspectorJ](https://freesound.org/s/411089/)).
  `swift Scripts/import-zulip-sounds.swift <zulip>/static/audio/notification_sounds`
  rebuilds them.
- Prior art: architecture consciously adapted from
  [zulip-flutter](https://github.com/zulip/zulip-flutter) (store/event design, content
  parser) and the design docs in
  [zulip-mobile/docs/architecture](https://github.com/zulip/zulip-mobile/tree/main/docs/architecture).

## Screenshots

The screenshot script generates the README images in [screenshots/](screenshots/)
for iPhone, iPad and Mac in both light and dark mode.

```bash
make screenshots                        # Scripts/screenshots.sh --install
Scripts/screenshots.sh iphone ipad      # just these, into build/screenshots
```

The script launches the app with `-ScreenshotMode YES`
(`Zephyr/ScreenshotMode.swift`). It then signs in to nothing real: the
account is Skylark Weather, an invented weather-station co-op whose server is
the `ZulipDemo` package target, a canned register snapshot and message
history served through ZulipTestSupport's `FakeTransport`. Its people,
channels and messages are in `Packages/ZulipKit/Sources/ZulipDemo`; the
avatars are drawn by `Scripts/screenshots/make-demo-avatars.swift`, not
photos of anyone. Screenshot mode also freezes the clock at 9:41 on Tuesday
17 November 2026 (New York time), hides tips, marks nothing read, and never
touches the Keychain, iCloud, the App Group, notifications or the network.
`-ScreenshotView` picks the screen each shot opens on. The simulator shots
run in simulators of their own ("Zephyr Screenshots (…)"); the Mac shot uses
a copy of the app with its own bundle ID and container, and takes the screen
for a few seconds, after the simulators. The shared kit in
`Scripts/screenshots/` (kit.sh, the bezel and window tools) is the same in
every Twarge app: change it in one and copy it to the others.

### Debug channel ↔ topic scroll jumps

In the Debug scheme's Run environment, set `ZEPHYR_TIMELINE_TRACE=1`
for console events or `ZEPHYR_TIMELINE_OVERLAY=1` for a noninteractive
inspector (or both). Open a topic from a channel, then return, leaving
the feed untouched for a second after each animation. Repeat near the
end of history. Filter the console for `timeline ` and group by feed ID.

Blue outlines are live message rows, yellow outlines are activity groups,
and purple marks extra end space. Green is the requested row top and red
is the live top. During animation these show the underlying layout, not
the animated copies. Overlay-only mode keeps recent events available via
`expr scroller.layoutDebug?.dumpHistory()` in a feed breakpoint.

Compare BEGIN and ANIMATE, then check HANDOFF (live row top minus the
destination snapshot top just before reveal). DRIFT reports movement
over 2 points relative to that live baseline for the next second, not
placement error. STOP ends measurement on reader input, resize, departure
or expiry. Compare changes with PLACE/BIND/SCROLL, GEOMETRY and requested
versus applied SPACER events. A TIMEOUT means preparation reached its
deadline; it does not by itself establish a visible jump.

Run `make timeline-check` on a Mac with the display awake. It builds an
unsigned Debug app and opens a demo window, switching between the featured
topic and its channel twice. It checks that activity groups are present
only in the topic, the source-to-snapshot shift, handoff and post-reveal
drift are each at most 2 pt, and every transition settles and finishes.
Use `make timeline-check ARGS="--cycles 10 --window 1000x700"` for a
longer run, or `--trace .build/timeline.log` to check an existing run
with the matching cycle count. Use normal motion for this animation test.
The driver changes selection, not pointer focus; it does not test clicking
a specific summary or interrupting a transition.

For an iPhone simulator Debug build, launch with `-ScreenshotMode YES
-ScreenshotView topic -TimelineCycles 8` and `ZEPHYR_TIMELINE_TRACE=1`.
On branches with Chat appearance, add `-messageAppearance chat`. Capture
stdout and check with `--trace <path> --cycles 8`. The simulator app stays
open after printing completion. For the upper-bound case, omit TimelineCycles,
open the hardware channel, scroll to its oldest messages, and tap the Wind
vane topic header while its first bubble is in the lower half of the screen.
Check that the bubble stays put when the two preceding Radiation shield
posts collapse into a summary. Look for a height change during preparation,
a resize cancellation, or repeated offsets separated by the top inset.

### Reproduce a cold history replacement

Run `make timeline-check ARGS="--delay-ms 800 --preview-rows 6"` on Mac.
For iPhone Chat use `-TimelineDelayMS 800 -TimelinePreviewRows 4` with
the simulator arguments above. These Debug demo controls delay only message
requests and limit only the cached channel preview, not the server result.
Start a new process for each cold run. The first channel switch should
replace the preview with 11 rows; subsequent switches reuse loaded models.
Compare 200, 400, 800 and 1150 ms to move the response across animation
and reveal. Keep delays within the observation window: the driver switches
every two seconds and drift tracking ends one second after reveal.

Check a captured iPhone run with `python3 Scripts/timeline-check.py --trace
<path> --cycles 8 --preview-rows 4`. LOAD shows the cache state, row count
and time since feed creation. STALE_DISAPPEAR means a departing view tried
to retire a frame already owned by another view (or already gone). Watch
for MISSING followed by BIND to a neighbor and DRIFT after LOAD: even a
perfect final position can hide a visible detour.
