import AVFoundation
import CoreImage
import VideoToolbox

/// Cuts an App Preview from takes, the way an edit says, in one language.
///
/// The app fills the frame all the time: Apple wants previews to be footage of the app. What is laid over it comes from
/// a page designed for the app, `index.html` beside the edit, where every `data-caption` element covers the frame and
/// shows over the clips that name it. Its CSS animations start when the caption does, and `--length` holds how many
/// seconds it stays, so that it can also leave.
@MainActor
public final class Preview {
    public struct Result: Sendable {
        public var film: URL
        public var displayClass: String
        public var seconds: Double
        /// The second to choose as the poster frame in App Store Connect.
        public var posterSeconds: Double
        /// One picture a second, to look at without playing the film.
        public var overview: URL
        public var problems: [PageProblem]
        /// What is worth knowing but not wrong.
        public var notes: [String]
    }

    /// What the film itself doesn't hold, left beside it for the pack.
    struct Facts: Codable {
        var posterSeconds: Double

        static func file(beside film: URL) -> URL { film.deletingPathExtension().appendingPathExtension("json") }

        static func read(beside film: URL) -> Facts? {
            (try? Data(contentsOf: file(beside: film))).flatMap { try? JSONDecoder().decode(Facts.self, from: $0) }
        }
    }

    private let file: URL
    private let pack: URL
    private let specs: AppleSpecs
    private var folder: URL { file.deletingLastPathComponent() }
    private var page: URL { folder.appending(path: "index.html") }

    /// - Parameters:
    ///   - edit: the JSON file
    ///   - pack: the folder that holds `takes`
    public init(edit file: URL, pack: URL, specs: AppleSpecs) {
        (self.file, self.pack, self.specs) = (file, pack, specs)
    }

    /// The languages to make it in: those with captions, or without captions those the first take was shot in.
    public func locales() throws -> [String] {
        let edit = try Edit.read(file)
        if edit.clips.contains(where: { $0.caption != nil }) { return try Page.locales(beside: page) }
        let folder = pack.appending(path: "takes/\(edit.clips[0].take)")
        let found = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let locales = found.filter {
            FileManager.default.fileExists(atPath: folder.appending(path: "\($0)/\(Take.fileName)").path)
        }
        guard !locales.isEmpty else { throw PackError("there is no take in \(folder.path); run asp shoot first") }
        return locales.sorted()
    }

    /// - Parameter say: told how far it is
    public func run(locale: String, into output: URL, say: (String) -> Void = { _ in }) async throws -> Result {
        let edit = try Edit.read(file)
        var clips: [Source] = []
        for clip in edit.clips { clips.append(try await source(of: clip, locale: locale)) }
        let (display, size) = try frame(for: clips)
        let timeline = try Timeline(
            edit.clips, ranges: clips.map(\.range), frames: clips.map(\.played), rate: Footage.rate)
        let seconds = Double(timeline.length) / Footage.rate
        let rules = specs.previews
        guard (rules.minSeconds...rules.maxSeconds).contains(seconds) else {
            let parts = clips.map { String(format: "%.1f", Double($0.played.count) / Footage.rate) }
            throw PackError(
                String(format: "%.1f s long in %@; App Previews are 15 to 30 s. The clips last ", seconds, locale)
                    + parts.joined(separator: ", ") + " s")
        }
        let poster = try posterFrame(edit, clips: clips, timeline: timeline)

        let captions = timeline.captions.isEmpty ? nil : try await Captions(page, pack: pack, size: size)
        var problems: [PageProblem] = []
        if let captions { problems = try await captions.open(timeline.captions, locale: locale) }

        let name = file.deletingPathExtension().lastPathComponent
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let film = output.appending(path: "\(name).mp4")
        let work = FileManager.default.temporaryDirectory.appending(path: "asp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let sound = work.appending(path: "sound.caf")
        let silence = try Sound.mix(
            try sounds(edit, clips: clips, timeline: timeline),
            music: edit.music.map {
                Sound.Part(file: folder.appending(path: $0.file), start: 0, volume: $0.volume ?? 1)
            }, seconds: seconds, into: sound)
        var notes: [String] = []
        if silence > 0.05 { notes.append(String(format: "the music ends %.1f s before the film", silence)) }
        let cut = 1 - min(shape(of: clips[0].size) / shape(of: size), shape(of: size) / shape(of: clips[0].size))
        if cut > 0.02 {
            notes.append(
                "\(Int((cut * 100).rounded()))% of the app's screen is cut off at the edges, as its shape is not "
                    + "\(size); a 13-inch iPad's is")
        }

        let part = work.appending(path: "film.mp4")
        let composer = Composer(size: size, clips: edit.clips, sources: clips, timeline: timeline)
        let writer = try await FilmWriter(part, size: size, sound: sound, rules: rules)
        var pictures: [CGImage] = []
        for number in 0..<timeline.length {
            let caption = try await captions?.picture(at: number)
            let image = try composer.frame(number, caption: caption)
            try await writer.add(image, context: composer.context)
            if number % Int(Footage.rate) == 0 {
                pictures.append(try composer.picture(image))
                if number > 0, number % Int(Footage.rate * 5) == 0 {
                    say("\(Int(Double(number) / Footage.rate)) of \(Int(seconds.rounded())) s")
                }
            }
            if number == poster {
                try write(try composer.picture(image), to: output.appending(path: "poster-\(name).png"))
            }
        }
        try await writer.finish()
        try? FileManager.default.removeItem(at: film)
        try FileManager.default.moveItem(at: part, to: film)
        let facts = Facts(posterSeconds: Double(poster) / Footage.rate)
        try JSONEncoder().encode(facts).write(to: Facts.file(beside: film))
        let overview = output.appending(path: "\(name)-overview.png")
        try write(try sheet(of: pictures), to: overview)
        return Result(
            film: film, displayClass: display, seconds: seconds, posterSeconds: facts.posterSeconds,
            overview: overview, problems: problems, notes: notes)
    }

    // MARK: - Reading the edit

    struct Source {
        var take: Take
        var size: PixelSize
        var footage: Footage
        var range: Range<Int>
        var played: [Int]
    }

    private func source(of clip: Edit.Clip, locale: String) async throws -> Source {
        let folder = pack.appending(path: "takes/\(clip.take)/\(locale)")
        guard let take = try? Take.read(from: folder) else {
            throw PackError(
                "there is no take of \(clip.take) in \(locale); run asp shoot on the flow with --locale \(locale)")
        }
        guard let video = take.video, let size = take.videoSize else {
            throw PackError("the take of \(clip.take) in \(locale) has no recording; shoot it without --no-video")
        }
        let footage = try await Footage(folder.appending(path: video))
        let from = try time(of: clip.from ?? "start", in: take, footage)
        let to = try time(of: clip.to ?? "end", in: take, footage)
        let range = (start: frameNumber(max(0, from)), end: min(frameNumber(to), footage.count))
        guard range.start < range.end else {
            throw PackError(
                String(format: "%@ in %@: nothing is left between %.2f and %.2f s", clip.take, locale, from, to))
        }
        let frames = range.start..<range.end
        let moved =
            clip.pause == nil ? [Bool](repeating: true, count: frames.count) : try footage.movement(in: frames)
        let played = Timeline.played(frames, moved: moved, clip: clip, rate: Footage.rate)
        return Source(take: take, size: size, footage: footage, range: frames, played: played)
    }

    /// The accepted size whose shape is nearest to the app's screen. Apple has one size for every modern iPad, though
    /// the smaller ones are narrower.
    private func frame(for clips: [Source]) throws -> (String, PixelSize) {
        let first = clips[0]
        guard clips.allSatisfy({ $0.size == first.size }) else {
            throw PackError("the takes are not all the same size, so they cannot be one film")
        }
        let choices = specs.previews.classes.filter { $0.family == first.take.device.family }.flatMap { display in
            (first.size.isPortrait ? display.portrait : display.landscapeSizes).map { (display.id, $0) }
        }
        let wanted = shape(of: first.size)
        guard let best = choices.min(by: { abs(shape(of: $0.1) - wanted) < abs(shape(of: $1.1) - wanted) }),
            abs(shape(of: best.1) / wanted - 1) < 0.15
        else { throw PackError("no App Preview size has the shape of a screen of \(first.size)") }
        return best
    }

    private func shape(of size: PixelSize) -> Double { Double(size.width) / Double(size.height) }

    private func posterFrame(_ edit: Edit, clips: [Source], timeline: Timeline) throws -> Int {
        guard let poster = edit.poster else { return frameNumber(specs.previews.defaultPosterSeconds) }
        for (number, clip) in clips.enumerated() {
            guard let time = try? time(of: poster, in: clip.take, clip.footage) else { continue }
            if let frame = timeline.frame(showing: frameNumber(time), in: number) { return frame }
        }
        throw PackError("no clip shows the poster's moment \"\(poster)\"")
    }

    private func sounds(_ edit: Edit, clips: [Source], timeline: Timeline) throws -> [Sound.Part] {
        var parts: [Sound.Part] = []
        for (number, clip) in edit.clips.enumerated() {
            for sound in clip.sounds ?? [] {
                let time = try time(of: sound.at, in: clips[number].take, clips[number].footage)
                guard let frame = timeline.frame(showing: frameNumber(time), in: number) else {
                    throw PackError("clip \(number + 1) doesn't show \"\(sound.at)\", where \(sound.file) should play")
                }
                parts.append(
                    Sound.Part(
                        file: folder.appending(path: sound.file), start: Double(frame) / Footage.rate,
                        volume: sound.volume ?? 1))
            }
        }
        return parts
    }

    private func time(of moment: String, in take: Take, _ footage: Footage) throws -> Double {
        try take.time(of: moment, length: Double(footage.count) / Footage.rate) { time in
            try footage.change(after: frameNumber(time)).map { Double($0) / Footage.rate }
        }
    }

    private func frameNumber(_ seconds: Double) -> Int { Int((seconds * Footage.rate).rounded()) }
}

// MARK: - Captions

/// The page's captions, drawn frame by frame so that their CSS animations run at the film's pace.
@MainActor
private final class Captions {
    private let page: Page
    private var spans: [(index: Int, caption: Timeline.Caption)] = []
    private var last: (key: String, image: CIImage)?

    init(_ file: URL, pack: URL, size: PixelSize) async throws {
        page = Page(file, pack: pack, size: size, part: "data-caption", clear: true)
    }

    func open(_ captions: [Timeline.Caption], locale: String) async throws -> [PageProblem] {
        let names = try await page.open(
            locale: locale,
            style: """
                html, body { background: none !important; overflow: hidden; }
                [data-caption] { position: absolute; inset: 0; box-sizing: border-box; visibility: hidden; }
                """)
        for caption in captions {
            guard let index = names.firstIndex(of: caption.name) else {
                throw PackError("the page has no element with data-caption=\"\(caption.name)\"")
            }
            spans.append((index, caption))
        }
        // Animations have run since the page opened, and one that is over is gone, so they are started again.
        try await page.run(
            """
            window.captions = [...document.querySelectorAll("[data-caption]")];
            // An animation whose delay uses a length that isn't there would not exist at all.
            for (const e of captions) e.style.setProperty("--length", "1s");
            document.body.style.display = "none";
            document.body.offsetWidth;
            document.body.style.display = "";
            window.moves = document.getAnimations();
            for (const move of moves) move.pause();
            """)
        var problems: [PageProblem] = []
        for (index, caption) in spans {
            let seconds = Double(caption.end - caption.start) / Footage.rate
            let state = try await show(index, at: seconds / 2, of: seconds)
            problems += try await page.problems(of: index)
            let needed = Self.readingTime(state.text)
            if seconds < needed {
                problems.append(
                    PageProblem(
                        part: caption.name,
                        what: String(format: "stays %.1f s; reading it takes about %.1f s", seconds, needed)))
            }
        }
        return problems
    }

    /// The caption over a frame of the film, or nil when there is none.
    func picture(at number: Int) async throws -> CIImage? {
        guard let (index, caption) = spans.last(where: { ($0.caption.start..<$0.caption.end).contains(number) }) else {
            return nil
        }
        let state = try await show(
            index, at: Double(number - caption.start) / Footage.rate,
            of: Double(caption.end - caption.start) / Footage.rate)
        if let last, last.key == state.key { return last.image }
        let image = CIImage(cgImage: try await page.snapshot())
        last = (state.key, image)
        return image
    }

    private func show(_ index: Int, at time: Double, of seconds: Double) async throws -> (key: String, text: String) {
        let state = try await page.run(
            """
            captions.forEach((e, i) => { e.style.visibility = i === index ? "visible" : "hidden"; });
            const shown = captions[index];
            shown.style.setProperty("--length", `${seconds}s`);
            const mine = moves.filter(m => shown.contains(m.effect.target));
            for (const move of mine) move.currentTime = time * 1000;
            document.body.offsetWidth;
            // Two moments look the same when every animation is as far in both.
            const key = mine.map(m => {
              const now = m.effect.getComputedTiming();
              return `${now.progress}/${now.currentIteration}`;
            });
            return { key: `${index} ${seconds} ${key}`, text: shown.innerText };
            """, ["index": index, "time": time, "seconds": seconds])
        guard let state = state as? [String: String], let key = state["key"], let text = state["text"] else {
            throw PackError("the captions could not be read")
        }
        return (key, text)
    }

    /// Slower than reading a page, as the eyes also follow the app.
    static func readingTime(_ text: String) -> Double {
        let letters = text.unicodeScalars.filter { !$0.properties.isWhitespace }
        let dense = letters.filter { $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) }.count
        return 0.6 + Double(dense) / 8 + Double(letters.count - dense) / 18
    }
}

// MARK: - Frames

private final class Composer {
    let context: CIContext
    private let size: PixelSize
    private let clips: [Edit.Clip]
    private let sources: [Preview.Source]
    private let timeline: Timeline
    private var opened: Set<Int> = []

    init(size: PixelSize, clips: [Edit.Clip], sources: [Preview.Source], timeline: Timeline) {
        (self.size, self.clips, self.sources, self.timeline) = (size, clips, sources, timeline)
        // Web pages blend colours as they are stored, not as light, and captions should look as they do in a browser.
        context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
    }

    func frame(_ number: Int, caption: CIImage?) throws -> CIImage {
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        var result = CIImage(color: .black).cropped(to: bounds)
        for (index, placed) in timeline.placed.enumerated() where (placed.start..<placed.end).contains(number) {
            let picture = try app(index, at: number - placed.start).cropped(to: bounds)
            let arrived = placed.dissolve == 0 ? 1 : Double(number - placed.start + 1) / Double(placed.dissolve + 1)
            if arrived >= 1 {
                result = picture
            } else {
                let mask = CIVector(x: 0, y: 0, z: 0, w: ease(arrived))
                result = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": mask])
                    .composited(over: result)
            }
        }
        if let caption {
            let fit = CGAffineTransform(
                scaleX: bounds.width / caption.extent.width, y: bounds.height / caption.extent.height)
            result = caption.transformed(by: fit, highQualityDownsample: true).composited(over: result)
        }
        return result.cropped(to: bounds)
    }

    /// The app's screen in one clip, filling the frame.
    private func app(_ index: Int, at position: Int) throws -> CIImage {
        let source = sources[index]
        if opened.insert(index).inserted, let first = source.played.first, let last = source.played.last {
            try source.footage.open(first..<last + 1)
        }
        let frame = try source.footage.frame(source.played[position])
        // A simulator's recording says its colours are the Mac display's, such as P3, but holds sRGB like its
        // screenshots. Taken at its word, every colour would come out too strong.
        let stored =
            source.take.device.kind == .simulator
            ? CIImage(cvPixelBuffer: frame, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
            : CIImage(cvPixelBuffer: frame)
        let image = stored.oriented(source.footage.orientation)
        let (width, height) = (Double(size.width), Double(size.height))
        let zoom = clips[index].zoom ?? [1, 1]
        let passed = ease(Double(position) / Double(max(1, source.played.count - 1)))
        let scale =
            max(width / image.extent.width, height / image.extent.height) * (zoom[0] + (zoom[1] - zoom[0]) * passed)
        let (wide, high) = (image.extent.width * scale, image.extent.height * scale)
        let focus = clips[index].focus ?? [0.5, 0.5]
        // Core Image counts from the bottom, people from the top.
        let x = min(0, max(width - wide, width / 2 - wide * focus[0]))
        let y = min(0, max(height - high, height / 2 - high * (1 - focus[1])))
        return image.clampedToExtent()
            .transformed(
                by: CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: x, y: y)),
                highQualityDownsample: true)
    }

    func picture(_ image: CIImage) throws -> CGImage {
        guard let picture = context.createCGImage(image, from: image.extent) else {
            throw PackError("a frame was not drawn")
        }
        return picture
    }

    private func ease(_ part: Double) -> Double { part * part * (3 - 2 * part) }
}

// MARK: - The file

private final class FilmWriter {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let sound: AVAssetReader
    private let samples: AVAssetReaderTrackOutput
    private var silent = false
    private var count = 0

    init(_ file: URL, size: PixelSize, sound soundFile: URL, rules: AppleSpecs.Previews) async throws {
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        // An app's screen is so easy to encode that an average stays far below what Apple asks for. Not every Mac can
        // hold a constant rate.
        let target = rules.video.targetMbps.reduce(0, +) / Double(rules.video.targetMbps.count)
        let rate =
            Self.holdsConstantRate(size)
            ? kVTCompressionPropertyKey_ConstantBitRate as String : AVVideoAverageBitRateKey
        video = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    rate: Int(target * 1e6), AVVideoProfileLevelKey: AVVideoProfileLevelH264High40,
                    AVVideoExpectedSourceFrameRateKey: Recording.frameRate,
                    AVVideoMaxKeyFrameIntervalKey: Recording.frameRate,
                ],
            ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ])
        audio = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Sound.rate,
                AVNumberOfChannelsKey: rules.audio.channels, AVEncoderBitRateKey: rules.audio.kbps * 1000,
            ])
        let asset = AVURLAsset(url: soundFile)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw PackError("the sound was not mixed")
        }
        sound = try AVAssetReader(asset: asset)
        samples = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
        sound.add(samples)
        writer.add(video)
        writer.add(audio)
        guard sound.startReading(), writer.startWriting() else {
            throw PackError("the film was not written: \(explain(writer.error ?? sound.error))")
        }
        writer.startSession(atSourceTime: .zero)
    }

    func add(_ image: CIImage, context: CIContext) async throws {
        // The writer takes picture and sound by turns, and waits for whichever is behind.
        while !video.isReadyForMoreMediaData {
            try feedSound()
            guard writer.status == .writing else { throw failure }
            try await Task.sleep(for: .milliseconds(2))
        }
        try feedSound()
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == 0,
            let buffer
        else { throw failure }
        let attachments: [CFString: CFString] = [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        CVBufferSetAttachments(buffer, attachments as CFDictionary, .shouldPropagate)
        // Not CGColorSpace.itur_709, whose curve is another one than a player uses for these attachments.
        guard let space = CVImageBufferCreateColorSpaceFromAttachments(attachments as CFDictionary) else {
            throw PackError("the film's colours could not be set")
        }
        context.render(image, to: buffer, bounds: image.extent, colorSpace: space.takeRetainedValue())
        let time = CMTime(value: CMTimeValue(count), timescale: Recording.frameRate)
        guard adaptor.append(buffer, withPresentationTime: time) else { throw failure }
        count += 1
    }

    private static func holdsConstantRate(_ size: PixelSize) -> Bool {
        var session: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(size.width), height: Int32(size.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &session)
        guard let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        var known: CFDictionary?
        VTSessionCopySupportedPropertyDictionary(session, supportedPropertyDictionaryOut: &known)
        return (known as? [String: Any])?[kVTCompressionPropertyKey_ConstantBitRate as String] != nil
    }

    private func feedSound() throws {
        while !silent, audio.isReadyForMoreMediaData {
            if let sample = samples.copyNextSampleBuffer() {
                audio.append(sample)
            } else {
                guard sound.status == .completed else {
                    throw PackError("the sound could not be read: \(explain(sound.error))")
                }
                silent = true
                audio.markAsFinished()
            }
        }
    }

    func finish() async throws {
        video.markAsFinished()
        while !silent {
            try feedSound()
            guard writer.status == .writing else { throw failure }
            try await Task.sleep(for: .milliseconds(2))
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(count), timescale: Recording.frameRate))
        await writer.finishWriting()
        guard writer.status == .completed else { throw failure }
    }

    private var failure: PackError { PackError("the film was not written: \(explain(writer.error))") }
}
