import AudioToolbox
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import OSLog

public enum AudioCaptureError: Error, LocalizedError, Sendable {
    case invalidTargetFormat
    case converterCreationFailed
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidTargetFormat:
            return "Could not construct 16 kHz mono Float32 audio format."
        case .converterCreationFailed:
            return "Could not create audio format converter for the selected microphone."
        case .engineStartFailed(let msg):
            return "Could not start microphone capture: \(msg)"
        }
    }
}

private final class AudioTapConverterBox: @unchecked Sendable {
    let converter: AVAudioConverter
    let targetFormat: AVAudioFormat
    let ratio: Double

    init(converter: AVAudioConverter, targetFormat: AVAudioFormat, ratio: Double) {
        self.converter = converter
        self.targetFormat = targetFormat
        self.ratio = ratio
    }
}

/// Captures microphone input strictly during active dictation and converts it to 16 kHz mono Float32 `[-1, 1]`.
/// Never keeps `AVAudioEngine` running while idle so Bluetooth headsets (e.g. AirPods) stay on high-quality A2DP.
public final class AudioCaptureService: @unchecked Sendable {
    private static let logger = Logger(subsystem: "dev.hark.app", category: "AudioCapture")

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private var smoothedRMS: Float = 0

    public init() {}

    deinit {
        stop()
    }

    public func start(
        deviceUID: String?,
        onSamples: @escaping @Sendable ([Float]) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void,
        onConfigurationChanged: @escaping @Sendable () -> Void
    ) throws {
        stop()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        if let deviceID = AudioDeviceManager.deviceID(forUID: deviceUID),
           let audioUnit = inputNode.audioUnit
        {
            var mutableDeviceID = deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &mutableDeviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                Self.logger.warning("Failed to bind custom input device (OSStatus \(status)); using system default.")
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.engineStartFailed("Selected input device reported an invalid audio format.")
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioCaptureError.invalidTargetFormat
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterCreationFailed
        }

        let bufferSize: AVAudioFrameCount = 2048
        let converterBox = AudioTapConverterBox(
            converter: converter,
            targetFormat: targetFormat,
            ratio: targetFormat.sampleRate / inputFormat.sampleRate
        )

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let outputFrameCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * converterBox.ratio)) + 64
            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: converterBox.targetFormat,
                frameCapacity: outputFrameCapacity
            ) else { return }

            var error: NSError?
            var consumed = false
            let status = converterBox.converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error,
                  convertedBuffer.frameLength > 0,
                  let channelData = convertedBuffer.floatChannelData?[0]
            else { return }

            let count = Int(convertedBuffer.frameLength)
            var samples = [Float](repeating: 0, count: count)
            var sumSquares: Float = 0
            for i in 0..<count {
                let s = max(-1.0, min(1.0, channelData[i]))
                samples[i] = s
                sumSquares += s * s
            }

            let rms = sqrtf(sumSquares / Float(max(1, count)))
            let normalized = min(1.0, rms * 6.0)
            let smoothed = self.updateSmoothedRMS(normalized)

            onLevel(smoothed)
            onSamples(samples)
        }

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in
            onConfigurationChanged()
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            NotificationCenter.default.removeObserver(observer)
            throw AudioCaptureError.engineStartFailed(error.localizedDescription)
        }

        lock.lock()
        self.engine = engine
        self.configObserver = observer
        self.smoothedRMS = 0
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let activeEngine = self.engine
        let observer = self.configObserver
        self.engine = nil
        self.configObserver = nil
        self.smoothedRMS = 0
        lock.unlock()

        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
            activeEngine.reset()
        }
    }

    private func updateSmoothedRMS(_ level: Float) -> Float {
        lock.lock()
        defer { lock.unlock() }
        // Fast attack, smooth decay for responsive visual waveform.
        let alpha: Float = level > smoothedRMS ? 0.55 : 0.25
        smoothedRMS = smoothedRMS * (1.0 - alpha) + level * alpha
        return smoothedRMS
    }
}
