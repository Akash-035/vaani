import AVFoundation
import OSLog

enum RecordingError: LocalizedError { case notRecording, unavailable, formatChanged, silentInput(String), conversionFailed
    var errorDescription: String? {
        switch self {
        case .notRecording: return "No active recording."
        case .unavailable: return "Microphone audio is unavailable. Check the selected input device and retry."
        case .formatChanged: return "The microphone format changed during recording. Please start a new dictation."
        case .silentInput(let name): return "\(name) delivered silent audio. Check its mute/source connection, or choose another microphone in Settings."
        case .conversionFailed: return "Microphone audio could not be converted for transcription."
        }
    }
}

struct MicrophoneInput: Identifiable { let id: String; let name: String }

struct MicrophoneSignal {
    let device: String
    let seconds: Double
    let level: Double
    let peak: Double
}

/// One converter for a recording, with an explicit mono channel map. Virtual
/// microphones can put audio on only one channel, or mirror it with opposite phase.
final class DictationPCMEncoder {
    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    private(set) var peak: Float = 0
    private(set) var level: Double = 0

    func encode(_ buffer: AVAudioPCMBuffer) throws -> Data {
        guard buffer.frameLength > 0, let samples = buffer.floatChannelData else { throw RecordingError.conversionFailed }
        var bestChannel = 0
        var bestEnergy: Double = -1
        for channel in 0..<Int(buffer.format.channelCount) {
            var energy = 0.0
            for frame in 0..<Int(buffer.frameLength) {
                let sample = samples[buffer.format.isInterleaved ? 0 : channel][frame * buffer.stride + (buffer.format.isInterleaved ? channel : 0)]
                guard sample.isFinite else { throw RecordingError.conversionFailed }
                peak = max(peak, abs(sample))
                energy += Double(sample) * Double(sample)
            }
            if energy > bestEnergy { bestEnergy = energy; bestChannel = channel }
        }
        let rms = sqrt(max(0, bestEnergy) / Double(buffer.frameLength))
        level = min(1, max(0, (20 * log10(max(rms, 0.000001)) + 60) / 60))
        if converter?.inputFormat.isEqual(buffer.format) != true {
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
        }
        guard let converter else { throw RecordingError.conversionFailed }
        converter.channelMap = [NSNumber(value: bestChannel)]
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 64)
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { throw RecordingError.conversionFailed }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            guard !supplied else { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return buffer
        }
        if let error { throw error }
        guard status != .error else { throw RecordingError.conversionFailed }
        return try Self.data(output)
    }

    func finish() throws -> Data {
        guard let converter else { return Data() }
        var result = Data()
        // Drain the resampler's delayed frames so a short phrase keeps its ending.
        for _ in 0..<16 {
            guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: 4096) else { throw RecordingError.conversionFailed }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in state.pointee = .endOfStream; return nil }
            if let error { throw error }
            guard status != .error else { throw RecordingError.conversionFailed }
            result.append(try Self.data(output))
            if status == .endOfStream || output.frameLength == 0 { return result }
        }
        throw RecordingError.conversionFailed
    }

    private static func data(_ buffer: AVAudioPCMBuffer) throws -> Data {
        guard buffer.frameLength > 0 else { return Data() }
        guard let samples = buffer.int16ChannelData else { throw RecordingError.conversionFailed }
        return Data(bytes: samples[0], count: Int(buffer.frameLength) * 2)
    }
}

final class AudioRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var session: AVCaptureSession?
    private let captureQueue = DispatchQueue(label: "vaani.audio.capture")
    private var runtimeObserver: NSObjectProtocol?
    private var watchdog: DispatchSourceTimer?
    private var lastSampleTime = DispatchTime.now().uptimeNanoseconds
    private var receivedAudio = false
    private var file: AVAudioFile?
    private var url: URL?
    private var encoder = DictationPCMEncoder()
    private var activeOutput: AVCaptureAudioDataOutput?
    private(set) var deviceName = "Microphone"
    private var capturedFrames: Int64 = 0
    private var encodedBytes = 0
    private var seconds = 0.0
    private var lastLevelTime = 0.0
    private var onSignal: ((MicrophoneSignal) -> Void)?
    private var onPCMChunk: ((Data) -> Void)?
    private var pendingPCM = Data()
    private let audioLock = NSLock()
    private var captureError: Error?
    private var onError: ((String) -> Void)?

    static var inputs: [MicrophoneInput] {
        AVCaptureDevice.devices(for: .audio).map { MicrophoneInput(id: $0.uniqueID, name: $0.localizedName) }
    }

    func start(deviceID: String = "", onPCMChunk: ((Data) -> Void)? = nil, onError: ((String) -> Void)? = nil, onSignal: ((MicrophoneSignal) -> Void)? = nil) throws {
        cancel()
        let session = AVCaptureSession()
        let selected = deviceID.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: deviceID)
        guard let device = selected, device.isConnected else { throw RecordingError.unavailable }
        deviceName = device.localizedName
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        // Explicit uncompressed floats at the device's native rate/channels.
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: true,
                                AVLinearPCMIsBigEndianKey: false]
        guard session.canAddInput(input), session.canAddOutput(output) else { throw RecordingError.unavailable }
        session.addInput(input)
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: captureQueue)
        self.session = session
        self.onPCMChunk = onPCMChunk
        self.onError = onError
        self.onSignal = onSignal
        activeOutput = output
        encoder = DictationPCMEncoder()
        capturedFrames = 0; encodedBytes = 0; seconds = 0; lastLevelTime = 0
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("gujtype-\(UUID().uuidString).caf")
        // Live dictation needs only a bounded in-memory packet buffer.
        pendingPCM.removeAll()
        url = destination
        receivedAudio = false
        lastSampleTime = DispatchTime.now().uptimeNanoseconds
        runtimeObserver = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error ?? RecordingError.unavailable
            self?.report(error)
        }
        captureQueue.sync { session.startRunning() }
        guard session.isRunning else { cancel(); throw RecordingError.unavailable }
        let watchdog = DispatchSource.makeTimerSource(queue: captureQueue)
        watchdog.schedule(deadline: .now() + 4, repeating: 1)
        watchdog.setEventHandler { [weak self] in
            guard let self else { return }
            self.audioLock.lock()
            let missing = self.url != nil && DispatchTime.now().uptimeNanoseconds - self.lastSampleTime > 4_000_000_000
            self.audioLock.unlock()
            if missing { self.report(RecordingError.unavailable) }
        }
        self.watchdog = watchdog
        watchdog.resume()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        audioLock.lock(); defer { audioLock.unlock() }
        guard output === activeOutput, url != nil, captureError == nil else { return }
        do {
            let buffer = try Self.pcmBuffer(from: sampleBuffer)
            receivedAudio = true
            lastSampleTime = DispatchTime.now().uptimeNanoseconds
            capturedFrames += Int64(buffer.frameLength)
            seconds += Double(buffer.frameLength) / buffer.format.sampleRate
            try consume(encoder.encode(buffer))
            if seconds - lastLevelTime >= 0.1 {
                lastLevelTime = seconds
                onSignal?(MicrophoneSignal(device: deviceName, seconds: seconds, level: encoder.level, peak: Double(encoder.peak)))
            }
        } catch { captureError = error; onError?(error.localizedDescription) }
    }

    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) throws -> AVAudioPCMBuffer {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { throw RecordingError.unavailable }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))) else { throw RecordingError.unavailable }
        buffer.frameLength = buffer.frameCapacity
        let result = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(buffer.frameLength), into: buffer.mutableAudioBufferList)
        guard result == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        return buffer
    }

    private func report(_ error: Error) {
        audioLock.lock(); defer { audioLock.unlock() }
        guard url != nil, captureError == nil else { return }
        captureError = error
        onError?(error.localizedDescription)
    }

    private func endCapture() {
        watchdog?.cancel(); watchdog = nil
        if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) }
        runtimeObserver = nil
        if let session { captureQueue.sync { session.stopRunning() } }
        activeOutput?.setSampleBufferDelegate(nil, queue: nil)
        captureQueue.sync {} // Finish callbacks before clearing/reusing recording state.
        session = nil
    }
    func stop() throws -> URL {
        guard let url else { throw RecordingError.notRecording }
        endCapture()
        audioLock.lock(); defer { audioLock.unlock() }
        if captureError == nil {
            do { try consume(encoder.finish()) } catch { captureError = error }
        }
        if !pendingPCM.isEmpty { onPCMChunk?(pendingPCM); pendingPCM.removeAll() }
        let error = captureError ?? (!receivedAudio ? RecordingError.unavailable :
            encodedBytes == 0 ? RecordingError.conversionFailed :
            encoder.peak < 0.00001 ? RecordingError.silentInput(deviceName) : nil)
        Logger(subsystem: "Vaani", category: "Audio").info("Capture ended: frames=\(self.capturedFrames) pcmBytes=\(self.encodedBytes) peak=\(self.encoder.peak)")
        file = nil; self.url = nil; activeOutput = nil; onSignal = nil; onPCMChunk = nil; onError = nil; captureError = nil
        if let error { throw error }
        return url
    }

    func cancel() {
        endCapture()
        audioLock.lock(); defer { audioLock.unlock() }
        file = nil; url = nil; activeOutput = nil; onSignal = nil
        onPCMChunk = nil; pendingPCM.removeAll()
        onError = nil; captureError = nil
    }

    private func consume(_ pcm: Data) throws {
        guard !pcm.isEmpty else { return }
        encodedBytes += pcm.count
        guard let callback = onPCMChunk else {
            guard let url, let buffer = AVAudioPCMBuffer(pcmFormat: DictationPCMEncoder.format, frameCapacity: AVAudioFrameCount(pcm.count / 2)),
                  let samples = buffer.int16ChannelData else { throw RecordingError.conversionFailed }
            buffer.frameLength = buffer.frameCapacity
            pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples[0], count: pcm.count))
            if file == nil { file = try AVAudioFile(forWriting: url, settings: DictationPCMEncoder.format.settings, commonFormat: .pcmFormatInt16, interleaved: true) }
            try file?.write(from: buffer)
            return
        }
        pendingPCM.append(pcm)
        while pendingPCM.count >= 3200 {
            callback(Data(pendingPCM.prefix(3200)))
            pendingPCM.removeFirst(3200)
        }
    }
}
