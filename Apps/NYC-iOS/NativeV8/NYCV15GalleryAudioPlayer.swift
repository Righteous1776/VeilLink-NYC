import Foundation
import AVFoundation
import UIKit

/// Owns gallery-only players, without replacing the app's shared audio session.
final class V15GalleryAudioPlayer {
    private var ambient: AVAudioPlayer?
    private var effect: AVAudioPlayer?
    private var clips: [V15GalleryWave: Data] = [:]
    private var gate = V15GalleryAudioAdmission()
    private var preferences = V15GalleryPreferences()
    private var active = false
    private var generation: UInt64 = 0
    private var interruption: NSObjectProtocol?
    private var routeChange: NSObjectProtocol?
    private(set) var available = true

    init() {
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        }
        routeChange = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.handleRoute(note)
        }
    }

    deinit {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let routeChange { NotificationCenter.default.removeObserver(routeChange) }
        ambient?.stop()
        effect?.stop()
    }

    func configure(_ value: V15GalleryPreferences) {
        guard value.valid else { return }
        preferences = value
        ambient?.volume = Float(value.ambienceVolume)
        effect?.volume = Float(value.effectsVolume)
        if !value.sound.effects {
            effect?.stop()
            effect = nil
        }
        if !value.sound.ambient {
            ambient?.stop()
            ambient = nil
        } else if active {
            startAmbient()
        }
    }

    func activate(_ value: Bool) {
        generation &+= 1
        active = value
        gate.reset()
        if value {
            if preferences.sound.ambient { startAmbient() }
        } else {
            ambient?.stop()
            ambient = nil
            effect?.stop()
            effect = nil
        }
    }

    private func bytes(_ wave: V15GalleryWave) -> Data {
        if let existing = clips[wave] { return existing }
        let data = V15GallerySynthesis.wav(wave)
        clips[wave] = data
        return data
    }

    private func startAmbient() {
        guard active, preferences.sound.ambient, ambient == nil else { return }
        do {
            let player = try AVAudioPlayer(data: bytes(.atmosphere))
            player.numberOfLoops = -1
            player.volume = Float(preferences.ambienceVolume)
            player.prepareToPlay()
            guard player.play() else { available = false; return }
            ambient = player
            available = true
        } catch {
            available = false
        }
    }

    func play(_ events: [V15GalleryCueEvent]) {
        guard active else { return }
        for event in events {
            guard gate.admit(event) else { continue }
            if preferences.haptics { feedback(event.cue) }
            guard preferences.sound.effects else { continue }
            do {
                let player = try AVAudioPlayer(data: bytes(.init(cue: event.cue)))
                player.volume = Float(preferences.effectsVolume)
                player.prepareToPlay()
                effect?.stop()
                if player.play() {
                    effect = player
                    available = true
                } else { available = false }
            } catch {
                available = false
            }
        }
    }

    private func feedback(_ cue: V15GalleryCue) {
        switch cue {
        case .collect, .complete:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .unavailable:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .entrance, .returnHome:
            UISelectionFeedbackGenerator().selectionChanged()
        case .approach:
            break
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            ambient?.stop()
            ambient = nil
            effect?.stop()
            effect = nil
            gate.reset()
        } else if active,
                  let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
            startAmbient()
        }
    }

    private func handleRoute(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        // Do not unexpectedly transfer gallery audio to the speaker.
        ambient?.stop()
        ambient = nil
        effect?.stop()
        effect = nil
        gate.reset()
    }

    func trim() {
        clips.removeAll(keepingCapacity: false)
    }
}
