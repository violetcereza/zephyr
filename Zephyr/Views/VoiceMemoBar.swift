import AVFoundation
import SwiftUI

@MainActor @Observable
final class VoiceMemo {
    enum Phase { case idle, starting, recording, finishing, review, playing, uploading }
    private(set) var phase = Phase.idle
    var active: Bool { phase != .idle }
    private(set) var duration = 0.0
    private(set) var position = 0.0
    var error: String?


    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var work: Task<Void, Never>?
    private var sessionActive = false

    static func time(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    private static func newFile() -> URL {
        URL.temporaryDirectory.appendingPathComponent("Voice-Memo-\(UUID()).m4a")
    }

    func record() {
        guard [.idle, .review, .playing].contains(phase) else { return }
        pause()
        phase = .starting
        work = Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard granted else {
                recover("Allow microphone access in Settings to record a voice memo.")
                return
            }
            let url = Self.newFile()
            do {
                #if !os(macOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothHFP])
                try session.setActive(true)
                sessionActive = true
                #endif
                let input = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64000,
                ])
                guard input.record() else { throw CocoaError(.fileWriteUnknown) }
                recorder = input
                phase = .recording
                while !Task.isCancelled {
                    if !input.isRecording {
                        stop()
                        return
                    }
                    duration = (player?.duration ?? 0) + input.currentTime
                    try? await Task.sleep(for: .milliseconds(100))
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                recover("Couldn’t start recording. Check your microphone and available storage.")
            }
        }
    }

    func stop() {
        guard let recorder else { return }
        work?.cancel()
        recorder.stop()
        self.recorder = nil
        deactivate()
        phase = .finishing
        let segment = recorder.url
        let previous = player?.url
        work = Task {
            let output = previous == nil ? segment : Self.newFile()
            do {
                if let previous {
                    defer { try? FileManager.default.removeItem(at: segment) }
                    try await Self.join([previous, segment], into: output)
                }
                try Task.checkCancellation()
                let audio = try AVAudioPlayer(contentsOf: output)
                guard audio.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                player = audio
                duration = audio.duration
                position = 0
                phase = .review
                if let previous { try? FileManager.default.removeItem(at: previous) }
            } catch {
                try? FileManager.default.removeItem(at: output)
                if !Task.isCancelled { recover("Couldn’t save this recording. Please try again.") }
            }
        }
    }

    // Keep the prior take playable until the combined file has been validated.
    private static func join(_ urls: [URL], into output: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CocoaError(.fileWriteUnknown) }
        for url in urls {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let range = try await source.load(.timeRange)
            try track.insertTimeRange(range, of: source, at: composition.duration)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A)
        else { throw CocoaError(.fileWriteUnknown) }
        try await export.export(to: output, as: .m4a)
    }

    func togglePlayback() {
        if phase == .playing { pause(); return }
        guard phase == .review, let player else { return }
        if position >= duration { seek(0) }
        do {
            #if !os(macOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            sessionActive = true
            #endif
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
            phase = .playing
            work = Task {
                while !Task.isCancelled {
                    guard player.isPlaying else {
                        pause()
                        seek(0)
                        return
                    }
                    position = player.currentTime
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        } catch {
            recover("Couldn’t play the voice memo.")
        }
    }

    func seek(_ time: Double) {
        position = min(duration, max(0, time))
        player?.currentTime = position
    }

    private func pause() {
        guard phase == .playing else { return }
        work?.cancel()
        player?.pause()
        deactivate()
        phase = .review
    }

    func background() {
        if phase == .starting {
            work?.cancel()
            phase = player == nil ? .idle : .review
        }
        stop()
        pause()
    }

    func beginUpload() -> URL? {
        pause()
        guard phase == .review, let url = player?.url else { return nil }
        phase = .uploading
        return url
    }

    func isUploading(_ url: URL) -> Bool {
        phase == .uploading && player?.url == url
    }

    func uploadEnded(_ url: URL) {
        if isUploading(url) { phase = .review }
    }

    private func recover(_ message: String) {
        deactivate()
        duration = player?.duration ?? 0
        phase = player == nil ? .idle : .review
        error = message
    }

    private func deactivate() {
        #if !os(macOS)
        guard sessionActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionActive = false
        #endif
    }

    func discard() {
        work?.cancel()
        recorder?.stop()
        player?.stop()
        deactivate()
        for url in [recorder?.url, player?.url].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
        recorder = nil
        player = nil
        duration = 0
        position = 0
        phase = .idle
    }
}

struct VoiceMemoBar: View {
    let memo: VoiceMemo
    let cancelSize: CGFloat
    let send: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var reviewing: Bool {
        [.review, .playing, .uploading].contains(memo.phase)
    }

    var body: some View {
        HStack(spacing: 9) {
            if reviewing {
                Button(action: memo.discard) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: cancelSize, height: cancelSize)
                        .composeGlass(in: Circle())
                }
                .accessibilityLabel("Discard voice memo")
                .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                if reviewing {
                    reviewControls
                } else {
                    Spacer(minLength: 0)
                    if memo.phase == .recording {
                        Text(VoiceMemo.time(memo.duration))
                            .foregroundStyle(.red)
                            .accessibilityLabel("Recording, \(VoiceMemo.time(memo.duration))")
                        Button(action: memo.stop) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .frame(width: 26, height: 26)
                                .background(.red.opacity(0.30), in: Circle())
                        }
                        .accessibilityLabel("Stop recording")
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .font(.subheadline.monospacedDigit())
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .composeGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(memo.phase == .uploading)
        .animation(reduceMotion ? nil : .snappy, value: reviewing)
        .onChange(of: scenePhase) {
            if scenePhase == .background { memo.background() }
        }
    }

    @ViewBuilder private var reviewControls: some View {
        let playing = memo.phase == .playing
        Button(action: memo.togglePlayback) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 11))
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.13), in: Circle())
        }
        .accessibilityLabel(playing ? "Pause" : "Play voice memo")
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 10)
            let offset = width * min(1, memo.position / max(0.001, memo.duration))
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.35)).frame(height: 3)
                Capsule().fill(.primary).frame(width: offset + 5, height: 3)
                Circle().fill(.primary).frame(width: 10, height: 10).offset(x: offset)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                memo.seek((value.location.x - 5) / width * memo.duration)
            })
        }
        .frame(height: 36)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(VoiceMemo.time(memo.position)) of \(VoiceMemo.time(memo.duration))")
        .accessibilityAdjustableAction { direction in
            memo.seek(memo.position + (direction == .increment ? 1 : -1))
        }
        Button(action: memo.record) {
            HStack(spacing: 3) {
                Image(systemName: "plus").font(.caption2.bold())
                Text(VoiceMemo.time(memo.duration))
            }
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(minHeight: 23)
            .background(.primary.opacity(0.13), in: Capsule())
        }
        .accessibilityLabel("Continue recording, \(VoiceMemo.time(memo.duration))")
        Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 23)
                .background(.blue, in: Capsule())
        }
        .accessibilityLabel("Send voice memo")
        .keyboardShortcut(.return, modifiers: .command)
    }
}
