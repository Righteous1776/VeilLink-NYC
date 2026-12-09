import Foundation

/// Original synthesized gallery ambience and cues; no third-party recordings.
enum V15GalleryWave: String, CaseIterable {
    case atmosphere, entrance, approach, collect, complete, returnHome, unavailable
    static let sampleRate = 24000
    var duration: Double {
        switch self {
        case .atmosphere: return 8
        case .entrance: return 0.72
        case .approach: return 0.32
        case .collect: return 0.68
        case .complete: return 1.1
        case .returnHome: return 0.48
        case .unavailable: return 0.24
        }
    }
    init(cue: V15GalleryCue) {
        switch cue {
        case .entrance: self = .entrance
        case .approach: self = .approach
        case .collect: self = .collect
        case .complete: self = .complete
        case .returnHome: self = .returnHome
        case .unavailable: self = .unavailable
        }
    }
}

struct V15GalleryTone {
    let frequency: Double
    let onset: Double
    let duration: Double
    let amplitude: Double
    let overtone: Double
    var valid: Bool {
        frequency.isFinite && (40...2500).contains(frequency) &&
        onset.isFinite && (0...8).contains(onset) &&
        duration.isFinite && (0.02...8).contains(duration) &&
        amplitude.isFinite && (0...0.5).contains(amplitude) &&
        overtone.isFinite && (0...0.5).contains(overtone)
    }
    func sample(at time: Double) -> Double {
        guard valid, time >= onset, time < onset + duration else { return 0 }
        let t = time - onset
        let attack = min(1, t / min(0.035, duration * 0.25))
        let release = min(1, (duration - t) / min(0.16, duration * 0.45))
        let envelope = attack * release * exp(-1.5 * t / duration)
        let phase = 2 * Double.pi * frequency * t
        return amplitude * envelope * (sin(phase) + overtone * sin(phase * 2))
    }
}

enum V15GallerySynthesis {
    private static func tone(_ frequency: Double, _ onset: Double, _ duration: Double,
                             _ amplitude: Double = 0.18, _ overtone: Double = 0.14) -> V15GalleryTone {
        .init(frequency: frequency, onset: onset, duration: duration,
              amplitude: amplitude, overtone: overtone)
    }

    static func notes(_ wave: V15GalleryWave) -> [V15GalleryTone] {
        switch wave {
        case .atmosphere: return []
        case .entrance:
            return [tone(261.63, 0, 0.5), tone(392, 0.10, 0.52, 0.14), tone(523.25, 0.23, 0.47, 0.11)]
        case .approach:
            return [tone(659.25, 0, 0.19, 0.13), tone(783.99, 0.10, 0.20, 0.10)]
        case .collect:
            return [tone(440, 0, 0.36), tone(554.37, 0.10, 0.38), tone(659.25, 0.21, 0.43)]
        case .complete:
            return [tone(329.63, 0, 0.65), tone(440, 0.09, 0.72),
                    tone(554.37, 0.18, 0.75), tone(659.25, 0.33, 0.72, 0.13)]
        case .returnHome:
            return [tone(523.25, 0, 0.28, 0.12), tone(392, 0.13, 0.31, 0.13)]
        case .unavailable:
            return [tone(220, 0, 0.20, 0.08, 0.05)]
        }
    }

    private static func atmosphere(_ time: Double) -> Double {
        // Frequencies and modulation are exact multiples of 1 / 8 Hz.
        // The generated loop joins at the same phase, without a hard seam.
        let p = 2 * Double.pi * time
        let slow = 0.70 + 0.30 * cos(p * 0.25)
        let padA = sin(p * 55) * 0.065
        let padB = sin(p * 82.5) * 0.037
        let padC = sin(p * 110) * 0.021
        let high = sin(p * 165) * (0.008 + 0.005 * cos(p * 0.375))
        return (padA + padB + padC) * slow + high
    }

    static func samples(_ wave: V15GalleryWave) -> [Int16] {
        let count = Int(wave.duration * Double(V15GalleryWave.sampleRate))
        let notes = notes(wave)
        var result = [Int16]()
        result.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(V15GalleryWave.sampleRate)
            let raw: Double
            if wave == .atmosphere { raw = atmosphere(t) }
            else { raw = notes.reduce(0) { $0 + $1.sample(at: t) } }
            let bounded = max(-0.85, min(0.85, raw))
            result.append(Int16((bounded * Double(Int16.max)).rounded()))
        }
        return result
    }

    static func wav(_ wave: V15GalleryWave) -> Data {
        let samples = samples(wave)
        let dataLength = samples.count * 2
        var bytes = Data()
        bytes.reserveCapacity(44 + dataLength)
        func string(_ value: String) { bytes.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) {
            bytes.append(UInt8(truncatingIfNeeded: value))
            bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        func u32(_ value: UInt32) {
            for offset in [0, 8, 16, 24] {
                bytes.append(UInt8(truncatingIfNeeded: value >> offset))
            }
        }
        string("RIFF")
        u32(UInt32(36 + dataLength))
        string("WAVE")
        string("fmt ")
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(V15GalleryWave.sampleRate))
        u32(UInt32(V15GalleryWave.sampleRate * 2))
        u16(2)
        u16(16)
        string("data")
        u32(UInt32(dataLength))
        for sample in samples { u16(UInt16(bitPattern: sample)) }
        return bytes
    }
}

struct V15GalleryAudioAdmission {
    private var lastTime: Double?
    private var current: V15GalleryCue?
    private var deadline: Double = 0
    mutating func admit(_ event: V15GalleryCueEvent) -> Bool {
        guard event.time.isFinite, event.time >= 0,
              event.time >= (lastTime ?? 0) else { return false }
        lastTime = event.time
        if event.time < deadline, let current, current.priority > event.cue.priority {
            return false
        }
        current = event.cue
        deadline = event.time + V15GalleryWave(cue: event.cue).duration
        return true
    }
    mutating func reset() {
        lastTime = nil
        current = nil
        deadline = 0
    }
}
