import AVFoundation
import UIKit

/// A short, original chime played with the success haptic when a task is logged.
/// Synthesized in code (soft bell-like tones), so there's no audio file. Uses the ambient
/// audio session: it mixes with music and stays silent when the ringer switch is off.
@MainActor
final class CelebrationChime {
    static let shared = CelebrationChime()

    /// AppStorage key for Profile › "Celebration sound". On by default.
    static let enabledKey = "celebrationSound"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Three gentle rising variations, rotated so it doesn't get repetitive. Frequencies in Hz.
    static let variations: [[Double]] = [
        [1046.5, 1318.5, 1568.0],   // C6 E6 G6
        [1174.7, 1480.0, 1760.0],   // D6 F#6 A6
        [1318.5, 1568.0, 2093.0],   // E6 G6 C7
    ]

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var buffers: [AVAudioPCMBuffer] = []
    private var next = 0
    private var isSetUp = false

    /// Haptic and chime together. The haptic always plays; the sound only when it's switched on.
    func play() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        guard Self.isEnabled else { return }
        setUpIfNeeded()
        guard isSetUp, !buffers.isEmpty else { return }
        let buffer = buffers[next % buffers.count]
        next += 1
        if !engine.isRunning { try? engine.start() }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }

    private func setUpIfNeeded() {
        guard !isSetUp else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.35
            buffers = Self.variations.compactMap { makeBuffer(notes: $0) }
            try engine.start()
            isSetUp = true
        } catch {
            isSetUp = false
        }
    }

    /// Notes 70 ms apart, each a sine with a soft overtone and a quick bell-like decay.
    private func makeBuffer(notes: [Double]) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let spacing = 0.07
        let ring = 0.45
        let total = Int((spacing * Double(notes.count - 1) + ring) * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(total)
        for i in 0..<total { samples[i] = 0 }
        for (index, frequency) in notes.enumerated() {
            let start = Int(spacing * Double(index) * sampleRate)
            let length = min(Int(ring * sampleRate), total - start)
            for n in 0..<length {
                let t = Double(n) / sampleRate
                let attack = min(1, t / 0.004)
                let envelope = attack * exp(-t * 9)
                let tone = sin(2 * .pi * frequency * t) + 0.25 * sin(2 * .pi * frequency * 2 * t)
                samples[start + n] += Float(tone * envelope * 0.3)
            }
        }
        return buffer
    }
}
