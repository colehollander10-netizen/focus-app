#if canImport(AppKit)
import AVFoundation
import FocusCore

/// Locally synthesized mono loops. The generator runs off the UI thread and
/// the player is retained during the fade so a pause never cuts off a sample.
@MainActor
final class AmbientPlayer {
    private var current: Soundscape = .off
    private var volume: Float = 0
    private var player: AVAudioPlayer?
    private var loading: Task<Void, Never>?

    func update(sound: Soundscape, volume: Float) {
        let level = min(1, max(0, volume))
        if current == sound {
            if self.volume != level { player?.setVolume(level, fadeDuration: 0.25); self.volume = level }
            return
        }
        loading?.cancel()
        current = sound
        self.volume = level
        if let old = player {
            old.setVolume(0, fadeDuration: 1.2)
            Task { try? await Task.sleep(for: .seconds(1.3)); old.stop() }
            player = nil
        }
        guard sound != .off else { return }
        loading = Task { [weak self] in
            let data = await Task.detached(priority: .utility) { AmbientPlayer.loop(sound) }.value
            guard !Task.isCancelled, let self, let audio = try? AVAudioPlayer(data: data) else { return }
            player = audio
            audio.numberOfLoops = -1
            audio.volume = 0
            audio.play()
            audio.setVolume(self.volume, fadeDuration: 1.5)
        }
    }

    nonisolated static func loop(_ sound: Soundscape) -> Data {
        let rate = 24000, count = rate * 24
        var wave = Data()
        func word<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { wave.append(contentsOf: $0) }
        }
        wave.append(contentsOf: "RIFF".utf8)
        word(UInt32(36 + count * 2))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1))
        word(UInt32(rate)); word(UInt32(rate * 2)); word(UInt16(2)); word(UInt16(16))
        wave.append(contentsOf: "data".utf8); word(UInt32(count * 2))
        var seed: UInt32 = 7341
        var low = 0.0, mid = 0.0, slow = 0.0, impulse = 0.0, phase = 0.0, pitch = 0.0
        var samples = [Int16]()
        samples.reserveCapacity(count)
        for i in 0..<count {
            seed = 1664525 &* seed &+ 1013904223
            let noise = Double(Int32(bitPattern: seed)) / 2147483648
            let t = Double(i) / Double(rate)
            low += (noise - low) * 0.018
            mid += (noise - mid) * 0.23
            slow += (low - slow) * 0.002
            let value: Double
            switch sound {
            case .brown: value = (low - slow) * 1.9
            case .rain:
                if seed < 7000000 { impulse = 0.09; pitch = 0.55 + abs(mid) }
                impulse *= 0.989
                phase += pitch
                value = (0.19 * mid + 0.075 * noise + 0.35 * low) * (1 + 0.13 * sin(t * 1.3)) + impulse * sin(phase)
            case .fire:
                if seed < 1100000 { impulse = 0.36 }
                impulse *= 0.991
                value = (low - slow) * 1.5 + noise * impulse + mid * 0.06
            case .cafe:
                // Filtered room murmur, intermittent steam and a quiet ceramic clink.
                if seed < 44000 { impulse = 0.045; pitch = 0.38 + abs(low) }
                impulse *= 0.9995
                phase += pitch
                let steam = max(0, sin(t * 0.785) - 0.76)
                value = (low - slow) * (1.1 + 0.25 * sin(t * 2.1)) + mid * (0.07 + steam) + impulse * sin(phase)
            case .off: value = 0
            }
            let edge = min(1, Double(min(i, count - 1 - i)) / 240)
            samples.append(Int16(clamping: Int(value * edge * 28000)).littleEndian)
        }
        samples.withUnsafeBytes { wave.append(contentsOf: $0) }
        return wave
    }
}
#endif
