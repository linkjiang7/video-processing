import AVFoundation
import Foundation

enum AudioEngine {
    static func run(_ job: Job, progress: @escaping ProgressReport) async throws -> [URL] {
        let result = try await render(job, reverse: false, progress: progress)
        return [result]
    }

    static func reversedWAV(_ job: Job, progress: @escaping ProgressReport) async throws -> URL {
        try await render(job, reverse: true, progress: progress)
    }

    /// Private input for the video retimer. A short silent post-roll lets the
    /// pitch shifter finish processing the selected samples on older systems.
    static func speedSource(_ job: Job, progress: @escaping ProgressReport) async throws -> URL {
        try await render(job, reverse: false, postroll: true, progress: progress)
    }

    private static func render(_ job: Job, reverse: Bool, postroll: Bool = false,
                               progress: ProgressReport) async throws -> URL {
        try Task.checkCancellation()
        let options = job.options
        let ext = postroll ? "caf" : (reverse ? "wav" : options.audioFormat.lowercased())
        guard ["m4a", "wav", "caf", "aiff"].contains(ext) else { throw MediaError("不支持该音频输出格式") }
        guard let source = job.inputs.first else { throw MediaError("请先选择文件") }
        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaError("文件没有可用的音轨")
        }
        let duration = try await asset.load(.duration).seconds
        let descriptions = try await track.load(.formatDescriptions)
        guard let description = descriptions.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              stream.mChannelsPerFrame > 0 else { throw MediaError("无法读取音轨格式") }

        let clip = try Clip(options: options, duration: duration, stream: stream,
                            ext: ext, fade: job.tool == .trim && !reverse)
        let extraFrames = postroll ? clip.rate / 2 : 0
        let destination = job.output(ext)
        let temporary = job.folder.appendingPathComponent(UUID().uuidString + "." + ext)
        let scratch = job.folder.appendingPathComponent(UUID().uuidString + ".pcm")
        defer {
            try? FileManager.default.removeItem(at: scratch)
            try? FileManager.default.removeItem(at: temporary)
        }

        try Task.checkCancellation()
        // 先按原时间轴解码。倒放时只在磁盘存一份中间音轨，内存占用与时长无关。
        let reader = try AVAssetReader(asset: asset)
        try autoreleasepool {
            let output = try clip.writer(url: temporary, kbps: options.kbps)
            defer { if #available(iOS 18, *) { output.close() } }
            if reverse {
                try Data().write(to: scratch, options: .withoutOverwriting)
                let pcm = try FileHandle(forUpdating: scratch)
                defer { try? pcm.close() }
                try clip.decode(reader: reader, track: track, output: output, scratch: pcm) {
                    progress(0.65 * $0)
                }
                try clip.reverse(from: pcm, to: output) { progress(0.65 + 0.34 * $0) }
            } else {
                try clip.decode(reader: reader, track: track, output: output, scratch: nil) {
                    progress(0.99 * $0)
                }
                if extraFrames > 0 {
                    try clip.writeSilence(extraFrames, to: output)
                }
            }
        }
        try Task.checkCancellation()
        try autoreleasepool {
            let result = try AVAudioFile(forReading: temporary)
            let tolerance = ext == "m4a" ? 4096 : 0
            guard result.length > 0, abs(Int(result.length) - clip.count - extraFrames) <= tolerance else {
                throw MediaError("音频写入不完整，请检查可用空间")
            }
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
        progress(1)
        return destination
    }

    private struct Clip {
        let rate: Int
        let channels: Int
        let start: Int
        let count: Int
        let fadeFrames: Int
        let blockSize: AVAudioFrameCount = 8192
        var bytesPerFrame: Int { channels * MemoryLayout<Float>.size }

        init(options: Settings, duration: Double, stream: AudioStreamBasicDescription,
             ext: String, fade: Bool) throws {
            guard duration.isFinite, duration > 0, options.start.isFinite, options.end.isFinite,
                  options.start >= 0, options.start < min(options.end, duration),
                  options.fade.isFinite else { throw MediaError("请选择有效的音频时间范围") }

            // 保留常见源采样率。AAC 对非常规采样率使用 44.1 kHz。
            let sourceRate = stream.mSampleRate
            if sourceRate == 48000 || (ext != "m4a" && (8000...192000).contains(sourceRate)) {
                rate = Int(sourceRate.rounded())
            } else {
                rate = 44100
            }
            channels = min(2, Int(stream.mChannelsPerFrame))
            let hz = Double(rate)
            let endFrame = (min(options.end, duration) * hz).rounded()
            guard endFrame < Double(Int.max / 8) else { throw MediaError("音频时长异常") }
            start = Int((options.start * hz).rounded())
            count = Int(endFrame) - start
            guard count > 0 else { throw MediaError("所选的音频片段太短") }
            if (ext == "wav" || ext == "aiff") && count * channels * 2 > Int(UInt32.max) - 4096 {
                throw MediaError("该片段超过 4 GB，请缩短时间范围或切换为 CAF")
            }
            let seconds = min(max(0, options.fade), Double(count / 2) / hz)
            fadeFrames = fade ? Int((seconds * hz).rounded()) : 0
        }

        func writer(url: URL, kbps: Int) throws -> AVAudioFile {
            let ext = url.pathExtension
            var settings: [String: Any] = [AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: channels]
            if ext == "m4a" {
                settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
                settings[AVEncoderBitRateKey] = min(max(64, kbps), channels * 128) * 1000
            } else {
                settings[AVFormatIDKey] = kAudioFormatLinearPCM
                settings[AVLinearPCMBitDepthKey] = ext == "caf" ? 32 : 16
                settings[AVLinearPCMIsFloatKey] = ext == "caf"
                settings[AVLinearPCMIsBigEndianKey] = ext == "aiff"
                settings[AVLinearPCMIsNonInterleaved] = false
            }
            return try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: true)
        }

        func decode(reader: AVAssetReader, track: AVAssetTrack, output: AVAudioFile,
                    scratch: FileHandle?, progress: (Double) -> Void) throws {
            let timescale = CMTimeScale(rate)
            reader.timeRange = CMTimeRange(start: CMTime(value: Int64(start), timescale: timescale),
                                           duration: CMTime(value: Int64(count), timescale: timescale))
            let source = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(rate),
                AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            source.alwaysCopiesSampleData = false
            guard reader.canAdd(source) else { throw MediaError("无法解码这条音轨") }
            reader.add(source)
            guard reader.startReading() else { throw reader.error ?? MediaError("音轨读取失败") }
            defer { if reader.status == .reading { reader.cancelReading() } }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: blockSize),
                  buffer.stride == channels, let samples = buffer.floatChannelData?.pointee else {
                throw MediaError("无法分配音频缓冲区")
            }

            var cursor = 0
            var hasAudio = false
            var reported = 0.0
            // 同步保留空白区间，音轨相对视频的起始偏移也会随倒放改变。
            func write(until end: Int, sample: CMSampleBuffer? = nil, origin: Int = 0) throws {
                while cursor < end {
                    try Task.checkCancellation()
                    let n = min(end - cursor, Int(blockSize))
                    buffer.frameLength = AVAudioFrameCount(n)
                    if let sample {
                        let offset = cursor - origin
                        try sample.copyPCMData(fromRange: offset..<(offset + n), into: buffer.mutableAudioBufferList)
                        fade(samples, startIndex: cursor, frames: n)
                        hasAudio = true
                    } else {
                        samples.update(repeating: 0, count: n * channels)
                    }
                    if let scratch {
                        // 只保存交错的 Float32 样本，按帧号即可定位到每一块的第一个字节。
                        try scratch.write(contentsOf: Data(bytes: samples, count: n * bytesPerFrame))
                    } else {
                        try output.write(from: buffer)
                    }
                    cursor += n
                    let fraction = Double(cursor) / Double(count)
                    if fraction - reported >= 0.005 {
                        reported = fraction
                        progress(fraction)
                    }
                }
            }

            func consume(_ sample: CMSampleBuffer) throws {
                guard sample.numSamples > 0, sample.dataBuffer != nil else { return }
                guard let format = sample.formatDescription,
                      let pcm = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                      sample.numSamples <= Int(Int32.max),
                      pcm.mSampleRate == Double(rate), pcm.mChannelsPerFrame == UInt32(channels),
                      pcm.mBytesPerFrame == UInt32(bytesPerFrame),
                      pcm.mFormatFlags & kAudioFormatFlagIsFloat != 0 else {
                    throw MediaError("设备不支持将此音轨转换为所选格式")
                }
                let pts = sample.presentationTimeStamp
                guard pts.isNumeric else { throw MediaError("音频时间戳异常") }
                let frame = pts.convertScale(timescale, method: .roundHalfAwayFromZero).value
                guard frame < Int64(start + count), frame > Int64(start) - Int64(sample.numSamples) else { return }
                let origin = Int(frame) - start
                try write(until: origin)
                try write(until: min(count, origin + sample.numSamples), sample: sample, origin: origin)
            }
            while let sample = source.copyNextSampleBuffer() {
                try Task.checkCancellation()
                try autoreleasepool { try consume(sample) }
            }
            try Task.checkCancellation()
            guard reader.status == .completed else { throw reader.error ?? MediaError("音频未能完整解码") }
            guard hasAudio || scratch != nil else { throw MediaError("所选时间内没有可提取的声音") }
            try write(until: count)
        }

        func writeSilence(_ frames: Int, to file: AVAudioFile) throws {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: blockSize),
                  buffer.stride == channels, let samples = buffer.floatChannelData?.pointee else {
                throw MediaError("无法分配音频缓冲区")
            }
            samples.update(repeating: 0, count: Int(blockSize) * channels)
            var remaining = frames
            while remaining > 0 {
                try Task.checkCancellation()
                let n = min(remaining, Int(blockSize))
                buffer.frameLength = AVAudioFrameCount(n)
                try file.write(from: buffer)
                remaining -= n
            }
        }

        func fade(_ samples: UnsafeMutablePointer<Float>, startIndex: Int, frames: Int) {
            guard fadeFrames > 0, startIndex < fadeFrames || startIndex + frames > count - fadeFrames else { return }
            for i in 0..<frames {
                let t = startIndex + i
                let distance = min(t, count - 1 - t)
                if distance >= fadeFrames { continue }
                let gain = Float(distance) / Float(fadeFrames)
                for ch in 0..<channels { samples[i * channels + ch] *= gain }
            }
        }

        // 交换完整采样帧，保持左右声道顺序。
        func reverseFrames(_ samples: UnsafeMutablePointer<Float>, frames: Int) {
            for frame in 0..<(frames / 2) {
                for ch in 0..<channels {
                    let a = frame * channels + ch
                    let b = (frames - frame - 1) * channels + ch
                    let old = samples[a]
                    samples[a] = samples[b]
                    samples[b] = old
                }
            }
        }

        func reverse(from input: FileHandle, to output: AVAudioFile, progress: (Double) -> Void) throws {
            guard try input.seekToEnd() == UInt64(count * bytesPerFrame),
                  let block = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: blockSize),
                  block.stride == channels, let samples = block.floatChannelData?.pointee else {
                throw MediaError("音频中间文件不完整")
            }
            var remaining = count
            var reported = 0.0
            while remaining > 0 {
                try Task.checkCancellation()
                let n = min(remaining, Int(blockSize))
                remaining -= n
                block.frameLength = AVAudioFrameCount(n)
                try input.seek(toOffset: UInt64(remaining * bytesPerFrame))
                // 即使单次读取只返回部分字节，仍需补齐整块再反转，避免截断尾帧。
                let target = UnsafeMutableRawBufferPointer(start: samples, count: n * bytesPerFrame)
                var filled = 0
                while filled < target.count {
                    try Task.checkCancellation()
                    guard let data = try input.read(upToCount: target.count - filled), !data.isEmpty else {
                        throw MediaError("倒放音频中间文件意外结束")
                    }
                    filled += data.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: target[filled...]))
                }
                reverseFrames(samples, frames: n)
                try output.write(from: block)
                let fraction = 1 - Double(remaining) / Double(count)
                if fraction - reported >= 0.005 {
                    reported = fraction
                    progress(fraction)
                }
            }
        }
    }
}
