import AVFoundation

/// Puts music and sounds together into one stereo track of a given length.
struct Sound {
    static let rate = 48_000.0

    struct Part {
        var file: URL
        var start: Double
        var volume: Double
    }

    /// Apple asks for an audio track even in a film without sound, so without parts this writes silence.
    static func mix(_ parts: [Part], music: Part?, seconds: Double, into output: URL) throws {
        let length = Int((seconds * rate).rounded())
        var mixed = [[Float]](repeating: [Float](repeating: 0, count: length), count: 2)
        for part in parts + (music.map { [$0] } ?? []) {
            let samples = try read(part.file)
            let start = Int((part.start * rate).rounded())
            for channel in 0..<2 {
                for (index, sample) in samples[channel].enumerated() where (0..<length).contains(start + index) {
                    var level = Float(part.volume)
                    if part.file == music?.file {
                        // Music is cut off by the end of the film, so it leaves softly.
                        level *= min(1, Float(length - index) / Float(rate * 1.2))
                    }
                    mixed[channel][start + index] += sample * level
                }
            }
        }
        let peak = mixed.joined().reduce(Float(0)) { max($0, abs($1)) }
        if peak > 0.89 { mixed = mixed.map { $0.map { $0 * 0.89 / peak } } }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
            let channels = buffer.floatChannelData
        else { throw PackError("not enough memory for the sound") }
        buffer.frameLength = AVAudioFrameCount(length)
        for channel in 0..<2 {
            mixed[channel].withUnsafeBufferPointer { channels[channel].update(from: $0.baseAddress!, count: length) }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        ]
        try AVAudioFile(forWriting: output, settings: settings).write(from: buffer)
    }

    /// A whole file as two channels at the film's rate.
    static func read(_ url: URL) throws -> [[Float]] {
        guard let file = try? AVAudioFile(forReading: url) else { throw PackError("cannot read the sound \(url.path)") }
        guard file.length > 0, let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
            let source = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
            let converter = AVAudioConverter(from: file.processingFormat, to: target),
            let out = AVAudioPCMBuffer(
                pcmFormat: target,
                frameCapacity: AVAudioFrameCount(
                    Double(file.length) * rate / file.processingFormat.sampleRate + 4096))
        else { throw PackError("cannot read the sound \(url.path)") }
        try file.read(into: source)
        nonisolated(unsafe) var rest: AVAudioPCMBuffer? = source
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            status.pointee = rest == nil ? .endOfStream : .haveData
            defer { rest = nil }
            return rest
        }
        if let failure { throw PackError("cannot read the sound \(url.path): \(explain(failure))") }
        guard let channels = out.floatChannelData else { throw PackError("cannot read the sound \(url.path)") }
        return (0..<2).map { Array(UnsafeBufferPointer(start: channels[$0], count: Int(out.frameLength))) }
    }
}
