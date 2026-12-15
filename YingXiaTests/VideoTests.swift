import AVFoundation
import ImageIO
import XCTest
@testable import YingXia

/// A two-second movie generated entirely on the test device. Red, then blue, with a green stripe
/// on the left. The optional stereo tone changes from 440 Hz to 880 Hz at the one-second mark.
enum VideoFixture {
    static func make(in folder: URL, sound: Bool = false, portrait: Bool = false) async throws -> URL {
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
            guard adaptor.append(try frame(secondHalf: i >= 30), withPresentationTime: CMTime(value: Int64(i), timescale: 30))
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
            let original = try XCTUnwrap(tracks.first)
            let track = try XCTUnwrap(timeline.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(interval, of: original, at: .zero)
            if kind == .video { track.preferredTransform = try await original.load(.preferredTransform) }
        }
        let mux = try XCTUnwrap(AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetPassthrough))
        mux.outputURL = combined
        mux.outputFileType = .mp4
        await mux.export()
        guard mux.status == .completed else { throw mux.error ?? MediaError("测试音轨合并失败。") }
        return combined
    }

    private static func frame(secondHalf: Bool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let result = CVPixelBufferCreate(kCFAllocatorDefault, 160, 96, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard result == kCVReturnSuccess, let buffer else { throw MediaError("无法创建像素缓存。") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        for y in 0..<96 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<160 {
                row[x] = x < 24 ? 0xff00ff00 : (secondHalf ? 0xff0000ff : 0xffff0000)
            }
        }
        return buffer
    }

    private static func tone(to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96_000))
        buffer.frameLength = 96_000
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<96_000 {
            let frequency = i < 48_000 ? 440.0 : 880.0
            let value = Float(0.35 * sin(2 * Double.pi * frequency * Double(i) / 48_000))
            channels[0][i] = value
            channels[1][i] = value
        }
        try file.write(from: buffer)
    }
}

final class VideoTests: XCTestCase {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func encode(_ tool: Tool, input: URL, change: (inout Settings) -> Void = { _ in }) async throws -> [URL] {
        var options = Settings(tool: tool, duration: 2)
        change(&options)
        let job = Job(tool: tool, inputs: [input], folder: try makeFolder(), options: options)
        return try await VideoEngine.run(job) { _ in }
    }

    private func image(_ movie: URL, at seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = true
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    private func checkColor(_ image: CGImage, channel: Int, x: Int = 40,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 48, bitsPerComponent: 8, bytesPerRow: 320,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 80, height: 48))
        let pixel = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self).advanced(by: 320 * 24 + 4 * x)
        for i in 0...2 {
            if i == channel { XCTAssertGreaterThan(pixel[i], 180, file: file, line: line) }
            else { XCTAssertLessThan(pixel[i], 70, file: file, line: line) }
        }
    }

    func testLivePairSharesIdentifierAndTimedFrameOnTrimmedPortrait() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true, portrait: true)
        let files = try await encode(.live, input: input) {
            $0.start = 0.5
            $0.end = 1.8
            $0.cover = 1.4
        }
        XCTAssertEqual(files.map(\.pathExtension), ["jpg", "mov"])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(files[0] as CFURL, nil))
        let attributes = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let maker = try XCTUnwrap(attributes[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any])
        let uuid = try XCTUnwrap(maker["17"] as? String)
        XCTAssertNotNil(UUID(uuidString: uuid))
        let jpeg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual([jpeg.width, jpeg.height], [96, 160])
        try checkColor(jpeg, channel: 2)

        let movie = AVURLAsset(url: files[1])
        let tags = try await movie.load(.metadata)
        let identifier = try XCTUnwrap(tags.first { ($0.key as? String) == "com.apple.quicktime.content.identifier" })
        let movieID = try await identifier.load(.stringValue)
        XCTAssertEqual(uuid, movieID)
        let tracks = try await movie.loadTracks(withMediaType: .metadata)
        let metadata = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: movie)
        let output = AVAssetReaderTrackOutput(track: metadata, outputSettings: nil)
        let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let group = try XCTUnwrap(adaptor.nextTimedMetadataGroup())
        let item = try XCTUnwrap(group.items.first)
        XCTAssertEqual(item.key as? String, "com.apple.quicktime.still-image-time")
        let value = try await item.load(.numberValue)
        XCTAssertEqual(value?.intValue, -1)
        XCTAssertEqual(group.timeRange.start.seconds, 0.9, accuracy: 0.002)
        let still = try await image(files[1], at: group.timeRange.start.seconds)
        try checkColor(still, channel: 2)
        let sound = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)
    }

    func testReversalAcrossWindowsAndMute() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true)
        for silent in [false, true] {
            let files = try await encode(.reverse, input: input) { $0.mute = silent }
            let movie = AVURLAsset(url: files[0])
            let duration = try await movie.load(.duration)
            let sound = try await movie.loadTracks(withMediaType: .audio)
            XCTAssertEqual(sound.count, silent ? 0 : 1)
            XCTAssertEqual(duration.seconds, 2, accuracy: 0.035)
            for t in [0.1, 0.9, 1.1, 1.9] {
                let frame = try await image(files[0], at: t)
                try checkColor(frame, channel: t < 1 ? 2 : 0)
            }
        }
    }

    func testSpeedKeepsAudioAndChangesDuration() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true)
        for rate in [0.5, 2.0] {
            let files = try await encode(.speed, input: input) { $0.rate = rate; $0.keepPitch = rate > 1 }
            let movie = AVURLAsset(url: files[0])
            let duration = try await movie.load(.duration)
            let tracks = try await movie.loadTracks(withMediaType: .audio)
            let track = try XCTUnwrap(tracks.first)
            let audioRange = try await track.load(.timeRange)
            XCTAssertEqual(duration.seconds, 2 / rate, accuracy: 0.035)
            XCTAssertEqual(audioRange.duration.seconds, 2 / rate, accuracy: 0.08)
        }
    }

    func testRotationMirrorAndCompression() async throws {
        let input = try await VideoFixture.make(in: makeFolder())
        let rotation = try await encode(.rotate, input: input)
        let portrait = try await image(rotation[0], at: 0.5)
        XCTAssertEqual([portrait.width, portrait.height], [96, 160])
        let mirror = try await encode(.rotate, input: input) { $0.rotation = 0; $0.mirrorX = true }
        let flipped = try await image(mirror[0], at: 0.2)
        try checkColor(flipped, channel: 1, x: 75)
        try checkColor(flipped, channel: 0, x: 5)

        let zip = try await encode(.videozip, input: input) { $0.targetMB = 0.15; $0.videoEdge = 80 }
        XCTAssertLessThanOrEqual(fileSize(zip[0]), 150_000)
        let smaller = try await image(zip[0], at: 1.5)
        XCTAssertEqual([smaller.width, smaller.height], [80, 48])
        try checkColor(smaller, channel: 2)
        do {
            _ = try await encode(.videozip, input: input) { $0.targetMB = 0.001 }
            XCTFail("目标过小时应明确提示。")
        } catch is MediaError {}
    }

    func testCancellationRemovesPartialMovieAndKeepsInput() async throws {
        let folder = try makeFolder()
        let input = try await VideoFixture.make(in: folder)
        let job = Job(tool: .rotate, inputs: [input], folder: folder, options: Settings(tool: .rotate, duration: 2))
        let task = Task {
            try await VideoEngine.run(job) { fraction in
                if fraction > 0.25 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("取消后不应交付半成品。")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
    }
}
