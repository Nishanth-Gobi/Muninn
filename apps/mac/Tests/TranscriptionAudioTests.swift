import Accelerate
import AVFoundation
import XCTest

/// a take down to what the speech model reads: 16 kHz mono. the built-in
/// mic of a macbook on macOS 27.3 can come as three discrete channels, and
/// apple's converter downmixes discrete channels to exact silence, which
/// ended every take there as "no sound".
final class TranscriptionAudioTests: XCTestCase {
    private let frames = 4_800
    private lazy var voice: [Float] = (0..<frames).map { sin(Float($0) * 0.05) * 0.3 }
    private lazy var silence = [Float](repeating: 0, count: frames)

    func testOneChannelIsResampledToSixteenKilohertz() throws {
        let samples = try TranscriptionAudio.samples(from: [buffer([voice])], format: format(1))

        XCTAssertEqual(Float(samples.count), 1_600, accuracy: 16)
        XCTAssertEqual(peak(samples), 0.3, accuracy: 0.02)
    }

    func testThreeDiscreteChannelsAreHeardNotSilenced() throws {
        let samples = try TranscriptionAudio.samples(
            from: [buffer([voice, voice, voice])],
            format: format(3)
        )

        XCTAssertEqual(Float(samples.count), 1_600, accuracy: 16)
        XCTAssertEqual(peak(samples), 0.3, accuracy: 0.02)
    }

    /// an interface with four inputs and one mic in it: the quiet three are
    /// left out, not averaged in at a quarter of the level.
    func testOneLiveChannelOfFourKeepsItsLevel() throws {
        let samples = try TranscriptionAudio.samples(
            from: [buffer([silence, voice, silence, silence])],
            format: format(4)
        )

        XCTAssertEqual(peak(samples), 0.3, accuracy: 0.02)
    }

    /// the channels are chosen once for the whole take, so a buffer where
    /// the voice pauses is not mixed differently from the rest.
    func testTheChannelsAreChosenOverTheWholeTake() throws {
        let take = [buffer([voice, voice, silence]), buffer([voice, voice, silence])]

        let samples = try TranscriptionAudio.samples(from: take, format: format(3))

        XCTAssertEqual(Float(samples.count), 3_200, accuracy: 32)
        XCTAssertEqual(peak(samples), 0.3, accuracy: 0.02)
    }

    func testStereoStillDownmixes() throws {
        let samples = try TranscriptionAudio.samples(from: [buffer([voice, voice])], format: format(2))

        XCTAssertEqual(peak(samples), 0.3, accuracy: 0.02)
    }

    private func format(_ channels: UInt32) -> AVAudioFormat {
        guard channels > 2 else {
            return AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: channels,
                interleaved: false
            )!
        }
        return AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            interleaved: false,
            channelLayout: AVAudioChannelLayout(
                layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels
            )!
        )
    }

    private func buffer(_ channels: [[Float]]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format(UInt32(channels.count)),
            frameCapacity: AVAudioFrameCount(frames)
        )!
        buffer.frameLength = AVAudioFrameCount(frames)
        for (index, samples) in channels.enumerated() {
            buffer.floatChannelData![index].update(from: samples, count: frames)
        }
        return buffer
    }

    private func peak(_ samples: [Float]) -> Float {
        samples.isEmpty ? 0 : vDSP.maximumMagnitude(samples)
    }
}
