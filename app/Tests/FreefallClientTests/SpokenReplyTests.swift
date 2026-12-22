import AVFoundation
import Foundation
import Testing
@testable import FreefallClient

/// Spoken replies: the on-device voice renders real audio for a `say` line.
/// Rendered to buffers with AVSpeechSynthesizer.write, never played.
/// FREEFALL_REPLY_WAV=<path> also writes the audio to a WAV there, so a
/// speech-to-text check can compare it with the reply text (README: Voice that stays on your Mac).
@Suite struct SpokenReplyTests {
    static let reply = "I typed hello"

    /// macOS may deliver didFinish without a zero-length buffer. Serialize
    /// callbacks, and bound the test independently of either completion signal.
    private final class Render: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        let lock = NSLock()
        let path: String?
        var frames = 0, rate = 0.0
        var peak: Float = 0
        var file: AVAudioFile?
        var finished = false
        var cancelled = false

        init(path: String?) { self.path = path }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            lock.withLock { finished = true }
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            lock.withLock { cancelled = true }
        }

        func insert(_ buffer: AVAudioBuffer) {
            lock.withLock {
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                guard pcm.frameLength > 0 else { finished = true; return }
                frames += Int(pcm.frameLength)
                rate = pcm.format.sampleRate
                if let ch = pcm.floatChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(ch[i])) }
                } else if let ch = pcm.int16ChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Float(ch[i]) / 32768)) }
                }
                if let path {
                    if file == nil {
                        file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: pcm.format.settings,
                                                commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try? file?.write(from: pcm)
                }
            }
        }

        func result() -> (frames: Int, rate: Double, peak: Float, finished: Bool, cancelled: Bool) {
            lock.withLock { (frames, rate, peak, finished, cancelled) }
        }
    }

    @MainActor static func render(_ u: AVSpeechUtterance, to path: String?) async throws -> (frames: Int, rate: Double, peak: Float) {
        let synth = AVSpeechSynthesizer()
        let output = Render(path: path)
        synth.delegate = output
        synth.write(u) { output.insert($0) }
        defer { synth.stopSpeaking(at: .immediate) }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(8))
        repeat {
            let r = output.result()
            if r.finished && r.frames > 0 && !r.cancelled { return (r.frames, r.rate, r.peak) }
            if r.cancelled { throw RenderFailure.cancelled }
            try await Task.sleep(for: .milliseconds(20))
        } while clock.now < deadline
        throw RenderFailure.timedOut
    }

    private enum RenderFailure: Error { case cancelled, timedOut }

    @MainActor @Test func onDeviceVoiceRendersTheReply() async throws {
        let speech = SystemSpeech()
        #expect(speech.utterance("   ") == nil)  // a blank line is never spoken
        let u = try #require(speech.utterance("  \(Self.reply)\n"))
        #expect(u.speechString == Self.reply)
        let out = ProcessInfo.processInfo.environment["FREEFALL_REPLY_WAV"]
        let r = try await Self.render(u, to: out)
        #expect(r.rate > 0)
        let seconds = Double(r.frames) / r.rate
        // Three words at normal speed: well under a second is silence or a
        // stub, several seconds a stuck voice.
        #expect(seconds > 0.4 && seconds < 5, "rendered \(seconds) s")
        #expect(r.peak > 0.05, "peak \(r.peak): the audio is not silent")
    }
}
