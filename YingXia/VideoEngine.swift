import AVFoundation
import Foundation

enum VideoEngine {
    static func run(_ job: Job, progress: @escaping ProgressReport) async throws -> [URL] {
        try Task.checkCancellation()
        guard let url = job.inputs.first, job.inputs.count == 1 else {
            throw MediaError("请选择一个视频。")
        }
        let options = job.options
        guard options.start.isFinite, options.end.isFinite, options.start >= 0,
              options.start < options.end, options.end < 1_000_000_000 else {
            throw MediaError("请检查视频的开始和结束时间。")
        }

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError("文件里没有可以处理的视频轨道。")
        }
        if job.tool == .repairVideo {
            try RepairRegion.validate(options.repairs, duration: options.end)
        }
        let request = CMTimeRange(
            start: CMTime(seconds: options.start, preferredTimescale: 60_000),
            end: CMTime(seconds: options.end, preferredTimescale: 60_000)
        )
        let clip = request.intersection(try await source.load(.timeRange))
        guard clip.duration.isNumeric, clip.duration.seconds >= 0.04 else {
            throw MediaError("这段时间里没有足够的画面，请延长片段。")
        }
        let live = job.tool == .live
        if live && (!options.cover.isFinite || !(0.499...3.001).contains(clip.duration.seconds)) {
            throw MediaError("请设置封面并选取 0.5 至 3 秒的片段。")
        }

        let manager = FileManager.default
        let ext = live ? "mov" : "mp4"
        let outputs = live ? [job.output("jpg"), job.output(ext)] : [job.output(ext)]
        guard outputs.allSatisfy({ !manager.fileExists(atPath: $0.path) }) else {
            throw MediaError("输出文件已存在，请更换保存位置。")
        }
        // AVAssetWriter can leave .sb-* siblings on cancellation. Keep every intermediate
        // resource inside this job's private directory and only publish completed files.
        let staging = job.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let movie = staging.appendingPathComponent("render." + ext)
        let jpeg = staging.appendingPathComponent("render.jpg")
        var audio: AVAssetTrack?
        // Retain the temporary asset while the composition is reading its track.
        var stagedAudio: AVURLAsset?
        if !options.mute, let original = try await asset.loadTracks(withMediaType: .audio).first {
            if job.tool == .reverse {
                let audioJob = Job(tool: job.tool, inputs: job.inputs, folder: staging, options: options)
                let file = try await AudioEngine.reversedWAV(audioJob) { progress(0.14 * $0) }
                let reversed = AVURLAsset(url: file)
                stagedAudio = reversed
                audio = try await reversed.loadTracks(withMediaType: .audio).first
                guard audio != nil else { throw MediaError("无法读取倒放音轨。") }
            } else if job.tool == .speed && options.rate != 1 {
                // Decode the exact selected interval before scaling. Stretching an AAC
                // track directly can also stretch its priming offset and trim the tail.
                let overlap = clip.intersection(try await original.load(.timeRange))
                if overlap.duration.isNumeric && overlap.duration > .zero {
                    var cut = options
                    cut.start = clip.start.seconds
                    cut.end = clip.end.seconds
                    let audioJob = Job(tool: .speed, inputs: job.inputs, folder: staging, options: cut)
                    let file = try await AudioEngine.speedSource(audioJob) { progress(0.14 * $0) }
                    let decoded = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                    stagedAudio = decoded
                    audio = try await decoded.loadTracks(withMediaType: .audio).first
                    guard audio != nil else { throw MediaError("无法读取变速音轨。") }
                }
            } else {
                audio = original
            }
        }
        defer { withExtendedLifetime((asset, stagedAudio)) {} }

        let plan = try await VideoPlan(job: job, source: source, audio: audio, clip: clip)
        let initial = stagedAudio == nil ? 0.02 : 0.15
        progress(initial)
        let pair = live ? VideoLivePhoto(cover: options.cover - clip.start.seconds, timing: plan.timing) : nil
        var bitRate = plan.budget.bitRate
        for attempt in 0...1 {
            try Task.checkCancellation()
            let low = attempt == 0 ? initial : 0.8
            let high = attempt == 0 && plan.budget.byteLimit != nil ? 0.8 : (live ? 0.9 : 0.98)
            try await VideoTranscoder.encode(plan, to: movie, bitRate: bitRate, livePhoto: pair) {
                progress(low + (high - low) * $0)
            }
            try Task.checkCancellation()
            let bytes = try movie.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard bytes > 0 else { throw MediaError("视频写入失败。") }
            guard let reduced = try plan.budget.retryRate(bytes: bytes, attempt: attempt) else { break }
            bitRate = reduced
            try manager.removeItem(at: movie)
        }

        if let pair {
            try await pair.writeCover(from: movie, to: jpeg)
        }
        // A second file can fail to move, e.g. if another export claimed its name.
        // Roll back only the files this job actually created.
        var published: [URL] = []
        do {
            for (source, destination) in zip(live ? [jpeg, movie] : [movie], outputs) {
                try Task.checkCancellation()
                try manager.moveItem(at: source, to: destination)
                published.append(destination)
            }
            try Task.checkCancellation()
        } catch {
            for file in published { try? manager.removeItem(at: file) }
            throw error
        }
        progress(1)
        return outputs
    }
}

struct VideoPlan {
    let composition: AVMutableComposition
    let videoTrack: AVMutableCompositionTrack
    let audioTrack: AVMutableCompositionTrack?
    let videoComposition: AVMutableVideoComposition
    let sourceDuration: CMTime
    let rate: Double
    let duration: CMTime
    let timing: VideoTiming
    var fps: Int32 { timing.fps }
    let reverse: Bool
    let pitch: AVAudioTimePitchAlgorithm
    let budget: VideoBudget
    let repairs: [RepairRegion]
    let aiRepair: Bool
    let sourceStart: Double

    init(job: Job, source: AVAssetTrack, audio: AVAssetTrack?, clip: CMTimeRange) async throws {
        let options = job.options
        let rate = job.tool == .speed ? options.rate : 1.0
        guard rate.isFinite, (0.25...4).contains(rate) else {
            throw MediaError("请选择 0.25 到 4 倍的速度。")
        }
        let renderTime = CMTime(seconds: clip.duration.seconds / rate, preferredTimescale: 60_000)
        let timeline = AVMutableComposition()
        guard let video = timeline.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw MediaError("无法创建视频轨道。") }
        try video.insertTimeRange(clip, of: source, at: .zero)

        var sound: AVMutableCompositionTrack?
        if let audio {
            let available = try await audio.load(.timeRange)
            // The reversed WAV covers the entire selection, including gaps in the original audio.
            let selection: CMTimeRange
            if job.tool == .reverse {
                selection = CMTimeRange(start: CMTime(seconds: options.end, preferredTimescale: 60_000) - clip.end,
                                        duration: clip.duration)
            } else if rate != 1 {
                // The CAF starts at the trim point. Include its post-roll here;
                // AudioStream cuts the mixed PCM at the exact output duration.
                selection = available
            } else {
                selection = clip
            }
            let range = selection.intersection(available)
            if range.duration.isNumeric && range.duration > .zero {
                guard let track = timeline.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { throw MediaError("无法创建音频轨道。") }
                let offset = range.start - selection.start
                try track.insertTimeRange(range, of: audio, at: offset)
                if rate != 1 {
                    // Keep any leading silence in sync. AVAssetReaderAudioMixOutput renders
                    // the scaled track with the selected pitch algorithm.
                    let audioEnd = offset + range.duration
                    let scaled = CMTime(seconds: audioEnd.seconds / rate, preferredTimescale: 60_000)
                    track.scaleTimeRange(CMTimeRange(start: .zero, duration: audioEnd), toDuration: scaled)
                }
                sound = track
            }
        }

        let size = try await source.load(.naturalSize)
        let orientation = try await source.load(.preferredTransform)
        let layout = try Self.layout(size: size, orientation: orientation, options: options, rotate: job.tool == .rotate)

        let nominal = try await source.load(.nominalFrameRate)
        let timing = try VideoTiming(duration: renderTime.seconds, nominal: Double(nominal),
                                     live: job.tool == .live, size: layout.size)
        let frequency = timing.fps
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layer.setTransform(layout.transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        // Read the original picture timeline. Resample at output ticks in FrameStream.
        instruction.timeRange = CMTimeRange(start: .zero, duration: clip.duration)
        instruction.layerInstructions = [layer]
        let renderer = AVMutableVideoComposition()
        renderer.instructions = [instruction]
        renderer.frameDuration = CMTime(value: 1, timescale: frequency)
        renderer.renderSize = layout.size
        // Request an explicit Rec. 709 SDR render for HDR phone footage.
        renderer.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        renderer.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        renderer.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        self.composition = timeline
        self.videoTrack = video
        self.audioTrack = sound
        self.videoComposition = renderer
        self.sourceDuration = clip.duration
        self.rate = rate
        self.duration = renderTime
        self.timing = timing
        self.reverse = job.tool == .reverse
        self.repairs = job.tool == .repairVideo ? options.repairs : []
        self.aiRepair = job.tool == .repairVideo && options.aiRepair
        self.sourceStart = clip.start.seconds
        self.pitch = job.tool == .speed && !options.keepPitch ? .varispeed : .spectral

        let inputRate = (try? await source.load(.estimatedDataRate)) ?? 0
        self.budget = try VideoBudget(size: layout.size, fps: frequency, duration: renderTime.seconds,
                                      sound: sound != nil, targetMB: job.tool == .videozip ? options.targetMB : nil,
                                      originalVideoRate: Double(inputRate))
    }

    /// Apply the source orientation first, mirror in display coordinates, then rotate clockwise.
    static func layout(size: CGSize, orientation: CGAffineTransform, options: Settings, rotate: Bool)
        throws -> (size: CGSize, transform: CGAffineTransform) {
        var transform = orientation
        if rotate {
            guard [0, 90, 180, 270].contains(options.rotation) else { throw MediaError("旋转角度不正确。") }
            transform = transform.concatenating(CGAffineTransform(
                scaleX: options.mirrorX ? -1 : 1, y: options.mirrorY ? -1 : 1
            )).concatenating(CGAffineTransform(rotationAngle: CGFloat(options.rotation) * .pi / 180))
        }
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        guard bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width >= 2, bounds.height >= 2 else {
            throw MediaError("视频的画面尺寸无效。")
        }
        let limit = min(3840, options.videoEdge > 0 ? options.videoEdge : 3840)
        let ratio = min(1, CGFloat(limit) / max(bounds.width, bounds.height),
                        sqrt(8_294_400 / (bounds.width * bounds.height)))
        let width = 2 * (bounds.width * ratio / 2).rounded()
        let height = 2 * (bounds.height * ratio / 2).rounded()
        guard width >= 2 && height >= 2 else { throw MediaError("输出分辨率太低。") }
        transform = transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: width / bounds.width, y: height / bounds.height))
        return (CGSize(width: width, height: height), transform)
    }
}
