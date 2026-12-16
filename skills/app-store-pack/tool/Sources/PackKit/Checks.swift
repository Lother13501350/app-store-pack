import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What was found wrong with one file. Errors are refused by App Store Connect or break an Apple
/// requirement; warnings are worth a look.
public struct CheckResult: Codable, Sendable {
    public var file: String
    public var kind: String
    public var displayClass: String?
    public var facts: [String: String]
    public var errors: [String]
    public var warnings: [String]

    public init(file: String, kind: String) {
        self.file = file
        self.kind = kind
        facts = [:]
        errors = []
        warnings = []
    }

    public var passed: Bool { errors.isEmpty }
}

// MARK: - Screenshots

public func checkScreenshot(_ url: URL, specs: AppleSpecs) -> CheckResult {
    var result = CheckResult(file: url.lastPathComponent, kind: "screenshot")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let type = CGImageSourceGetType(source) as String?,
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int,
        let height = properties[kCGImagePropertyPixelHeight] as? Int
    else {
        result.errors.append("not a readable image")
        return result
    }
    let size = PixelSize(width, height)
    result.facts["size"] = size.description
    result.facts["format"] = UTType(type)?.preferredFilenameExtension ?? type

    if type != UTType.png.identifier, type != UTType.jpeg.identifier {
        result.errors.append("format is \(result.facts["format"] ?? type); App Store Connect takes PNG or JPEG")
    }
    if properties[kCGImagePropertyHasAlpha] as? Bool == true {
        result.errors.append("has an alpha channel; App Store Connect refuses transparency")
    }
    if let model = properties[kCGImagePropertyColorModel] as? String, model != kCGImagePropertyColorModelRGB as String {
        result.errors.append("colour model is \(model); expected RGB")
    }
    let classes = specs.screenshotClasses(accepting: size)
    result.displayClass = classes.first?.id
    if classes.isEmpty {
        result.errors.append("\(size) is not an accepted screenshot size")
    }
    return result
}

// MARK: - App previews

public struct H264Profile: Equatable, Sendable {
    public var profile: Int
    public var level: Int

    /// Reads the profile and level bytes of an `avcC` configuration record.
    public init?(avcC data: Data) {
        let bytes = [UInt8](data.prefix(4))
        guard bytes.count == 4, bytes[0] == 1 else { return nil }
        profile = Int(bytes[1])
        level = Int(bytes[3])
    }
}

public func checkPreview(_ url: URL, specs: AppleSpecs) async -> CheckResult {
    var result = CheckResult(file: url.lastPathComponent, kind: "preview")
    let rules = specs.previews
    if !rules.extensions.contains(url.pathExtension.lowercased()) {
        result.errors.append(".\(url.pathExtension) is not accepted; use .mov, .m4v or .mp4")
    }
    if let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        result.facts["megabytes"] = String(format: "%.1f", Double(bytes) / 1e6)
        if bytes > rules.maxBytes { result.errors.append("larger than 500 MB") }
    }
    let asset = AVURLAsset(url: url)
    do {
        let seconds = try await asset.load(.duration).seconds
        result.facts["seconds"] = String(format: "%.2f", seconds)
        if seconds < rules.minSeconds - 0.001 || seconds > rules.maxSeconds + 0.001 {
            result.errors.append(String(format: "%.2f s long; App Previews are 15 to 30 s", seconds))
        }
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            result.errors.append("no video track")
            return result
        }
        try await checkVideo(video, rules: rules, specs: specs, into: &result)
        try await checkAudio(asset.loadTracks(withMediaType: .audio), rules: rules, into: &result)
    } catch {
        result.errors.append("not a readable video: \(error.localizedDescription)")
    }
    return result
}

private let proRes422HQ = "apch"

private func checkVideo(
    _ track: AVAssetTrack, rules: AppleSpecs.Previews, specs: AppleSpecs, into result: inout CheckResult
) async throws {
    let (natural, transform, rate, dataRate, formats) = try await track.load(
        .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
    let shown = natural.applying(transform)
    let size = PixelSize(Int(abs(shown.width).rounded()), Int(abs(shown.height).rounded()))
    result.facts["size"] = size.description
    result.facts["fps"] = String(format: "%.2f", rate)
    result.facts["mbps"] = String(format: "%.1f", Double(dataRate) / 1e6)

    result.displayClass = specs.previewClasses(accepting: size).first?.id
    if result.displayClass == nil { result.errors.append("\(size) is not an accepted App Preview size") }
    if Double(rate) > rules.maxFrameRate + 0.01 {
        result.errors.append(String(format: "%.2f fps; the maximum is 30", rate))
    }

    guard let format = formats.first else {
        result.errors.append("the video track has no format")
        return
    }
    let codec = fourCC(CMFormatDescriptionGetMediaSubType(format))
    result.facts["codec"] = codec
    if codec == proRes422HQ {
        if !result.file.lowercased().hasSuffix(".mov") { result.errors.append("ProRes is only accepted as .mov") }
        return
    }
    guard codec == rules.video.codec else {
        result.errors.append("video codec is \(codec); App Store Connect takes H.264 or ProRes 422 HQ")
        return
    }
    let target = rules.video.targetMbps
    let mbps = Double(dataRate) / 1e6
    if mbps < target[0] * 0.8 || mbps > target[1] * 1.1 {
        result.warnings.append(String(format: "%.1f Mbps; Apple's target is 10 to 12 Mbps", mbps))
    }
    let atoms =
        CMFormatDescriptionGetExtension(
            format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
    if let data = atoms?["avcC"] as? Data, let h264 = H264Profile(avcC: data) {
        result.facts["h264"] = "profile \(h264.profile), level \(Double(h264.level) / 10)"
        if h264.profile > rules.video.maxProfile { result.errors.append("H.264 profile above High") }
        if h264.level > rules.video.maxLevel {
            result.errors.append("H.264 level \(Double(h264.level) / 10); the maximum is 4.0")
        }
    }
}

private func checkAudio(
    _ tracks: [AVAssetTrack], rules: AppleSpecs.Previews, into result: inout CheckResult
) async throws {
    guard let track = tracks.first else {
        result.errors.append("no audio track; Apple's audio requirement is stereo AAC (silence is fine)")
        return
    }
    guard let format = try await track.load(.formatDescriptions).first,
        let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
    else {
        result.errors.append("the audio track has no format")
        return
    }
    let codec = fourCC(stream.mFormatID)
    result.facts["audio"] =
        "\(codec.trimmingCharacters(in: .whitespaces)) \(stream.mChannelsPerFrame)ch \(Int(stream.mSampleRate)) Hz"
    // PCM is only listed for ProRes files.
    let pcm = codec == "lpcm" && result.facts["codec"] == proRes422HQ
    if codec != rules.audio.codec, !pcm { result.errors.append("audio codec is \(codec); expected AAC") }
    if !rules.audio.sampleRates.contains(stream.mSampleRate) {
        result.errors.append("audio at \(Int(stream.mSampleRate)) Hz; expected 44.1 or 48 kHz")
    }
    let stereo =
        Int(stream.mChannelsPerFrame) == rules.audio.channels
        || (tracks.count == 2 && stream.mChannelsPerFrame == 1)
    if !stereo { result.errors.append("audio is not stereo") }
    for track in tracks where try await !track.load(.isEnabled) {
        result.errors.append("an audio track is disabled; every track must be enabled")
    }
}

func fourCC(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
}

// MARK: - Store text

public func checkText(_ text: String, limit: AppleSpecs.TextLimit) -> CheckResult {
    var result = CheckResult(file: limit.file, kind: "text")
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    result.facts["characters"] = "\(value.count)"
    if value.count > limit.limit {
        result.errors.append("\(limit.key) is \(value.count) characters; the limit is \(limit.limit)")
    } else if let bytes = limit.warnBytes, value.utf8.count > bytes {
        result.warnings.append("\(limit.key) is \(value.utf8.count) bytes. \(limit.note ?? "")")
    }
    return result
}

// MARK: - Sets

/// Checks one file as what it is, or returns nil when it isn't part of a listing.
public func checkFile(_ file: URL, specs: AppleSpecs) async -> CheckResult? {
    switch file.pathExtension.lowercased() {
    case "png", "jpg", "jpeg":
        return checkScreenshot(file, specs: specs)
    case let type where specs.previews.extensions.contains(type):
        return await checkPreview(file, specs: specs)
    case "txt":
        guard let limit = specs.text.first(where: { $0.file == file.lastPathComponent }) else { return nil }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            var result = CheckResult(file: file.lastPathComponent, kind: "text")
            result.errors.append("not UTF-8 text")
            return result
        }
        return checkText(text, limit: limit)
    default:
        return nil
    }
}

/// Checks every screenshot, preview and store text under a folder, and that each set is complete.
public func checkFolder(_ root: URL, specs: AppleSpecs) async throws -> [CheckResult] {
    let keys: [URLResourceKey] = [.isRegularFileKey]
    guard
        let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { throw PackError("cannot read \(root.path)") }
    let files = walker.compactMap { $0 as? URL }.sorted { $0.path < $1.path }
    let base = root.standardizedFileURL.path + "/"
    var results: [CheckResult] = []
    for file in files {
        let path = file.standardizedFileURL.path
        let relative = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : file.lastPathComponent
        // Poster frames and overviews are for the person to look at; they are never uploaded.
        if file.lastPathComponent.hasPrefix("poster") || file.lastPathComponent.hasSuffix("-overview.png") { continue }
        guard var result = await checkFile(file, specs: specs) else { continue }
        result.file = relative
        results.append(result)
    }
    results += checkSets(results, specs: specs)
    return results
}

/// Rules about a whole set rather than one file: how many, and the sizes Apple insists on.
public func checkSets(_ results: [CheckResult], specs: AppleSpecs) -> [CheckResult] {
    func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    var out: [CheckResult] = []

    let shots = results.filter { $0.kind == "screenshot" }
    for (locale, group) in joinSizeFolders(Dictionary(grouping: shots, by: { folder($0.file) }))
        .sorted(by: { $0.key < $1.key })
    {
        var set = CheckResult(file: locale.isEmpty ? "." : locale, kind: "screenshot set")
        let byClass = Dictionary(grouping: group.compactMap(\.displayClass), by: { $0 }).mapValues(\.count)
        for (id, count) in byClass.sorted(by: { $0.key < $1.key }) {
            set.facts[id] = "\(count)"
            if count > specs.screenshots.maxPerSet {
                set.errors.append("\(count) screenshots for \(id); the maximum is \(specs.screenshots.maxPerSet)")
            }
        }
        let families = Set(byClass.keys.compactMap { specs.screenshotClass($0)?.family })
        for required in specs.screenshots.classes where required.required == true && families.contains(required.family)
        {
            if byClass[required.id] == nil {
                set.errors.append("no \(required.id) screenshots (\(required.name)); Apple requires at least one")
            }
        }
        out.append(set)
    }

    let previews = results.filter { $0.kind == "preview" }
    for (locale, group) in Dictionary(grouping: previews, by: { folder($0.file) }).sorted(by: { $0.key < $1.key }) {
        // The same file can fill several slots; fastlane names them IPHONE_67_01.mp4, IPHONE_65_01.mp4 …
        let slots = Dictionary(grouping: group) { result in
            let name = (result.file as NSString).lastPathComponent
            let slot = name.prefixMatch(of: /(IPHONE|IPAD|IPAD_PRO|IPAD_PRO_3GEN)_\d+/.ignoresCase())
            return slot.map { $0.0.uppercased() } ?? result.displayClass ?? "an unknown size"
        }
        var set = CheckResult(file: locale.isEmpty ? "." : locale, kind: "preview set")
        for (slot, files) in slots.sorted(by: { $0.key < $1.key }) where files.count > specs.previews.maxPerSet {
            set.errors.append("\(files.count) previews for \(slot); the maximum is \(specs.previews.maxPerSet)")
        }
        out.append(set)
    }
    return out
}

/// Screenshots are kept either in one folder per language, or split further into one folder per display size. The
/// latter are one set together, so they are joined under their parent.
func joinSizeFolders(_ folders: [String: [CheckResult]]) -> [String: [CheckResult]] {
    var joined = folders
    let siblings = Dictionary(grouping: folders.keys.filter { !$0.isEmpty }) {
        ($0 as NSString).deletingLastPathComponent
    }
    for (parent, names) in siblings where names.count > 1 {
        let classes = names.map { Set(folders[$0, default: []].compactMap(\.displayClass)) }
        let oneSizeEach = classes.allSatisfy { $0.count == 1 } && Set(classes).count == names.count
        let languages = names.contains {
            ($0 as NSString).lastPathComponent.wholeMatch(of: /[a-z]{2,3}(-[A-Za-z]{2,4})?/) != nil
        }
        guard oneSizeEach, !languages else { continue }
        for name in names { joined[parent, default: []] += joined.removeValue(forKey: name) ?? [] }
    }
    return joined
}
