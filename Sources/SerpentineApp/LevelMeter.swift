import AVFoundation
import CoreAudio
import RazerKit

/// Shows how loud the microphone is. Nothing is recorded or stored.
@MainActor
final class LevelMeter: ObservableObject {
    @Published var level: Float = 0       // 0…1
    @Published var isRunning = false
    @Published var problem: String?
    private var engine: AVAudioEngine?
    private var starting: Task<Void, Never>?

    func start(_ endpoint: AudioEndpoint) {
        stop()
        starting = Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            // Someone may have left this screen while macOS was asking.
            guard !Task.isCancelled else { return }
            guard allowed else {
                problem = "Allow Serpentine in System Settings → Privacy & Security → Microphone, then try again."
                return
            }
            do { try begin(endpoint) } catch { problem = "The microphone couldn’t start: \(error.localizedDescription)" }
        }
    }

    private func begin(_ endpoint: AudioEndpoint) throws {
        let engine = AVAudioEngine()
        try engine.inputNode.auAudioUnit.setDeviceID(endpoint.id)
        let format = engine.inputNode.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw RazerError.disconnected }
        // Runs on the audio thread, so it must not belong to the main actor.
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] buffer, _ in
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var peak: Float = 0
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
            // -60 dB maps to 0 and full scale to 1.
            let level = max(0, 1 + 20 * log10(max(peak, 0.000_01)) / 60)
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.level = max(level, self.level * 0.85)
            }
        }
        try engine.start()
        self.engine = engine
        problem = nil
        isRunning = true
    }

    func stop() {
        starting?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRunning = false
        level = 0
    }
}
