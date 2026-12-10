import Foundation
import AVFoundation
import UIKit

/// Every confirmation in FEAST: a haptic and a short sound for each thing that happens.
/// The same tones as LIFT, so the family sounds alike.
/// Sounds are made on the fly (no audio files), play over your music without stopping it and
/// work with the phone on silent. Switch them off in You › Sounds.
@MainActor
enum Feedback {
    enum Event {
        case added, water, scanned, saved, selection, deleted, warning, celebrate, goalHit
    }

    static let soundsKey = "feast.sounds"
    static var soundsOn: Bool {
        UserDefaults.standard.object(forKey: soundsKey) as? Bool ?? true
    }

    static func play(_ e: Event) {
        haptic(e)
        if soundsOn { Tones.shared.play(notes(e)) }
    }

    // MARK: Haptics

    private static func haptic(_ e: Event) {
        switch e {
        case .added, .water: impact(.medium)
        case .scanned: impact(.light)
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .saved, .goalHit: notify(.success)
        case .celebrate:
            notify(.success)
            pattern([.medium, .heavy, .rigid], gap: 0.12, after: 0.25)
        case .deleted: impact(.rigid)
        case .warning: notify(.warning)
        }
    }

    private static func impact(_ s: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: s).impactOccurred()
    }

    private static func notify(_ t: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(t)
    }

    private static func pattern(_ styles: [UIImpactFeedbackGenerator.FeedbackStyle], gap: Double, after: Double = 0) {
        for (i, s) in styles.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + after + gap * Double(i)) { impact(s) }
        }
    }

    // MARK: Sounds

    /// Notes for each event: (frequency Hz, start s, length s, loudness 0…1).
    private static func notes(_ e: Event) -> [Tones.Note] {
        typealias N = Tones.Note
        switch e {
        case .added: return [N(1319, 0, 0.07, 0.5)]
        case .water: return [N(1568, 0, 0.05, 0.3), N(1976, 0.05, 0.08, 0.25)]
        case .scanned: return [N(1760, 0, 0.05, 0.35)]
        case .saved: return [N(988, 0, 0.08, 0.4), N(1319, 0.07, 0.12, 0.4)]
        case .selection: return [N(1100, 0, 0.04, 0.25)]
        case .deleted: return [N(587, 0, 0.08, 0.4), N(440, 0.07, 0.12, 0.4)]
        case .warning: return [N(330, 0, 0.12, 0.5), N(330, 0.16, 0.12, 0.5)]
        case .goalHit: return [N(784, 0, 0.1, 0.5), N(1175, 0.09, 0.16, 0.5)]
        case .celebrate: return [N(523, 0, 0.12, 0.5), N(659, 0.11, 0.12, 0.5), N(784, 0.22, 0.12, 0.5),
                                 N(1047, 0.33, 0.55, 0.6), N(1319, 0.33, 0.55, 0.3)]
        }
    }
}

/// A tiny synthesiser: soft bell-like tones (sine with a little overtone, quick attack, smooth decay).
@MainActor
final class Tones {
    static let shared = Tones()

    struct Note {
        let freq: Double, at: Double, length: Double, level: Double
        init(_ freq: Double, _ at: Double, _ length: Double, _ level: Double) {
            self.freq = freq; self.at = at; self.length = length; self.level = level
        }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var ready = false

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func play(_ notes: [Note]) {
        guard !notes.isEmpty, prepare(), let buffer = render(notes) else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }

    /// Plays over other audio (music keeps going) and through the silent switch.
    private func prepare() -> Bool {
        let session = AVAudioSession.sharedInstance()
        if !ready {
            try? session.setCategory(.playback, options: [.mixWithOthers])
            ready = true
        }
        try? session.setActive(true)
        if !engine.isRunning {
            do { try engine.start() } catch { return false }
        }
        return true
    }

    private func render(_ notes: [Note]) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let total = (notes.map { $0.at + $0.length }.max() ?? 0) + 0.02
        let frames = AVAudioFrameCount(total * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let out = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        for i in 0..<Int(frames) { out[i] = 0 }
        for n in notes {
            let start = Int(n.at * rate), count = Int(n.length * rate)
            for k in 0..<count where start + k < Int(frames) {
                let t = Double(k) / rate
                let attack = min(1, t / 0.005)
                let decay = exp(-t * 5.5 / n.length)
                let wave = sin(2 * .pi * n.freq * t) + 0.25 * sin(4 * .pi * n.freq * t)
                out[start + k] += Float(wave * attack * decay * n.level * 0.3)
            }
        }
        for i in 0..<Int(frames) { out[i] = max(-1, min(1, out[i])) }
        return buffer
    }
}
