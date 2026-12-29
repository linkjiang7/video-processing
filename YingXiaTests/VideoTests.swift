import AVFoundation
import ImageIO
import XCTest
@testable import YingXia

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
        let result = try await VideoEngine.run(job) { _ in }
        let contents = try FileManager.default.contentsOfDirectory(atPath: job.folder.path)
        XCTAssertEqual(contents.sorted(), result.map(\.lastPathComponent).sorted(), tool.rawValue)
        return result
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

    // Measure the actual decoded samples. A track filled with silence can still
    // have the correct reported duration, and playback-rate and pitch are independent.
    private func checkTone(_ movie: URL, duration: Double, rate: Double, keepPitch: Bool,
                           file: StaticString = #filePath, line: UInt = #line) async throws {
        var settings = Settings(tool: .extract, duration: duration)
        settings.audioFormat = "wav"
        let job = Job(tool: .extract, inputs: [movie], folder: try makeFolder(), options: settings)
        let result = try await AudioEngine.run(job) { _ in }
        let audio = try AVAudioFile(forReading: XCTUnwrap(result.first))
        let hz = audio.processingFormat.sampleRate
        XCTAssertGreaterThan(hz, 0)
        let frames = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                  frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: frames)
        let pcm = try XCTUnwrap(frames.floatChannelData).pointee
        let n = Int(frames.frameLength)
        XCTAssertEqual(Double(n) / hz, duration, accuracy: 0.035, file: file, line: line)
        let tail = min(Int(0.075 * hz), n / 5)
        guard n > 4 * tail, tail > 0 else { return XCTFail("测试音轨被截断", file: file, line: line) }
        let desc = "\(rate)x keepPitch=\(keepPitch)"
        for (center, tone) in [(n / 4, 440.0), (3 * n / 4, 880.0)] {
            let half = min(n / 10, Int(0.10 * hz))
            var rising = 0
            var below = false
            for frame in (center - half)..<(center + half) {
                if pcm[frame] < -0.04 { below = true }
                if below && pcm[frame] > 0.04 { rising += 1; below = false }
            }
            let measured = Double(rising) * hz / Double(2 * half)
            let target = tone * (keepPitch ? 1 : rate)
            XCTAssertEqual(measured, target, accuracy: max(10, target * 0.05),
                           "\(desc) \(tone) Hz", file: file, line: line)
        }
        let peak = ((n - tail)..<n).reduce(Float(0)) { max($0, abs(pcm[$1])) }
        XCTAssertGreaterThan(peak, 0.035, "\(desc) 片尾不应静音", file: file, line: line)
    }

    func testSpeedKeepsAudioAndChangesDuration() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true)
        let source = try await AVURLAsset(url: input).loadTracks(withMediaType: .audio)
        let original = try await XCTUnwrap(source.first).load(.timeRange)
        print("Source audio", original.start.seconds, original.duration.seconds)
        try await checkTone(input, duration: 2, rate: 1, keepPitch: true)
        for rate in [0.5, 2.0, 0.25, 0.75, 1, 1.25, 1.5, 3, 4] {
            let files = try await encode(.speed, input: input) {
                $0.rate = rate
                $0.keepPitch = rate > 1
            }
            XCTAssertEqual(files.map(\.lastPathComponent), ["映匣-视频变速.mp4"])
            XCTAssertGreaterThan(fileSize(files[0]), 0)
            let movie = AVURLAsset(url: files[0])
            let duration = try await movie.load(.duration)
            let tracks = try await movie.loadTracks(withMediaType: .audio)
            let track = try XCTUnwrap(tracks.first)
            let audioRange = try await track.load(.timeRange)
            print("Speed audio", rate, audioRange.start.seconds, audioRange.duration.seconds)
            XCTAssertEqual(duration.seconds, 2 / rate, accuracy: 0.035, "\(rate)x video")
            XCTAssertEqual(audioRange.start.seconds, 0, accuracy: 0.01, "\(rate)x audio start")
            let expectedAudio = rate == 1 ? original.duration.seconds : 2 / rate
            XCTAssertEqual(audioRange.duration.seconds, expectedAudio, accuracy: 0.025, "\(rate)x audio")
            try await checkTone(files[0], duration: 2 / rate, rate: rate, keepPitch: rate > 1)
            let early = try await image(files[0], at: 0.5 / rate)
            let late = try await image(files[0], at: 1.5 / rate)
            try checkColor(early, channel: 0)
            try checkColor(late, channel: 2)
        }
    }

    func testSpeedKeepsPitchAndTrimPointOnSoundtrack() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true)
        for rate in [0.5, 2.0, 0.25, 0.75, 1.25, 4.0] {
            let files = try await encode(.speed, input: input) {
                $0.rate = rate
                $0.start = 0.5
                $0.end = 1.5
                $0.keepPitch = rate < 1
            }
            let tracks = try await AVURLAsset(url: files[0]).loadTracks(withMediaType: .audio)
            let span = try await XCTUnwrap(tracks.first).load(.timeRange)
            XCTAssertEqual(span.start.seconds, 0, accuracy: 0.025)
            XCTAssertEqual(span.duration.seconds, 1 / rate, accuracy: 0.025)
            try await checkTone(files[0], duration: 1 / rate, rate: rate, keepPitch: rate < 1)
        }
    }

    func testRetimesOnlyTheRequestedRangeWhenMuted() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true)
        for rate in [0.5, 2.0] {
            let files = try await encode(.speed, input: input) {
                $0.start = 0.5
                $0.end = 1.5
                $0.rate = rate
                $0.mute = true
            }
            let movie = AVURLAsset(url: files[0])
            let duration = try await movie.load(.duration)
            XCTAssertEqual(duration.seconds, 1 / rate, accuracy: 0.035)
            let audio = try await movie.loadTracks(withMediaType: .audio)
            XCTAssertTrue(audio.isEmpty)
            let early = try await image(files[0], at: 0.25 / rate)
            let late = try await image(files[0], at: 0.75 / rate)
            try checkColor(early, channel: 0)
            try checkColor(late, channel: 2)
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
        let original = try Data(contentsOf: input)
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
        XCTAssertEqual(try Data(contentsOf: input), original)
        // A cancelled export must not block reusing the same destination.
        let retry = try await VideoEngine.run(job) { _ in }
        XCTAssertEqual(retry, [job.output("mp4")])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.sorted(), [input.lastPathComponent, retry[0].lastPathComponent].sorted())
    }
}

extension VideoTests {
    func testRepairMovesAtExactFrameAndKeepsAudio() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true, moveStripe: true)
        let sourceBytes = try Data(contentsOf: input)
        let first = RepairRegion(rect: CGRect(x: 0, y: 0, width: 0.20, height: 1), end: 2)
        var (left, right) = try XCTUnwrap(first.split(at: 1))
        right.rect.origin.x = 0.8
        let files = try await encode(.repairVideo, input: input) { $0.repairs = [left, right] }
        var options = Settings(tool: .repairVideo, duration: 2)
        options.repairs = [right, left, left]
        XCTAssertEqual(options.repairCheckpoints, [0.5, 1.5])
        for t in options.repairCheckpoints {
            let frame = try await RepairedFrame.read(url: files[0], time: t)
            XCTAssertEqual(frame.time, t, accuracy: 1.0 / 30.0)
            try checkColor(frame.image, channel: t < 1 ? 0 : 2, x: t < 1 ? 5 : 75)
        }
        XCTAssertEqual(files.map(\.pathExtension), ["mp4"])
        let movie = AVURLAsset(url: files[0])
        let duration = try await movie.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.035)
        let sound = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)
        try await checkTone(files[0], duration: 2, rate: 1, keepPitch: true)
        for index in [0, 12, 29, 30, 31, 58, 59] {
            let t = Double(index) / 30
            let original = try await image(input, at: t)
            try checkColor(original, channel: 1, x: index < 30 ? 5 : 75)
            let repaired = try await image(files[0], at: t)
            for column in [5, 40, 75] {
                try checkColor(repaired, channel: index < 30 ? 0 : 2, x: column)
            }
        }
        XCTAssertEqual(try Data(contentsOf: input), sourceBytes)
    }

    func testRepairPortraitUsesUprightCoordinatesOnlyDuringInterval() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true, portrait: true)
        let files = try await encode(.repairVideo, input: input) {
            $0.mute = true
            $0.repairs = [RepairRegion(rect: CGRect(x: 0, y: 0, width: 1, height: 0.2), start: 0.5, end: 1)]
        }
        let movie = AVURLAsset(url: files[0])
        let sound = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertTrue(sound.isEmpty)
        for tick in [14, 15, 29, 30, 50] {
            let frame = try await image(files[0], at: Double(tick) / 30)
            XCTAssertEqual([frame.width, frame.height], [96, 160])
            let top = try XCTUnwrap(frame.cropping(to: CGRect(x: 12, y: 4, width: 72, height: 14)))
            try checkColor(top, channel: (15..<30).contains(tick) ? 0 : 1)
            try checkColor(frame, channel: tick < 30 ? 0 : 2)
        }
    }
}

extension VideoTests {
    func testRepairWhiteInkPreservesGreenFeatureAndAudio() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true, whiteLetters: true)
        let original = try Data(contentsOf: input)
        var region = RepairRegion(rect: CGRect(x: 38.0 / 160, y: 20.0 / 96,
                                                width: 84.0 / 160, height: 56.0 / 96),
                                  end: 2, white: true)
        let ink = try await WhiteSampler.extract(url: input, region: region)
        XCTAssertTrue((10...45).contains(ink.percent))
        XCTAssertTrue(ink.rows[28].contains { $0.contains(16) })
        XCTAssertFalse(ink.rows[28].contains { $0.contains(42) })
        region.ink = ink
        let files = try await encode(.repairVideo, input: input) { $0.repairs = [region] }
        for tick in [0, 17, 29, 30, 48, 58] {
            let result = try await image(files[0], at: Double(tick) / 30)
            try checkColor(result, channel: 1, x: 40)
            for x in [27, 52] { try checkColor(result, channel: tick < 30 ? 0 : 2, x: x) }
        }
        try await checkTone(files[0], duration: 2, rate: 1, keepPitch: true)
        XCTAssertEqual(try Data(contentsOf: input), original)
        let pieces = try XCTUnwrap(region.split(at: 1))
        XCTAssertTrue(pieces.0.needsInk && pieces.1.needsInk)
        XCTAssertThrowsError(try RepairRegion.validate([pieces.0, pieces.1], duration: 2))
        try RepairRegion.validate([pieces.0, pieces.1], duration: 2, editing: true)
    }

    func testRepairWhiteInkRejectsShortIntervalAndPlainFrames() async throws {
        let input = try await VideoFixture.make(in: makeFolder())
        let area = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        for duration: Double in [0.05, 2.0] {
            let box = RepairRegion(rect: area, end: duration, white: true)
            do {
                _ = try await WhiteSampler.extract(url: input, region: box)
                XCTFail("No stable text is present.")
            } catch is MediaError {}
        }
    }
}

extension VideoTests {
    func testMotionUsesOnlyUncoveredSourceAndPreservesOutside() throws {
        typealias Pixel = SIMD4<UInt8>
        let n = 64
        var mask = [UInt8](repeating: 0, count: n * n)
        for y in 24..<40 {
            for x in 29..<32 { mask[y * n + x] = 255 }
        }
        func stripes(_ offset: Int, fill: Int) -> [Pixel] {
            var pixels = [Pixel](repeating: .zero, count: n * n)
            for y in 0..<n {
                for x in 0..<n {
                    let level = 100 + ((x + offset) * 37 + y * 11) % 101
                    let v = UInt8(level + (mask[y * n + x] != 0 ? fill : 0))
                    pixels[y * n + x] = Pixel(v, v, v, 255)
                }
            }
            return pixels
        }
        let truth = stripes(4, fill: 0)
        let before = stripes(4, fill: -30)
        var repaired: [[Pixel]] = []
        for fill in [-90, 40] {
            let history = try XCTUnwrap(BackgroundHistory(mask: mask, side: n, validX: 0..<n, validY: 0..<n))
            var old = stripes(0, fill: fill), next = before
            try history.stabilize(&old, at: 0)
            try history.stabilize(&next, at: 1.0 / 30)
            for i in mask.indices {
                if mask[i] == 0 { XCTAssertEqual(next[i], before[i]) }
                else { XCTAssertLessThan(abs(Int(next[i].x) - Int(truth[i].x)), 12) }
            }
            repaired.append(next)
        }
        XCTAssertEqual(repaired[0], repaired[1])
    }

    func testMotionStopsAtCutsTimeGapsAndDuplicateFrames() throws {
        typealias Pixel = SIMD4<UInt8>
        let n = 48
        var mask = [UInt8](repeating: 0, count: n * n)
        let target = 24 * n + 24
        mask[target] = 255
        let history = try XCTUnwrap(BackgroundHistory(mask: mask, side: n, validX: 0..<n, validY: 0..<n))
        func frame(_ level: UInt8, _ estimate: UInt8, _ time: Double) throws -> UInt8 {
            var image = [Pixel](repeating: Pixel(level, level, level, 255), count: n * n)
            image[target] = Pixel(estimate, estimate, estimate, 255)
            try history.stabilize(&image, at: time)
            return image[target].x
        }
        XCTAssertEqual(try frame(90, 90, 0), 90)
        XCTAssertEqual(try frame(90, 94, 0.04), 90)
        XCTAssertEqual(try frame(211, 213, 0.08), 213)
        XCTAssertEqual(try frame(211, 217, 0.56), 217)
        XCTAssertEqual(try frame(211, 215, 0.56), 215)
        XCTAssertEqual(try frame(211, 212, 0.1), 212)
        history.reset()
        XCTAssertEqual(try frame(211, 216, 0.14), 216)
        XCTAssertNil(BackgroundHistory(mask: mask, side: n, validX: 0..<9, validY: 0..<9))
    }

    func testAIVideoPreservesAudioAndResetsOnSceneCut() async throws {
        let input = try await VideoFixture.make(in: makeFolder(), sound: true, whiteLetters: true)
        let original = try Data(contentsOf: input)
        var region = RepairRegion(rect: CGRect(x: 38.0 / 160, y: 20.0 / 96,
                                                width: 84.0 / 160, height: 56.0 / 96),
                                  end: 2, white: true)
        region.ink = try await WhiteSampler.extract(url: input, region: region)
        let files = try await encode(.repairVideo, input: input) {
            $0.repairs = [region]
            $0.aiRepair = true
        }
        for t in [0, 29, 30, 31, 59] {
            let result = try await image(files[0], at: Double(t) / 30)
            try checkColor(result, channel: 1, x: 40)
            for x in [27, 52] { try checkColor(result, channel: t < 30 ? 0 : 2, x: x) }
        }
        let duration = try await AVURLAsset(url: files[0]).load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.035)
        try await checkTone(files[0], duration: 2, rate: 1, keepPitch: true)
        XCTAssertEqual(try Data(contentsOf: input), original)
    }
}
