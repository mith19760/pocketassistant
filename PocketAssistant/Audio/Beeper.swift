import Foundation
import AVFoundation

/// Beeps generated as sine tones in code — no audio files needed.
final class Beeper {
    private var players: [AVAudioPlayer] = []

    /// One short beep: recording started.
    func single() { play(tones: [(880, 0.16)], gap: 0, volume: 0.6) }

    /// Two beeps: recording ended.
    func double() { play(tones: [(880, 0.12), (660, 0.14)], gap: 0.09, volume: 0.6) }

    /// Soft tick while the AI is still thinking.
    func tick() { play(tones: [(1400, 0.035)], gap: 0, volume: 0.25) }

    private func play(tones: [(Double, Double)], gap: Double, volume: Float) {
        let data = Self.makeWAV(tones: tones, gap: gap)
        guard let player = try? AVAudioPlayer(data: data) else { return }
        player.volume = volume
        player.prepareToPlay()
        player.play()
        players.removeAll { !$0.isPlaying }
        players.append(player)
    }

    /// Builds a 16-bit mono PCM WAV file in memory.
    private static func makeWAV(tones: [(Double, Double)], gap: Double, sampleRate: Double = 44_100) -> Data {
        var samples: [Int16] = []
        let fade = Int(sampleRate * 0.006)
        for (index, tone) in tones.enumerated() {
            let (frequency, seconds) = tone
            let count = Int(sampleRate * seconds)
            for i in 0..<count {
                var amplitude = 0.8
                if i < fade { amplitude *= Double(i) / Double(fade) }
                if i > count - fade { amplitude *= Double(count - i) / Double(fade) }
                let value = sin(2 * Double.pi * frequency * Double(i) / sampleRate) * amplitude
                samples.append(Int16(value * Double(Int16.max)))
            }
            if index < tones.count - 1 {
                samples.append(contentsOf: [Int16](repeating: 0, count: Int(sampleRate * gap)))
            }
        }

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1))                         // PCM
        append(UInt16(1))                         // mono
        append(UInt32(sampleRate))                // sample rate
        append(UInt32(sampleRate * 2))            // byte rate
        append(UInt16(2))                         // block align
        append(UInt16(16))                        // bits per sample
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for s in samples { append(s) }
        return data
    }
}
