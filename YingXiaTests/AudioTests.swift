import AVFoundation
import XCTest
@testable import YingXia

final class AudioTests: XCTestCase {
    private func makeFolder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    // 两秒立体声。两条坡度不同、符号相反的波形可检出裁剪偏移和倒放时左右声道错位。
    private func makeAudio(in folder: URL, channels: Int = 2) throws -> URL {
        let url = folder.appendingPathComponent("输入 样本.wav")
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        let data = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96000))
        data.frameLength = 96000
        let samples = try XCTUnwrap(data.floatChannelData)
        for frame in 0..<96000 {
            samples[0][frame] = 0.10 + Float(frame % 4001) / 8000
            if channels == 2 { samples[1][frame] = -0.25 - Float(frame % 7001) / 18000 }
        }
        try file.write(from: data)
        if #available(iOS 18, *) { file.close() }
        return url
    }

    private func decode(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        var result = Array(repeating: [Float](), count: Int(file.processingFormat.channelCount))
        while file.framePosition < file.length {
            let requested = AVAudioFrameCount(min(4096, file.length - file.framePosition))
            try file.read(into: buffer, frameCount: requested)
            guard buffer.frameLength > 0 else { break }
            let data = try XCTUnwrap(buffer.floatChannelData)
            for channel in result.indices {
                result[channel].append(contentsOf: UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength)))
            }
        }
        return result
    }

    func testConversionProducesReadableAudioInAllFormats() async throws {
        let folder = try makeFolder()
        let input = try makeAudio(in: folder)
        let original = try Data(contentsOf: input)
        for ext in ["wav", "caf", "aiff", "m4a"] {
            var options = Settings(tool: .audio, duration: 2)
            options.audioFormat = ext
            options.kbps = 192
            let job = Job(tool: .audio, inputs: [input], folder: folder, options: options)
            let result = try await AudioEngine.run(job) { _ in }
            XCTAssertEqual(result, [job.output(ext)])
            let url = try XCTUnwrap(result.first)
            let audio = try AVAudioFile(forReading: url)
            XCTAssertEqual(audio.fileFormat.channelCount, 2)
            XCTAssertEqual(audio.fileFormat.sampleRate, 48000)
            XCTAssertEqual(audio.fileFormat.streamDescription.pointee.mFormatID,
                           ext == "m4a" ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM)
            let data = try decode(url)
            let left = try XCTUnwrap(data.first)
            XCTAssertEqual(Double(left.count) / 48000, 2, accuracy: ext == "m4a" ? 0.09 : 0.0001)
            XCTAssertGreaterThan(left.map { abs($0) }.max() ?? 0, 0.05)
        }
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testTrimUsesExactSourceFramesWithFades() async throws {
        let folder = try makeFolder()
        let input = try makeAudio(in: folder)
        var options = Settings()
        options.audioFormat = "wav"
        options.start = 0.259
        options.end = 1.781
        options.fade = 0.2
        let job = Job(tool: .trim, inputs: [input], folder: folder, options: options)
        let result = try await AudioEngine.run(job) { _ in }
        let output = try decode(XCTUnwrap(result.first))
        let original = try decode(input)
        let count = 73056
        for ch in 0..<2 {
            let track = try XCTUnwrap(output.dropFirst(ch).first)
            guard track.count == count else { return XCTFail("裁剪后的帧数为 \(track.count)") }
            for i in [0, 4800, 9600, 16000, count - 9601, count - 4801, count - 1] {
                let gain = min(1, Float(min(i, count - i - 1)) / 9600)
                XCTAssertEqual(track[i], original[ch][12432 + i] * gain, accuracy: 0.0002)
            }
        }
    }

    func testReverseRetainsChannelOrderAcrossUnevenBlocks() async throws {
        let folder = try makeFolder()
        let input = try makeAudio(in: folder)
        var options = Settings()
        options.start = 0.1
        options.end = 1.9
        let job = Job(tool: .reverse, inputs: [input], folder: folder, options: options)
        let result = try await AudioEngine.reversedWAV(job) { _ in }
        let reversed = try decode(result)
        let original = try decode(input)
        XCTAssertEqual(result.pathExtension, "wav")
        for ch in 0..<2 {
            let track = try XCTUnwrap(reversed.dropFirst(ch).first)
            guard track.count == 86400 else { return XCTFail("倒放后的帧数为 \(track.count)") }
            if let i = track.indices.first(where: { abs(track[$0] - original[ch][91199 - $0]) > 0.0002 }) {
                XCTFail("声道 \(ch) 的第 \(i) 帧倒序错误")
            }
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(Set(files), Set([input.lastPathComponent, result.lastPathComponent]))
    }

    func testSpeedSourceKeepsSelectedSamplesAndIsolatesPostroll() async throws {
        for channels in [1, 2] {
            let folder = try makeFolder()
            let input = try makeAudio(in: folder, channels: channels)
            var options = Settings(tool: .speed, duration: 2)
            options.start = 0.25
            options.end = 1.25
            let job = Job(tool: .speed, inputs: [input], folder: folder, options: options)
            let staged = try await AudioEngine.speedSource(job) { _ in }
            let original = try decode(input)
            let result = try decode(staged)
            let metadata = try AVAudioFile(forReading: staged)
            let hz = metadata.fileFormat.sampleRate
            let description = "channels=\(channels) rate=\(hz) source=\(original.map { $0.count }) stored=\(metadata.length) read=\(result.map { $0.count })"
            print("Speed staging", description)
            XCTAssertEqual(hz, 48_000, description)
            XCTAssertEqual(metadata.length, 72_000, description)
            XCTAssertEqual(result.count, channels)
            for (channel, data) in result.enumerated() {
                guard data.count == 72_000, channel < original.count, original[channel].count == 96_000 else {
                    XCTFail("变速音轨的片段或内部缓冲区长度不正确 \(description)")
                    continue
                }
                for i in [0, 8191, 8192, 47_999] {
                    XCTAssertEqual(data[i], original[channel][12_000 + i], accuracy: 0.0002)
                }
                XCTAssertTrue(data[48_000...].allSatisfy { $0 == 0 })
            }
        }
    }

    func testReverseMonoAtBlockBoundaries() async throws {
        for frames in [8191, 8192, 8193] {
            let folder = try makeFolder()
            let input = try makeAudio(in: folder, channels: 1)
            var options = Settings()
            options.end = Double(frames) / 48000
            let job = Job(tool: .reverse, inputs: [input], folder: folder, options: options)
            let url = try await AudioEngine.reversedWAV(job) { _ in }
            let output = try decode(url)
            XCTAssertEqual(output.count, 1)
            let reversed = try XCTUnwrap(output.first)
            let source = try XCTUnwrap(decode(input).first)
            guard reversed.count == frames else { return XCTFail("单声道片段长度错误") }
            for i in [0, 1, frames / 2, frames - 2, frames - 1] {
                XCTAssertEqual(reversed[i], source[frames - 1 - i], accuracy: 0.0002)
            }
        }
    }

    func testExtractVideoAudioAndRejectSilentVideo() async throws {
        for sound in [true, false] {
            let folder = try makeFolder()
            let input = try await VideoFixture.make(in: folder, sound: sound)
            var options = Settings()
            options.audioFormat = "wav"
            options.start = 0.25
            options.end = 1.75
            let job = Job(tool: .extract, inputs: [input], folder: folder, options: options)
            do {
                let result = try await AudioEngine.run(job) { _ in }
                XCTAssertTrue(sound)
                let left = try XCTUnwrap(decode(XCTUnwrap(result.first)).first)
                XCTAssertEqual(left.count, 72000)
                XCTAssertGreaterThan(left.map { abs($0) }.max() ?? 0, 0.005)
            } catch is MediaError where !sound {
                XCTAssertFalse(FileManager.default.fileExists(atPath: job.output("wav").path))
            }
        }
    }

    func testFailureAndMidwayCancellationRemovePartialFiles() async throws {
        let folder = try makeFolder()
        let input = try makeAudio(in: folder)
        var options = Settings()
        options.start = 1
        options.end = 0.5
        let invalid = Job(tool: .trim, inputs: [input], folder: folder, options: options)
        do {
            _ = try await AudioEngine.run(invalid) { _ in }
            XCTFail("应拒绝起止时间无效的片段")
        } catch is MediaError { }
        options.end = 2
        let job = Job(tool: .reverse, inputs: [input], folder: folder, options: options)
        for threshold in [0.1, 0.75] {
            let task = Task.detached {
                try await AudioEngine.reversedWAV(job) { fraction in
                    if fraction > threshold { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do {
                _ = try await task.value
                XCTFail("取消后仍返回结果")
            } catch is CancellationError { }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
        }
    }
}
