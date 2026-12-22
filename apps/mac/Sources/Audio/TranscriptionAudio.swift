import Accelerate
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
        guard let mix = MonoMix(of: buffers, format: inputFormat) else {
            return try resampled(AudioConversionSource(buffers: buffers), from: inputFormat)
        }
        return try resampled(
            AudioConversionSource(buffers: buffers, through: mix.mono),
            from: mix.format
        )
    }

    private static func resampled(
        _ source: AudioConversionSource,
        from inputFormat: AVAudioFormat
    ) throws -> [Float] {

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

        let estimatedOutputCount = Int(
            ceil(Double(source.frameCount) * sampleRate / inputFormat.sampleRate)
        )
        var samples: [Float] = []
        samples.reserveCapacity(estimatedOutputCount)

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

        guard !source.failed else {
            throw AudioRecorderError.unavailableBuffer
        }
        return samples
    }
}

/// more than one channel made one, before the converter sees them: it
/// downmixes discrete channels — the built-in mic of a macbook on macOS
/// 27.3 is three — to exact silence. the channels that carry the voice are
/// chosen once over the whole take (`MicMix`), then averaged.
private struct MonoMix {
    let format: AVAudioFormat
    private let live: [Int]

    init?(of buffers: [AVAudioPCMBuffer], format input: AVAudioFormat) {
        let channels = Int(input.channelCount)
        guard channels > 1,
              input.commonFormat == .pcmFormatFloat32,
              !input.isInterleaved,
              let mono = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: input.sampleRate,
                  channels: 1,
                  interleaved: false
              ) else {
            return nil
        }
        format = mono
        live = MicMix.liveChannels((0..<channels).map { channel in
            buffers.reduce(Float(0)) { $0 + Self.energy(of: channel, in: $1) }.squareRoot()
        })
    }

    func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        guard let source = buffer.floatChannelData,
              live.allSatisfy({ $0 < Int(buffer.format.channelCount) }),
              let mixed = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: max(buffer.frameLength, 1)
              ),
              let destination = mixed.floatChannelData?[0] else {
            return nil
        }
        mixed.frameLength = buffer.frameLength
        destination.update(repeating: 0, count: frames)
        for channel in live {
            vDSP_vadd(destination, 1, source[channel], 1, destination, 1, vDSP_Length(frames))
        }
        var scale = 1 / Float(live.count)
        vDSP_vsmul(destination, 1, &scale, destination, 1, vDSP_Length(frames))
        return mixed
    }

    private static func energy(of channel: Int, in buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData,
              channel < Int(buffer.format.channelCount) else {
            return 0
        }
        var sum: Float = 0
        vDSP_svesq(data[channel], 1, &sum, vDSP_Length(buffer.frameLength))
        return sum
    }
}

private final class AudioConversionSource: @unchecked Sendable {
    private let buffers: [AVAudioPCMBuffer]
    private let transform: (AVAudioPCMBuffer) -> AVAudioPCMBuffer?
    private var index = 0
    private(set) var failed = false

    init(
        buffers: [AVAudioPCMBuffer],
        through transform: @escaping (AVAudioPCMBuffer) -> AVAudioPCMBuffer? = { $0 }
    ) {
        self.buffers = buffers
        self.transform = transform
    }

    var frameCount: Int {
        buffers.reduce(into: 0) { $0 += Int($1.frameLength) }
    }

    func next() -> AVAudioPCMBuffer? {
        guard index < buffers.count, !failed else {
            return nil
        }

        defer { index += 1 }
        guard let buffer = transform(buffers[index]) else {
            failed = true
            return nil
        }
        return buffer
    }
}
