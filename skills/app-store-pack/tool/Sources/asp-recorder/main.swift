// Records the screen of a USB-connected iPhone or iPad, from the same source QuickTime uses.
//
//   asp-recorder <out.mov> <log> <stop-file> [udid] [owner-pid]
//
// `asp shoot` wraps this in a small app of its own, because macOS treats a device's screen as a camera and asks
// for permission in the name of the app that is running. It writes one line per event to the log, and stops when
// the stop file appears or the process that asked for the recording is gone.
import AVFoundation
import AppKit
import CoreMediaIO

let words = CommandLine.arguments
guard words.count >= 4 else {
    print("usage: asp-recorder <out.mov> <log> <stop-file> [udid] [owner-pid]")
    exit(64)
}
let output = URL(fileURLWithPath: words[1])
let logURL = URL(fileURLWithPath: words[2])
let stopFile = words[3]
let wanted = words.count > 4 ? words[4].replacingOccurrences(of: "-", with: "").lowercased() : nil

let owner = words.count > 5 ? pid_t(words[5]) : nil

/// An interrupted `asp` cannot leave a stop file, and a recording nobody waits for would fill the disk.
func shouldStop() -> Bool {
    if FileManager.default.fileExists(atPath: stopFile) { return true }
    guard let owner else { return false }
    return kill(owner, 0) != 0 && errno == ESRCH
}

FileManager.default.createFile(atPath: logURL.path, contents: nil)
let logFile = try FileHandle(forWritingTo: logURL)
func log(_ line: String) {
    logFile.write(Data((line + "\n").utf8))
    try? logFile.synchronize()
}
func finish(_ line: String, code: Int32) -> Never {
    log(line)
    exit(code)
}
func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !done() {
        if Date() > end { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return true
}

/// Keeps the newest frame. The writer below samples it on a steady clock, so a stall in the stream becomes a held
/// frame and the file stays in step with real time.
final class LatestFrame: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    private var count = 0

    func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return }
        lock.withLock {
            buffer = image
            count += 1
        }
    }

    var current: (buffer: CVPixelBuffer, count: Int)? { lock.withLock { buffer.map { ($0, count) } } }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()

// Permission
nonisolated(unsafe) var granted: Bool?
if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
    log("ASKING")
    app.activate(ignoringOtherApps: true)
}
AVCaptureDevice.requestAccess(for: .video) { granted = $0 }
_ = wait(180) { granted != nil }
guard granted == true else { finish("DENIED", code: 2) }

// The device
var property = CMIOObjectPropertyAddress(
    mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
    mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
    mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
var allow: UInt32 = 1
CMIOObjectSetPropertyData(
    CMIOObjectID(kCMIOObjectSystemObject), &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allow)

var device: AVCaptureDevice?
_ = wait(15) {
    let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified)
        .devices.filter { $0.modelID == "iOS Device" }
    device =
        wanted.map { id in
            found.first { $0.uniqueID.replacingOccurrences(of: "-", with: "").lowercased() == id }
        } ?? found.first
    return device != nil
}
guard let device else { finish("NO_DEVICE", code: 3) }

// Frames
let session = AVCaptureSession()
let video = AVCaptureVideoDataOutput()
video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
video.alwaysDiscardsLateVideoFrames = true
let latest = LatestFrame()
video.setSampleBufferDelegate(latest, queue: DispatchQueue(label: "frames"))
do {
    session.addInput(try AVCaptureDeviceInput(device: device))
} catch {
    finish("BUSY \(error.localizedDescription)", code: 4)
}
session.addOutput(video)
session.startRunning()
guard wait(20, until: { latest.current != nil }), let first = latest.current else { finish("NO_FRAMES", code: 5) }
let width = CVPixelBufferGetWidth(first.buffer)
let height = CVPixelBufferGetHeight(first.buffer)

// The file
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
let input = AVAssetWriterInput(
    mediaType: .video,
    outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 40_000_000, AVVideoExpectedSourceFrameRateKey: 60,
        ],
    ])
input.expectsMediaDataInRealTime = true
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
writer.add(input)
guard writer.startWriting() else { finish("WRITE_FAILED \(writer.error?.localizedDescription ?? "")", code: 6) }
writer.startSession(atSourceTime: .zero)

let start = Date()
log("START \(String(format: "%.3f", start.timeIntervalSince1970)) \(width)x\(height)")
var tick = 0
var received = first.count
while !shouldStop() {
    let due = start.addingTimeInterval(Double(tick) / 60).timeIntervalSinceNow
    if due > 0 { Thread.sleep(forTimeInterval: due) }
    if let frame = latest.current, input.isReadyForMoreMediaData {
        adaptor.append(frame.buffer, withPresentationTime: CMTime(value: CMTimeValue(tick), timescale: 60))
    }
    tick += 1
    if tick % 60 == 0 {
        RunLoop.main.run(until: Date())
        let now = latest.current?.count ?? received
        log("SECOND \(tick / 60) \(now - received)")
        received = now
    }
}
input.markAsFinished()
nonisolated(unsafe) var written = false
writer.finishWriting { written = true }
_ = wait(60) { written }
session.stopRunning()
guard writer.status == .completed else { finish("WRITE_FAILED \(writer.error?.localizedDescription ?? "")", code: 6) }
finish("DONE \(String(format: "%.3f", Double(tick) / 60))", code: 0)
