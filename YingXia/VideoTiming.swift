import Foundation

/// Integer frame indices keep reverse windows contiguous even when the last frame is partial.
struct VideoTiming {
    let fps: Int32
    let total: Int64
    let capacity: Int64
    private let duration: Double

    init(duration: Double, nominal: Double, live: Bool, size: CGSize) throws {
        guard duration.isFinite, duration > 0, duration < 4_000_000_000,
              size.width >= 2, size.width <= 3840, size.height >= 2, size.height <= 3840 else {
            throw MediaError("视频尺寸或时长异常。")
        }
        self.duration = duration
        let sourceFPS = nominal.isFinite && nominal > 0 ? max(1, min(60, nominal.rounded())) : 30
        fps = live ? 30 : Int32(sourceFPS)
        total = max(1, Int64(ceil(duration * Double(fps) - 0.0000001)))
        // NV12 planes with room for row alignment. Limit pending reverse frames to about 64 MiB.
        let bytesPerFrame = (Int64(size.width) + 256) * (Int64(size.height) + 32) * 2
        capacity = max(1, min(48, 64 * 1_024 * 1_024 / bytesPerFrame))
    }

    func windowStart(endingAt end: Int64) -> Int64 {
        max(0, end - capacity)
    }

    // Always derive the source timestamp from the output index, never from the
    // previous frame. A fractional playback rate must not accumulate drift.
    func sourceTime(for index: Int64, rate: Double) -> Double {
        Double(index) * rate / Double(fps)
    }

    func coverFrame(relative seconds: Double) -> Int64 {
        // The marker lasts one complete frame and must end inside the MOV.
        let last = max(0, floor(duration * Double(fps) + 0.0000001) - 1)
        guard seconds.isFinite else { return 0 }
        return Int64(max(0, min(last, (seconds * Double(fps)).rounded())))
    }
}

struct VideoBudget {
    static let minimumBitRate = 64_000
    static let audioBitRate = 128_000
    let bitRate: Int
    let byteLimit: Int?

    init(size: CGSize, fps: Int32, duration: Double, sound: Bool,
         targetMB: Double?, originalVideoRate: Double) throws {
        let samples = Double(size.width * size.height) * Double(fps)
        guard samples.isFinite, samples > 0, duration.isFinite, duration > 0 else {
            throw MediaError("无法计算视频码率。")
        }
        guard let targetMB else {
            bitRate = Int(min(55_000_000, max(260_000, samples * 0.155)))
            byteLimit = nil
            return
        }
        guard targetMB.isFinite, (0...1_000_000).contains(targetMB) else {
            throw MediaError("请检查目标文件大小。")
        }
        let minimum = Double(Self.minimumBitRate)
        let maximum = originalVideoRate.isFinite && originalVideoRate > 0
            ? min(55_000_000, max(minimum, originalVideoRate * (targetMB == 0 ? 0.72 : 0.9)))
            : 55_000_000
        if targetMB == 0 {
            bitRate = Int(min(maximum, max(260_000, samples * 0.055)))
            byteLimit = nil
        } else {
            let bytes = Int(targetMB * 1_000_000)
            let audio = sound ? Double(Self.audioBitRate) : 0.0
            // Leave space for the MP4 container and for bit-rate variations.
            let available = (Double(bytes) * 0.95 - 4096) * 8 / duration - audio
            guard available >= minimum else {
                throw MediaError("目标体积过小，请提高目标大小、缩短片段或关闭声音。")
            }
            bitRate = Int(min(available, maximum, max(260_000, samples * 0.18)))
            byteLimit = bytes
        }
    }

    /// H.264's average bit rate is a hint. Measure the actual container and retry once.
    func retryRate(bytes: Int, attempt: Int) throws -> Int? {
        guard let limit = byteLimit else { return nil }
        guard bytes > 0 else { throw MediaError("压缩视频写入失败。") }
        guard bytes > limit else { return nil }
        guard attempt == 0, bitRate > Self.minimumBitRate else {
            throw MediaError("压缩后仍超过指定体积，请调低分辨率或放宽目标大小。")
        }
        return max(Self.minimumBitRate, Int(Double(bitRate) * 0.8 * Double(limit) / Double(bytes)))
    }
}
