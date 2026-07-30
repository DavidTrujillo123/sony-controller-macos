import CoreAudio
import Foundation

/// Bridges Bluetooth connection state to CoreAudio volume control.
///
/// CoreAudio can take a moment to enumerate a newly-connected Bluetooth
/// device, so lookup is retried a few times with a short delay rather than
/// giving up on the first miss.
@MainActor
final class VolumeController: ObservableObject {
    @Published private(set) var volume: Float?
    @Published private(set) var isAvailable = false

    private let locator: SonyAudioDeviceLocating
    private let audioService: AudioVolumeControlling
    private let maxLookupAttempts: Int
    private let retryDelayNanoseconds: UInt64

    private var currentDeviceID: AudioDeviceID?
    private var lookupTask: Task<Void, Never>?

    init(
        locator: SonyAudioDeviceLocating,
        audioService: AudioVolumeControlling,
        maxLookupAttempts: Int = 4,
        retryDelayNanoseconds: UInt64 = 500_000_000
    ) {
        self.locator = locator
        self.audioService = audioService
        self.maxLookupAttempts = maxLookupAttempts
        self.retryDelayNanoseconds = retryDelayNanoseconds
    }

    @discardableResult
    func deviceConnected() -> Task<Void, Never> {
        lookupTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.lookupDevice()
        }
        lookupTask = task
        return task
    }

    func deviceDisconnected() {
        lookupTask?.cancel()
        lookupTask = nil
        audioService.stopObservingVolume()
        currentDeviceID = nil
        volume = nil
        isAvailable = false
    }

    func setVolume(_ newValue: Float) {
        guard let deviceID = currentDeviceID else { return }
        let clamped = min(1, max(0, newValue))
        volume = clamped
        audioService.setVolume(clamped, for: deviceID)
    }

    private func lookupDevice() async {
        for attempt in 0..<maxLookupAttempts {
            if Task.isCancelled { return }

            if let deviceID = locator.findSonyOutputDevice() {
                attach(to: deviceID)
                return
            }

            if attempt < maxLookupAttempts - 1 {
                try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            }
        }
    }

    private func attach(to deviceID: AudioDeviceID) {
        currentDeviceID = deviceID
        volume = audioService.volume(for: deviceID)
        isAvailable = volume != nil
        audioService.startObservingVolume(for: deviceID) { [weak self] newVolume in
            self?.volume = newVolume
        }
    }
}
