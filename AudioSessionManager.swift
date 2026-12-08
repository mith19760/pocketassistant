import Foundation
import AVFoundation

/// Configures the shared audio session for listening + speaking through earphones,
/// and reports interruptions (calls, Siri) and route changes (earphones in/out).
final class AudioSessionManager {
    var onInterruptionBegan: (@MainActor () -> Void)?
    var onInterruptionEnded: (@MainActor () -> Void)?
    var onRouteChange: (@MainActor (AVAudioSession.RouteChangeReason) -> Void)?
    var onMediaServicesReset: (@MainActor () -> Void)?

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: session, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: session, queue: .main) { [weak self] note in
            self?.handleRouteChange(note)
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: session, queue: .main) { [weak self] _ in
            guard let cb = self?.onMediaServicesReset else { return }
            Task { @MainActor in cb() }
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,
                                mode: .default,
                                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker])
        try session.setActive(true)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if let cb = onInterruptionBegan { Task { @MainActor in cb() } }
        case .ended:
            // We always try to resume (the AI stays ON until you switch it off).
            if let cb = onInterruptionEnded { Task { @MainActor in cb() } }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            if let cb = onRouteChange { Task { @MainActor in cb(reason) } }
        default:
            break
        }
    }
}
