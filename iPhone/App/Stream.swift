import AVFoundation
import MediaPlayer
import UIKit

/// Plays radio and free songs with the iPhone's own player. Nothing here needs YouTube.
@MainActor final class Stream: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    var onTime: ((_ time: Double, _ length: Double) -> Void)?
    var onEnd: (() -> Void)?
    var onFail: (() -> Void)?
    var onPause: (() -> Void)?
    var onTitle: ((String) -> Void)?
    var onCommand: ((String, Double) -> Void)?
    private let player = AVPlayer()
    private var watching: [NSKeyValueObservation] = [], notes: [NSObjectProtocol] = [], targets: [(MPRemoteCommand, Any)] = []
    private(set) var on = false
    private var wanted = false
    private var words: AVPlayerItemMetadataOutput?

    override init() {
        super.init()
        player.allowsExternalPlayback = false
        // Some stations also send a picture: keep the sound going when the app is hidden.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.on, self.player.timeControlStatus == .playing, self.player.currentItem?.status == .readyToPlay, t.seconds > 0 else { return }
                let d = self.player.currentItem?.duration.seconds ?? 0
                self.onTime?(t.seconds, d.isFinite ? d : 0)
            }
        }
        watching.append(player.observe(\.timeControlStatus) { [weak self] p, _ in
            DispatchQueue.main.async { guard let self, self.on, self.wanted, p.timeControlStatus == .paused, p.currentItem?.status == .readyToPlay else { return }; self.onPause?() }
        })
    }
    func play(_ url: URL, from t: Double) {
        forget()
        on = true; wanted = true
        let i = AVPlayerItem(url: url)
        let words = AVPlayerItemMetadataOutput(identifiers: nil)
        words.setDelegate(self, queue: .main)
        i.add(words)
        self.words = words
        watching.append(i.observe(\.status) { [weak self] i, _ in
            DispatchQueue.main.async { if i.status == .failed, self?.player.currentItem === i { log("stream failed: \(i.error?.localizedDescription ?? "?")"); self?.onFail?() } }
        })
        notes.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: i, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.wanted = false; self?.onEnd?() } })
        player.replaceCurrentItem(with: i)
        if t > 1 { player.seek(to: CMTime(seconds: t, preferredTimescale: 10)) }
        player.play()
        buttons(true)
    }
    func pause() { wanted = false; player.pause(); MPNowPlayingInfoCenter.default().playbackState = .paused }
    func resume() { wanted = true; player.play(); MPNowPlayingInfoCenter.default().playbackState = .playing }
    func seek(_ t: Double) { player.seek(to: CMTime(seconds: t, preferredTimescale: 10)) }
    /// Hands the lock screen back to the YouTube page.
    func stop() {
        guard on else { return }
        on = false; wanted = false
        forget(); player.pause(); player.replaceCurrentItem(with: nil)
        buttons(false)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    private func forget() {
        words?.setDelegate(nil, queue: nil); words = nil
        if watching.count > 1 { watching.removeLast(watching.count - 1) }
        notes.forEach(NotificationCenter.default.removeObserver); notes = []
    }
    /// What the lock screen and car show.
    func about(_ title: String, _ by: String, _ art: UIImage?, live: Bool, length: Double, time: Double) {
        guard on else { return }
        var m: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: by, MPNowPlayingInfoPropertyIsLiveStream: live, MPNowPlayingInfoPropertyElapsedPlaybackTime: time, MPNowPlayingInfoPropertyPlaybackRate: wanted ? 1.0 : 0.0]
        if length > 0 { m[MPMediaItemPropertyPlaybackDuration] = length }
        if let art { m[MPMediaItemPropertyArtwork] = Stream.artwork(art) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = m
    }
    /// iOS asks for the picture on another thread, so this must not belong to the main one.
    private nonisolated static func artwork(_ i: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: i.size) { _ in i } }
    private func buttons(_ yes: Bool) {
        targets.forEach { $0.0.removeTarget($0.1) }; targets = []
        guard yes else { return }
        let c = MPRemoteCommandCenter.shared()
        for (b, n) in [(c.playCommand, "play"), (c.pauseCommand, "pause"), (c.nextTrackCommand, "next"), (c.previousTrackCommand, "previous")] {
            b.isEnabled = true
            targets.append((b, b.addTarget { [weak self] _ in DispatchQueue.main.async { self?.onCommand?(n, 0) }; return .success }))
        }
        targets.append((c.changePlaybackPositionCommand, c.changePlaybackPositionCommand.addTarget { [weak self] e in
            let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            DispatchQueue.main.async { self?.onCommand?("seek", t) }
            return .success
        }))
    }
    /// Many stations send the name of the song they are playing.
    nonisolated func metadataOutput(_ o: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups g: [AVTimedMetadataGroup], from t: AVPlayerItemTrack?) {
        let items = g.flatMap(\.items), from = ObjectIdentifier(o)
        Task { @MainActor in
            // The last station can still send a name after a switch.
            guard words.map(ObjectIdentifier.init) == from else { return }
            for i in items where i.identifier == .icyMetadataStreamTitle || i.commonKey == .commonKeyTitle {
                // "Song | SomeSite.Info - Song | SomeSite.Info": only the song is wanted.
                if let s = try? await i.load(.stringValue)?.components(separatedBy: " | ").first?.trimmingCharacters(in: .whitespacesAndNewlines), s.count > 3, s.count < 120 { onTitle?(s); return }
            }
        }
    }
}
