import AudioToolbox
import AVFoundation

/// Rings the end of a rest or a hold over their music, which goes down for it. iOS plays an alert as loud as the ringer is set
/// and pauses the music around it, so in a gym all they'd notice is the pause.
/// Only with something else playing: otherwise the alert's own sound does it, and stays quiet in silent mode.
@MainActor
final class Ring {
    private var audio: AVAudioSession { .sharedInstance() }
    private var player: AVAudioPlayer?
    private var before: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var ending: Task<Void, Never>?
    /// Ready to ring, and nothing has been heard yet.
    private(set) var isReady = false
    var isRinging: Bool { player != nil && !isReady }

    /// False when it can't, or needn't. Starting beside the music is allowed in the background; taking over from it isn't.
    func prepare() -> Bool {
        guard !isReady else { return true }
        guard !Sound.isQuiet, !PhoneMic.isOpen, audio.isOtherAudioPlaying else { return false }
        finish()
        before = (audio.category, audio.mode, audio.categoryOptions)
        do {
            try audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try audio.setActive(true)
            let p = try AVAudioPlayer(contentsOf: Sound.timer.url)
            guard p.prepareToPlay() else { finish(); return false }
            player = p
        } catch { finish(); return false }
        isReady = true
        return true
    }

    func play() {
        guard isReady, let player else { return }
        isReady = false
        try? audio.setCategory(.playback, mode: .default, options: .duckOthers)
        if !player.play() { Sound.timer.play() }
        // The alert is silent now, so it doesn't buzz either.
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(player.duration + 0.1))
            if !Task.isCancelled { self?.finish() }
        }
    }

    /// The timer changed before it rang. One that's already ringing goes on.
    func cancel() { if isReady { finish() } }

    private func finish() {
        ending?.cancel(); ending = nil
        isReady = false
        player?.stop(); player = nil
        guard let (category, mode, options) = before else { return }
        before = nil
        // The coach's voice or the microphone may have taken over meanwhile.
        guard audio.category == .playback, audio.mode == .default else { return }
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(category, mode: mode, options: options)
    }
}
