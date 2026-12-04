import AVFoundation
import XCTest
@testable import GujType

final class AudioCaptureTests: XCTestCase {
    func testMonoConversionPreservesVoiceOnEitherStereoChannelAndOppositePhase() throws {
        for rate in [16_000.0, 44_100.0, 48_000.0] {
            for interleaved in [false, true] {
                for pattern in ["left", "right", "opposite", "silence"] {
                    let encoder = DictationPCMEncoder()
                    let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: interleaved))
                    var pcm = Data()
                    var offset = 0
                    while offset < Int(rate) {
                        let frames = min(1024, Int(rate) - offset)
                        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
                        buffer.frameLength = buffer.frameCapacity
                        let channels = try XCTUnwrap(buffer.floatChannelData)
                        for frame in 0..<frames {
                            let tone = Float(0.4 * sin(2 * .pi * 440 * Double(offset + frame) / rate))
                            let left: Float = pattern == "right" || pattern == "silence" ? 0 : tone
                            let right: Float = pattern == "left" || pattern == "silence" ? 0 : pattern == "opposite" ? -tone : tone
                            if interleaved { channels[0][frame * 2] = left; channels[0][frame * 2 + 1] = right }
                            else { channels[0][frame] = left; channels[1][frame] = right }
                        }
                        pcm.append(try encoder.encode(buffer))
                        offset += frames
                    }
                    pcm.append(try encoder.finish())
                    XCTAssertEqual(Double(pcm.count / 2), 16_000, accuracy: 64, "\(rate) \(pattern)")
                    var energy = 0.0
                    for index in stride(from: 0, to: pcm.count, by: 2) {
                        let value = Int16(bitPattern: UInt16(pcm[index]) | UInt16(pcm[index + 1]) << 8)
                        energy += pow(Double(value) / 32768, 2)
                    }
                    let rms = sqrt(energy / Double(pcm.count / 2))
                    if pattern == "silence" { XCTAssertEqual(rms, 0); XCTAssertEqual(encoder.peak, 0) }
                    else { XCTAssertGreaterThan(rms, 0.20, "Voice lost for \(rate) \(pattern)"); XCTAssertGreaterThan(encoder.peak, 0.3) }
                }
            }
        }
    }

    func testCapturePreservesNativeFormatAndSamplesAcrossRoutes() throws {
        for rate in [16_000.0, 44_100.0, 48_000.0] {
            for channels: AVAudioChannelCount in [1, 2] {
                for interleaved in [false, true] {
                    let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: interleaved))
                    let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
                    input.frameLength = 256
                    for audioBuffer in UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList) {
                        let samples = try XCTUnwrap(audioBuffer.mData).assumingMemoryBound(to: Float.self)
                        for i in 0..<(Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size) { samples[i] = Float(i % 100) / 100 }
                    }
                    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
                    var sample: CMSampleBuffer?
                    XCTAssertEqual(CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: 256, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample), noErr)
                    let captured = try XCTUnwrap(sample)
                    XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(captured, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: input.audioBufferList), noErr)
                    let decoded = try AudioRecorder.pcmBuffer(from: captured)
                    XCTAssertTrue(decoded.format.isEqual(format))
                    XCTAssertEqual(decoded.frameLength, input.frameLength)
                    let original = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
                    let actual = UnsafeMutableAudioBufferListPointer(decoded.mutableAudioBufferList)
                    XCTAssertEqual(actual.count, original.count)
                    for i in 0..<original.count {
                        XCTAssertEqual(Data(bytes: actual[i].mData!, count: Int(actual[i].mDataByteSize)), Data(bytes: original[i].mData!, count: Int(original[i].mDataByteSize)))
                    }
                }
            }
        }
    }
}
