import AVFAudio
import Foundation
import Synchronization

enum WarmAlarmSoundFiles {
    static var directory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    static func ownedURL(named name: String?, directory: URL = directory) -> URL? {
        guard let name, name.hasPrefix("warm-alarm-"), name.hasSuffix(".caf"),
              !name.contains("/"), !name.contains("\\") else { return nil }
        return directory.appendingPathComponent(name)
    }

    static func remove(named name: String?, directory: URL = directory) {
        guard let url = ownedURL(named: name, directory: directory) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func removeUnreferenced(keeping names: Set<String>, olderThan cutoff: Date, directory: URL = directory) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for file in files {
            let name = file.lastPathComponent
            guard ownedURL(named: name, directory: directory) != nil, !names.contains(name),
                  let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    @available(iOS 26.0, macOS 15.0, *)
    static func prepare(primary: URL, background: URL?, directory: URL = directory) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("warm-alarm-\(UUID().uuidString).caf")
        do {
            try WarmAlarmSoundRenderer.render(primary: primary, background: background, to: output)
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: output.path
            )
            #endif
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}

@available(iOS 26.0, macOS 15.0, *)
enum WarmAlarmSoundRenderer {
    private final class ConverterInput: Sendable {
        private struct State {
            let buffer: AVAudioPCMBuffer
            var position: AVAudioFrameCount = 0
        }

        private let state: Mutex<State>
        private let drainedStatus: AVAudioConverterInputStatus

        init(_ buffer: sending AVAudioPCMBuffer, drainedStatus: AVAudioConverterInputStatus = .endOfStream) {
            state = Mutex(State(buffer: buffer))
            self.drainedStatus = drainedStatus
        }

        func next(_ count: AVAudioPacketCount, status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            state.withLock { state in
                let remaining = state.buffer.frameLength - state.position
                guard remaining > 0,
                      let chunk = AVAudioPCMBuffer(pcmFormat: state.buffer.format, frameCapacity: min(4_096, min(count, remaining)))
                else {
                    status.pointee = drainedStatus
                    return nil
                }
                chunk.frameLength = chunk.frameCapacity
                for channel in 0..<Int(chunk.format.channelCount) {
                    chunk.floatChannelData![channel].update(
                        from: state.buffer.floatChannelData![channel].advanced(by: Int(state.position)),
                        count: Int(chunk.frameLength)
                    )
                }
                state.position += chunk.frameLength
                status.pointee = .haveData
                return chunk
            }
        }
    }

    static func render(
        primary: URL, background: URL?, to output: URL,
        maximumBufferBytes: Int = 128 * 1_024 * 1_024
    ) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let voice = try decode(primary, format: format, maximumBufferBytes: maximumBufferBytes)
        if let background {
            try mixRepeating(background, into: voice)
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let file = try AVAudioFile(forWriting: output, settings: settings)
        defer { file.close() }
        try file.write(from: voice)
    }

    /// Mixes the background into the whole voice, from the start again each time the background ends.
    ///
    /// The background is read in small chunks, so its length does not change the memory that the mix needs.
    private static func mixRepeating(_ url: URL, into voice: AVAudioPCMBuffer) throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sourceFormat = file.processingFormat
        guard file.length > 0 else {
            throw NSError(domain: "WarmAlarmSoundRenderer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The alarm sound has no readable audio frames."
            ])
        }
        guard let converter = AVAudioConverter(from: sourceFormat, to: voice.format),
              let converted = AVAudioPCMBuffer(pcmFormat: voice.format, frameCapacity: 8_192)
        else {
            throw NSError(domain: "WarmAlarmSoundRenderer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "The alarm sound cannot be converted to PCM audio."
            ])
        }
        converter.primeMethod = .none
        let voiceFrames = Int(voice.frameLength)
        var mixedFrames = 0
        while mixedFrames < voiceFrames {
            let passStart = mixedFrames
            var sourceFrames = 0
            var reachedEnd = false
            file.framePosition = 0
            converter.reset()
            while !reachedEnd, mixedFrames < voiceFrames {
                // Only the converter input uses this buffer after the read.
                nonisolated(unsafe) let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: 4_096)!
                if file.framePosition < file.length {
                    try file.read(into: input, frameCount: input.frameCapacity)
                }
                sourceFrames += Int(input.frameLength)
                reachedEnd = input.frameLength == 0
                let provider = ConverterInput(input, drainedStatus: reachedEnd ? .endOfStream : .noDataNow)
                var status: AVAudioConverterOutputStatus
                repeat {
                    var conversionError: NSError?
                    status = converter.convert(to: converted, error: &conversionError) { count, status in
                        provider.next(count, status: status)
                    }
                    guard status != .error else {
                        throw conversionError ?? noConvertedAudioError()
                    }
                    var frames = min(Int(converted.frameLength), voiceFrames - mixedFrames)
                    if reachedEnd {
                        // The final flush can produce frames past the end of the background.
                        let passFrames = Int(ceil(Double(sourceFrames) * voice.format.sampleRate / sourceFormat.sampleRate))
                        frames = max(0, min(frames, passStart + passFrames - mixedFrames))
                    }
                    for channel in 0..<Int(voice.format.channelCount) {
                        let destination = voice.floatChannelData![channel].advanced(by: mixedFrames)
                        let source = converted.floatChannelData![channel]
                        for frame in 0..<frames {
                            destination[frame] = 0.5 * destination[frame] + 0.5 * source[frame]
                        }
                    }
                    mixedFrames += frames
                } while status == .haveData && mixedFrames < voiceFrames
            }
            guard mixedFrames > passStart else {
                throw noConvertedAudioError()
            }
        }
    }

    private static func noConvertedAudioError() -> NSError {
        NSError(domain: "WarmAlarmSoundRenderer", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "The alarm sound conversion produced no audio."
        ])
    }

    private static func decode(
        _ url: URL, format: AVAudioFormat, maximumBufferBytes: Int
    ) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sourceFormat = file.processingFormat
        let convertedCapacity = ceil(Double(file.length) * format.sampleRate / sourceFormat.sampleRate) + 1_024
        let inputSamples = (Double(file.length) + 8_192) * Double(sourceFormat.channelCount)
        let outputSamples = convertedCapacity * Double(format.channelCount)
        let requiredBytes = (inputSamples + outputSamples) * Double(MemoryLayout<Float>.size)
        guard requiredBytes.isFinite, requiredBytes <= Double(maximumBufferBytes) else {
            throw NSError(domain: "WarmAlarmSoundRenderer", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "The alarm sound exceeds the audio preparation memory limit."
            ])
        }
        guard file.length > 0,
              file.length <= Int64(UInt32.max),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else {
            throw NSError(domain: "WarmAlarmSoundRenderer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The alarm sound has no readable audio frames."
            ])
        }
        let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096)!
        while input.frameLength < input.frameCapacity {
            try file.read(into: chunk, frameCount: min(chunk.frameCapacity, input.frameCapacity - input.frameLength))
            guard chunk.frameLength > 0 else { break }
            for channel in 0..<Int(input.format.channelCount) {
                input.floatChannelData![channel].advanced(by: Int(input.frameLength)).update(
                    from: chunk.floatChannelData![channel],
                    count: Int(chunk.frameLength)
                )
            }
            input.frameLength += chunk.frameLength
        }
        let frames = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)
        let capacity = frames + 1_024
        guard capacity <= Double(UInt32.max),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)),
              let converter = AVAudioConverter(from: input.format, to: format)
        else {
            throw NSError(domain: "WarmAlarmSoundRenderer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "The alarm sound cannot be converted to PCM audio."
            ])
        }
        converter.primeMethod = .none
        let provider = ConverterInput(input)
        var conversionError: NSError?
        let result = converter.convert(to: output, error: &conversionError) { count, status in
            provider.next(count, status: status)
        }
        guard result != .error, output.frameLength > 0 else {
            throw conversionError ?? noConvertedAudioError()
        }
        output.frameLength = min(output.frameLength, AVAudioFrameCount(frames))
        return output
    }
}
