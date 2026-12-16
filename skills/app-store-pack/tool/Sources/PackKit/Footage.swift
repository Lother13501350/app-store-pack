import AVFoundation
import ImageIO

/// The frames of a take, by number.
final class Footage {
    static let rate = Double(Recording.frameRate)

    let file: URL
    let count: Int
    /// How its frames have to be turned to be the right way up.
    let orientation: CGImagePropertyOrientation
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var current: (number: Int, image: CVPixelBuffer)?
    private var last = 0

    init(_ file: URL) async throws {
        self.file = file
        asset = AVURLAsset(url: file)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            throw PackError("cannot read \(file.path)")
        }
        let turn = try await track.load(.preferredTransform)
        switch (turn.a.rounded(), turn.b.rounded()) {
        case (0, 1): orientation = .right
        case (0, -1): orientation = .left
        case (-1, 0): orientation = .down
        default: orientation = .up
        }
        self.track = track
        count = Int((try await asset.load(.duration).seconds * Self.rate).rounded())
    }

    /// Gets ready to read a range from its first frame.
    func open(_ range: Range<Int>) throws {
        reader?.cancelReading()
        let reader = try AVAssetReader(asset: asset)
        let scale = Recording.frameRate
        reader.timeRange = CMTimeRange(
            start: CMTime(value: CMTimeValue(range.lowerBound), timescale: scale),
            end: CMTime(value: CMTimeValue(range.upperBound), timescale: scale))
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw PackError("cannot read \(file.path): \(explain(reader.error))") }
        (self.reader, self.output, current, last) = (reader, output, nil, range.upperBound - 1)
    }

    /// A frame at or after the one asked for before.
    func frame(_ number: Int) throws -> CVPixelBuffer {
        while current == nil || current!.number < number {
            guard let sample = output?.copyNextSampleBuffer() else {
                if reader?.status == .failed {
                    throw PackError("cannot read \(file.path): \(explain(reader?.error))")
                }
                // The length is rounded, so the last frame asked for can be one more than there is.
                if let current, number <= last { return current.image }
                throw PackError("\(file.path) has no frame \(number)")
            }
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            current = (Int((time * Self.rate).rounded()), image)
        }
        return current!.image
    }

    /// For every frame of a range, whether the picture had changed since it last did.
    func movement(in range: Range<Int>) throws -> [Bool] {
        try open(range)
        var before: [UInt8] = []
        return try range.map { number in
            let now = Self.samples(of: try frame(number))
            // Encoding leaves a little noise in a picture that stands still.
            let changed = zip(before, now).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 10 ? 1 : 0) }
            guard before.isEmpty || changed > now.count / 8000 + 2 else { return false }
            before = now
            return true
        }
    }

    /// The first frame after another that shows a different screen, and not just something that moved on the same one.
    func change(after number: Int) throws -> Int? {
        guard number + 1 < count else { return nil }
        try open(number..<count)
        var before = Self.samples(of: try frame(number))
        for next in number + 1..<count {
            let now = Self.samples(of: try frame(next))
            let changed = zip(before, now).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 10 ? 1 : 0) }
            if changed > now.count / 20 { return next }
            before = now
        }
        return nil
    }

    /// The brightness of points on a grid.
    private static func samples(of image: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return [] }
        let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let step = 6
        var out: [UInt8] = []
        for y in stride(from: 0, to: CVPixelBufferGetHeightOfPlane(image, 0), by: step) {
            for x in stride(from: 0, to: CVPixelBufferGetWidthOfPlane(image, 0), by: step) {
                out.append(base.load(fromByteOffset: y * row + x, as: UInt8.self))
            }
        }
        return out
    }
}
