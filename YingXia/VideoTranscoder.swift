import AVFoundation

/// One writer, with independent readers for forward audio and seekable video.
/// Feed both on the same task so back-pressure on one track never blocks the other.
enum VideoTranscoder {
    static func encode(_ plan: VideoPlan, to file: URL, bitRate: Int, livePhoto: VideoLivePhoto?,
                       progress: @escaping ProgressReport) async throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: livePhoto == nil ? .mp4 : .mov)
        // These are local exports. Avoid a second safe-save replacement of the movie at finish.
        writer.shouldOptimizeForNetworkUse = false
        let size = plan.videoComposition.renderSize
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: Int(plan.fps),
                AVVideoMaxKeyFrameIntervalKey: 2 * Int(plan.fps),
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw MediaError("设备不支持此输出规格，请尝试更小的分辨率。")
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.mediaTimeScale = plan.fps * 600
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(video) else { throw MediaError("无法创建视频编码器。") }
        writer.add(video)
        let audio = try plan.audioTrack.map { try AudioStream(plan, track: $0, writer: writer) }
        let metadata = try livePhoto?.configure(writer: writer, video: video)
        let frames = try FrameStream(plan)
        let repair = plan.repairs.isEmpty ? nil : VideoRepair(regions: plan.repairs, ai: plan.aiRepair)
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            if frames.reader.status == .reading { frames.reader.cancelReading() }
            if let audio, audio.reader.status == .reading { audio.reader.cancelReading() }
        }
        try Task.checkCancellation()
        guard writer.startWriting() else { throw writer.error ?? MediaError("无法开始编码。") }
        writer.startSession(atSourceTime: .zero)
        if let audio, !audio.reader.startReading() {
            throw audio.reader.error ?? MediaError("音频解码失败。")
        }
        guard frames.reader.startReading() else {
            throw frames.reader.error ?? MediaError("视频解码失败。")
        }

        var finishedVideo = false
        var finishedAudio = audio == nil
        var finishedMetadata = metadata == nil
        var index: Int64 = 0
        var idleSince: ContinuousClock.Instant?
        while !finishedVideo || !finishedAudio || !finishedMetadata {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? MediaError("写入视频中断。") }
            var didWork = false
            if !finishedMetadata, let metadata, let livePhoto, metadata.assetWriterInput.isReadyForMoreMediaData {
                try livePhoto.appendMarker(to: metadata)
                finishedMetadata = true
                didWork = true
            }
            if !finishedVideo && video.isReadyForMoreMediaData {
                if let image = try frames.next(at: index) {
                    let pts = CMTime(value: index, timescale: plan.fps)
                    if pts < plan.duration {
                        let frame = try repair?.render(image, time: plan.sourceStart + pts.seconds) ?? image
                        guard pixels.append(frame, withPresentationTime: pts) else {
                            throw writer.error ?? MediaError("写入视频帧失败。")
                        }
                        index += 1
                        if index % 4 == 0 { progress(min(1, Double(index) / Double(frames.total))) }
                    }
                } else {
                    guard index > 0, index >= frames.total - 1 else {
                        throw MediaError("选中的片段只解码了 \(index) / \(frames.total) 帧，请重新选择视频。")
                    }
                    video.markAsFinished()
                    finishedVideo = true
                }
                didWork = true
            }
            if !finishedAudio, let audio, audio.input.isReadyForMoreMediaData {
                finishedAudio = try audio.advance(writer: writer)
                didWork = true
            }
            if didWork {
                idleSince = nil
            } else {
                if let since = idleSince {
                    guard since.duration(to: .now) < .seconds(60) else {
                        throw MediaError("视频编码超时，请检查可用空间并降低分辨率。")
                    }
                } else {
                    idleSince = .now
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: plan.duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MediaError("视频导出失败。") }
    }

    private final class AudioStream {
        let reader: AVAssetReader
        let output: AVAssetReaderAudioMixOutput
        let input: AVAssetWriterInput
        private let cutAt: CMTime?

        init(_ plan: VideoPlan, track: AVAssetTrack, writer: AVAssetWriter) throws {
            reader = try AVAssetReader(asset: plan.composition)
            cutAt = plan.rate == 1 ? nil : plan.duration
            if plan.rate == 1 {
                reader.timeRange = CMTimeRange(start: .zero, duration: plan.duration)
            }
            output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
            ])
            output.audioTimePitchAlgorithm = plan.pitch
            output.alwaysCopiesSampleData = false
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 48_000, AVEncoderBitRateKey: VideoBudget.audioBitRate
            ])
            guard reader.canAdd(output), writer.canAdd(input) else {
                throw MediaError("无法转换这条音轨，请尝试静音导出。")
            }
            reader.add(output)
            writer.add(input)
        }

        func advance(writer: AVAssetWriter) throws -> Bool {
            try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else {
                    guard reader.status == .completed else {
                        throw reader.error ?? MediaError("读取音轨失败。")
                    }
                    guard cutAt == nil else { throw MediaError("变速音轨提前结束，请重试。") }
                    input.markAsFinished()
                    return true
                }
                if let cutAt {
                    // Read across the end of the selection to flush the time-pitch
                    // processor. Only publish PCM samples on the movie's timeline.
                    let pts = sample.presentationTimeStamp
                    guard pts.isNumeric, let format = sample.formatDescription,
                          let pcm = CMAudioFormatDescriptionGetStreamBasicDescription(format),
                          pcm.pointee.mSampleRate == 48_000 else {
                        throw MediaError("变速音轨的时间或采样率异常。")
                    }
                    let remaining = (cutAt - pts).convertScale(48_000, method: .roundHalfAwayFromZero).value
                    if remaining <= Int64(sample.numSamples) {
                        if remaining > 0 {
                            var last: CMSampleBuffer?
                            let status = CMSampleBufferCopySampleBufferForRange(
                                allocator: kCFAllocatorDefault, sampleBuffer: sample,
                                sampleRange: CFRange(location: 0, length: Int(remaining)), sampleBufferOut: &last)
                            guard status == noErr, let last, input.append(last) else {
                                throw writer.error ?? MediaError("无法写入音轨的末尾。")
                            }
                        }
                        input.markAsFinished()
                        return true
                    }
                }
                guard input.append(sample) else { throw writer.error ?? MediaError("写入音轨失败。") }
                return false
            }
        }
    }

    /// The compositor produces a constant frame rate. Each reverse window starts on its exact
    /// frame boundary. Read the entire window forward, then pop from the end and move left.
    private final class FrameStream {
        let reader: AVAssetReader
        let output: AVAssetReaderVideoCompositionOutput
        let total: Int64
        private let reverse: Bool
        private let fps: Int32
        private let timing: VideoTiming
        private let rate: Double
        private let sourceDuration: Double
        private var windowStart: Int64
        private var cache: [CVPixelBuffer] = []
        private var started = false

        private struct Picture {
            let buffer: CVPixelBuffer
            let start: Double
            let duration: Double
        }
        private var current: Picture?
        private var following: Picture?
        private var reachedEnd = false

        init(_ plan: VideoPlan) throws {
            fps = plan.fps
            reverse = plan.reverse
            timing = plan.timing
            rate = plan.rate
            sourceDuration = plan.sourceDuration.seconds
            total = plan.timing.total
            windowStart = reverse ? plan.timing.windowStart(endingAt: total) : 0
            reader = try AVAssetReader(asset: plan.composition)
            output = AVAssetReaderVideoCompositionOutput(
                videoTracks: [plan.videoTrack],
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            )
            output.videoComposition = plan.videoComposition
            output.alwaysCopiesSampleData = reverse || rate != 1
            output.supportsRandomAccess = reverse
            reader.timeRange = CMTimeRange(start: CMTime(value: windowStart, timescale: fps), end: plan.sourceDuration)
            guard reader.canAdd(output) else { throw MediaError("无法读取视频画面。") }
            reader.add(output)
        }

        private func readPicture() throws -> Picture? {
            try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else {
                    if reader.status == .failed || reader.status == .cancelled {
                        throw reader.error ?? MediaError("视频解码中断。")
                    }
                    return nil
                }
                guard let image = CMSampleBufferGetImageBuffer(sample) else {
                    throw MediaError("无法读取视频帧。")
                }
                let time = sample.presentationTimeStamp.seconds
                guard time.isFinite else { throw MediaError("视频帧时间无效。") }
                let length = sample.duration.seconds
                return Picture(buffer: image, start: time,
                               duration: length.isFinite && length > 0 ? length : 1 / Double(fps))
            }
        }

        // A scaled composition can deliver one buffer per source frame, even in slow motion.
        // Keep just the two frames bracketing a target timestamp and reuse or skip as needed.
        private func retimed(_ index: Int64) throws -> CVPixelBuffer? {
            guard index < total else { return nil }
            let target = timing.sourceTime(for: index, rate: rate)
            while !reachedEnd {
                try Task.checkCancellation()
                if following == nil { following = try readPicture() }
                guard let candidate = following else {
                    reachedEnd = true
                    break
                }
                if current != nil && candidate.start > target + 1.0 / 60_000 { break }
                current = candidate
                following = nil
            }
            guard let selected = current else { throw MediaError("变速片段没有可用画面。") }
            if reachedEnd && selected.start + selected.duration + 1 / Double(fps) + 0.001 < sourceDuration {
                throw MediaError("源视频在 \(clockString(selected.start)) 提前结束，无法完整变速。")
            }
            return selected.buffer
        }

        func next(at index: Int64) throws -> CVPixelBuffer? {
            if rate != 1 { return try retimed(index) }
            guard reverse else { return try readPicture()?.buffer }
            if let frame = cache.popLast() { return frame }
            if started {
                guard windowStart > 0 else {
                    output.markConfigurationAsFinal()
                    return nil
                }
                let end = CMTime(value: windowStart, timescale: fps)
                windowStart = timing.windowStart(endingAt: windowStart)
                let range = CMTimeRange(start: CMTime(value: windowStart, timescale: fps), end: end)
                output.reset(forReadingTimeRanges: [NSValue(timeRange: range)])
            }
            started = true
            while let frame = try readPicture()?.buffer {
                try Task.checkCancellation()
                guard cache.count < timing.capacity + 1 else { throw MediaError("倒放片段的帧数异常。") }
                cache.append(frame)
            }
            guard let frame = cache.popLast() else { throw MediaError("无法读取倒放片段。") }
            return frame
        }
    }
}
