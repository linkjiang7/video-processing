#if DEBUG || YINGXIA_CI_PHOTOS
import AVFoundation
import CoreGraphics

/// A two-second movie generated entirely on the test device. Red, then blue, with a green stripe
/// on the left. The optional stereo tone changes from 440 Hz to 880 Hz at the one-second mark.
enum VideoFixture {
    #if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
    // The app entry point and editor must agree on which simulated import to load.
    enum RepairSample: String {
        case stripe = "-verifySyntheticRepair"
        case letters = "-verifySyntheticWhite"
        case photo = "-verifySyntheticStamp"

        case wall = "-verifyWallpaper"
        case mark = "-verifyWatermark"
        var tool: Tool {
            switch self {
            case .photo: return .repairImage
            case .wall: return .wallpaper
            case .mark: return .watermark
            default: return .repairVideo
            }
        }
    }

    static var requestedRepair: RepairSample? {
        ProcessInfo.processInfo.arguments.compactMap { RepairSample(rawValue: $0) }.first
    }
    #endif

    /// Deterministic landscapes used only by CI. The user's library is not read.
    static func printSample(_ index: Int, in folder: URL) throws -> URL {
        let ctx = try ImageEngine.canvas(width: 960, height: 800, alpha: false)
        func rgb(_ n: Int, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: alpha)
        }
        let colors = [[0x435485, 0xFEB984, 0x924B50, 0x402948],
                      [0x477E88, 0xF7F1C9, 0x549783, 0x163C45],
                      [0x719DCA, 0xEBF0F4, 0x4878A4, 0x293E66],
                      [0x201C50, 0xD798B8, 0x57497A, 0x141832]][index]
        let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: [rgb(colors[0]), rgb(colors[1])] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 480, y: 800), end: CGPoint(x: 480, y: 188),
                               options: [.drawsAfterEndLocation])
        ctx.setFillColor(rgb(0xFFEDC4))
        let center = [612, 347, 458, 657][index]
        ctx.fillEllipse(in: CGRect(x: center - 93, y: 438 + index * 23, width: 186, height: 186))
        for layer in 0...3 {
            ctx.setFillColor(rgb(colors[layer < 2 ? 2 : 3], layer == 3 ? 1 : 0.53))
            ctx.move(to: .zero)
            for x in stride(from: 0, through: 960, by: 4) {
                let u = Double(x) / 105 + Double(layer * 3 + index)
                let y = 368 - 78 * Double(layer) + 71 * sin(u) + 24 * cos(2 * u) + 3 * sin(41 * u)
                ctx.addLine(to: CGPoint(x: Double(x), y: y))
            }
            ctx.addLine(to: CGPoint(x: 960, y: 0))
            ctx.closePath()
            ctx.fillPath()
        }
        let file = folder.appendingPathComponent("mountain-\(index).png")
        try ImageEngine.write(unwrap(ctx.makeImage()), ext: "png", quality: 1, to: file)
        return file
    }

    /// Two white letters over translucent blue, with a green line between them.
    static func makeStamp(in folder: URL) throws -> URL {
        let canvas = try ImageEngine.canvas(width: 160, height: 96, alpha: true)
        canvas.setFillColor(red: 0, green: 0, blue: 1, alpha: 0.5)
        canvas.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
        canvas.clear(CGRect(x: 0, y: 0, width: 12, height: 96))
        canvas.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        canvas.fill(CGRect(x: 78, y: 24, width: 4, height: 48))
        canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for x in [46, 96] {
            canvas.fill(CGRect(x: x + 6, y: 30, width: 6, height: 36))
            for y in [30, 60] { canvas.fill(CGRect(x: x, y: y, width: 18, height: 6)) }
        }
        let url = folder.appendingPathComponent(UUID().uuidString + ".png")
        try ImageEngine.write(unwrap(canvas.makeImage()), ext: "png", quality: 1, to: url)
        return url
    }

    private static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw MediaError("测试视频资源创建失败。") }
        return value
    }

    static func make(in folder: URL, sound: Bool = false, portrait: Bool = false,
                     moveStripe: Bool = false, whiteLetters: Bool = false) async throws -> URL {
        let stem = folder.appendingPathComponent(UUID().uuidString)
        let movie = stem.appendingPathExtension("mp4")
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96
        ])
        if portrait { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 96, ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw MediaError("无法添加测试轨道。") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError("无法生成测试视频。") }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<60 {
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    throw writer.error ?? MediaError("测试视频编码超时。")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard adaptor.append(try frame(secondHalf: i >= 30, moveStripe: moveStripe, whiteLetters: whiteLetters), withPresentationTime: CMTime(value: Int64(i), timescale: 30))
            else { throw writer.error ?? MediaError("无法生成测试帧。") }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MediaError("测试视频写入失败。") }
        guard sound else { return movie }

        let audioFile = stem.appendingPathExtension("m4a")
        let combined = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: audioFile)
        }
        try tone(to: audioFile)
        let timeline = AVMutableComposition()
        let interval = CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))
        let sources = [AVURLAsset(url: movie), AVURLAsset(url: audioFile)]
        for (asset, kind) in zip(sources, [AVMediaType.video, AVMediaType.audio]) {
            let tracks = try await asset.loadTracks(withMediaType: kind)
            let original = try unwrap(tracks.first)
            let track = try unwrap(timeline.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(interval, of: original, at: .zero)
            if kind == .video { track.preferredTransform = try await original.load(.preferredTransform) }
        }
        let mux = try unwrap(AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetPassthrough))
        mux.outputURL = combined
        mux.outputFileType = .mp4
        await mux.export()
        guard mux.status == .completed else { throw mux.error ?? MediaError("测试音轨合并失败。") }
        return combined
    }

    private static func frame(secondHalf: Bool, moveStripe: Bool, whiteLetters: Bool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let result = CVPixelBufferCreate(kCFAllocatorDefault, 160, 96, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard result == kCVReturnSuccess, let buffer else { throw MediaError("无法创建像素缓存。") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try unwrap(CVPixelBufferGetBaseAddress(buffer))
        for y in 0..<96 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<160 {
                if whiteLetters {
                    let stem = (52..<58).contains(x) || (102..<108).contains(x)
                    let ends = (46..<64).contains(x) || (96..<114).contains(x)
                    let white = (stem && (30..<66).contains(y)) ||
                                (ends && ((30..<36).contains(y) || (60..<66).contains(y)))
                    let green = (76..<84).contains(x) && (28..<68).contains(y)
                    row[x] = white ? 0xffffffff : (green ? 0xff00ff00 : (secondHalf ? 0xff0000ff : 0xffff0000))
                    continue
                }
                let marked = moveStripe && secondHalf ? x >= 136 : x < 24
                row[x] = marked ? 0xff00ff00 : (secondHalf ? 0xff0000ff : 0xffff0000)
            }
        }
        return buffer
    }

    private static func tone(to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ])
        let buffer = try unwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96_000))
        buffer.frameLength = 96_000
        let channels = try unwrap(buffer.floatChannelData)
        for i in 0..<96_000 {
            let frequency = i < 48_000 ? 440.0 : 880.0
            let value = Float(0.35 * sin(2 * Double.pi * frequency * Double(i) / 48_000))
            channels[0][i] = value
            channels[1][i] = value
        }
        try file.write(from: buffer)
    }
}
#endif
