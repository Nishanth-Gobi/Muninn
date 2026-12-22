import AVFoundation

/// a take as the speech model reads it: 16 kHz mono float.
enum TranscriptionAudio {
    static let sampleRate = 16_000.0
    private static let conversionBufferCapacity: AVAudioFrameCount = 16_384

    static func samples(
        from buffers: [AVAudioPCMBuffer],
        format inputFormat: AVAudioFormat
    ) throws -> [Float] {
        guard !buffers.isEmpty else {
            return []
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ),
        let converter = AVAudioConverter(from: inputFormat, to: targetFormat),
        let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: conversionBufferCapacity
        ) else {
            throw AudioRecorderError.unavailableBuffer
        }

        converter.downmix = true
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue

        let sourceFrameCount = buffers.reduce(into: 0) {
            $0 += Int($1.frameLength)
        }
        let estimatedOutputCount = Int(
            ceil(Double(sourceFrameCount) * sampleRate / inputFormat.sampleRate)
        )
        var samples: [Float] = []
        samples.reserveCapacity(estimatedOutputCount)

        let source = AudioConversionSource(buffers: buffers)
        var reachedEnd = false

        while !reachedEnd {
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(
                to: outputBuffer,
                error: &conversionError
            ) { _, inputStatus in
                guard let buffer = source.next() else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }

                inputStatus.pointee = .haveData
                return buffer
            }

            if outputBuffer.frameLength > 0 {
                guard let channel = outputBuffer.floatChannelData?[0] else {
                    throw AudioRecorderError.unavailableBuffer
                }

                samples.append(
                    contentsOf: UnsafeBufferPointer(
                        start: channel,
                        count: Int(outputBuffer.frameLength)
                    )
                )
            }

            switch status {
            case .haveData:
                break
            case .endOfStream:
                reachedEnd = true
            case .error:
                throw AudioRecorderError.conversionFailed(conversionError)
            case .inputRanDry:
                throw AudioRecorderError.conversionFailed(conversionError)
            @unknown default:
                throw AudioRecorderError.conversionFailed(conversionError)
            }
        }

        return samples
    }
}

private final class AudioConversionSource: @unchecked Sendable {
    private let buffers: [AVAudioPCMBuffer]
    private var index = 0

    init(buffers: [AVAudioPCMBuffer]) {
        self.buffers = buffers
    }

    func next() -> AVAudioPCMBuffer? {
        guard index < buffers.count else {
            return nil
        }

        defer { index += 1 }
        return buffers[index]
    }
}
