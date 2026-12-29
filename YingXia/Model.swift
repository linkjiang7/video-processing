import Foundation

typealias ProgressReport = @Sendable (Double) -> Void

struct MediaError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Category: String, CaseIterable, Identifiable {
    case all = "全部", image = "图片", video = "视频", audio = "音频"
    var id: Self { self }
}

enum Tool: String, CaseIterable, Identifiable, Sendable {
    case live = "视频转实况"
    case convert = "图片格式转换"
    case shrink = "图片压缩"
    case privacy = "清除 EXIF"
    case repairImage = "图片去水印"
    case wallpaper = "拍立得壁纸"
    case watermark = "图片加水印"
    case stitch = "长图拼接"
    case repairVideo = "视频去水印"
    case reverse = "视频倒放"
    case gif = "视频转 GIF"
    case extract = "提取音频"
    case rotate = "镜像与旋转"
    case speed = "视频变速"
    case videozip = "视频压缩"
    case audio = "音频格式转换"
    case trim = "音频裁剪"

    var id: Self { self }
    var isDesign: Bool { self == .wallpaper || self == .watermark }
    var repairs: Bool { self == .repairImage || self == .repairVideo }
    var category: Category {
        switch self {
        case .convert, .shrink, .privacy, .stitch, .repairImage, .wallpaper, .watermark: return .image
        case .audio, .trim: return .audio
        default: return .video
        }
    }
    var symbol: String {
        switch self {
        case .live: return "livephoto"
        case .convert: return "photo.artframe"
        case .shrink: return "arrow.down.right.and.arrow.up.left"
        case .privacy: return "lock.shield"
        case .wallpaper: return "photo.on.rectangle.angled"
        case .watermark: return "character.textbox"
        case .repairImage: return "eraser"
        case .repairVideo: return "wand.and.stars"
        case .stitch: return "rectangle.split.3x1"
        case .reverse: return "backward.end"
        case .gif: return "photo.stack"
        case .extract: return "waveform.badge.plus"
        case .rotate: return "rotate.right"
        case .speed: return "speedometer"
        case .videozip: return "arrow.down.forward.and.arrow.up.backward"
        case .audio: return "waveform"
        case .trim: return "scissors"
        }
    }
    var hint: String {
        switch self {
        case .live: return "选片段和封面，存入相册"
        case .convert: return "JPG、PNG、HEIC、TIFF"
        case .shrink: return "按 KB 或画质导出"
        case .privacy: return "移除定位与拍摄信息"
        case .wallpaper: return "1 至 4 张照片，定制锁屏壁纸"
        case .watermark: return "文字签名、平铺与透明度"
        case .repairImage: return "AI 自然修补、画笔与白字提取"
        case .repairVideo: return "AI 自然修补、白字与分段换位"
        case .stitch: return "横向或竖向排列"
        case .reverse: return "倒序播放画面和声音"
        case .gif: return "截取片段，生成动图"
        case .extract: return "单独保存视频声音"
        case .rotate: return "翻转画面，调整方向"
        case .speed: return "慢放或加速"
        case .videozip: return "调整分辨率与体积"
        case .audio: return "M4A、WAV、CAF、AIFF"
        case .trim: return "剪取片段，淡入淡出"
        }
    }
    var producesAudio: Bool { category == .audio || self == .extract }
    func matches(_ term: String, in filter: Category) -> Bool {
        (filter == .all || category == filter)
            && (term.isEmpty || (rawValue + hint + category.rawValue +
                (self == .privacy ? "隐私GPS" : "") +
                (self == .wallpaper ? "照片墙相框拼贴相纸胶片" : "") +
                (self == .watermark ? "加字版权防盗字号" : "") +
                (self == .live ? "Live Photo" : "")).localizedCaseInsensitiveContains(term))
    }
}

/// One still-image prediction per editor. Match every input byte, not file names
/// or view size. A differently scaled export therefore always runs on its own
/// pixels. No preview data is written to disk or retained after reset.
final class RepairMemo: @unchecked Sendable {
    typealias Pixel = SIMD4<UInt8>
    private let lock = NSLock()
    private var last: (pixels: [Pixel], mask: [UInt8], output: [Pixel])?

    func result(_ pixels: [Pixel], mask: [UInt8],
                predict: () throws -> [Pixel]) throws -> [Pixel] {
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        if let last, last.mask == mask, last.pixels == pixels { return last.output }
        last = nil
        let output = try predict()
        try Task.checkCancellation()
        last = (pixels, mask, output)
        return output
    }
}

struct Settings: Sendable {
    var start: Double = 0
    var end: Double = 0
    var cover: Double = 0
    var rate: Double = 1.5
    var targetMB: Double = 0
    var rotation = 90
    var mirrorX = false
    var mirrorY = false
    var mute = false
    var keepPitch = true
    var videoEdge = 0
    var fade: Double = 0
    var audioFormat = "m4a"
    var kbps = 128
    var quality = 0.88
    var imageFormat = "jpg"
    var targetKB = 500
    var imageEdge = 0
    var spacing = 0
    var gifFPS = 10
    var gifEdge = 480
    var repairs: [RepairRegion] = []
    var aiRepair = false
    let repairMemo = RepairMemo()
    var design = PhotoDesign()

    /// Keep only relative times in the history. No source URL or pixel masks are needed
    /// to review the exported file. Boxes over the same interval share one frame.
    var repairCheckpoints: [Double] {
        let samples = repairs.compactMap { area -> Double? in
            let a = max(start, area.start), b = min(end, area.end)
            guard a < b, a.isFinite, b.isFinite else { return nil }
            return a - start + (b - a) / 2
        }
        return Set(samples).sorted()
    }
    var horizontal = false
    var transparent = false
    var loop = true

    var length: Double { max(0, end - start) }
    var lastCover: Double { max(start, end - 1.0 / 30) }

    init() {}

    init(tool: Tool, duration: Double) {
        if tool == .repairImage || tool.isDesign { imageFormat = "png"; quality = 0.97 }
        if tool == .videozip { videoEdge = 1280 }
        if tool == .live { videoEdge = 1920 }
        end = min(duration, tool == .live ? 3 : (tool == .gif ? 5 : duration))
        cover = end / 2
    }

    mutating func setStart(_ value: Double, duration: Double, tool: Tool) {
        let previousLength = length
        start = min(max(0, value), max(0, duration - 0.1))
        if tool == .live || tool == .gif {
            end = min(start + max(0.1, previousLength), duration)
        } else {
            end = min(max(start + 0.1, end), duration)
        }
        cover = min(lastCover, max(start, start + length * 0.5))
        fade = min(fade, length / 2)
    }

    mutating func setEnd(_ value: Double, duration: Double) {
        end = min(duration, max(start + 0.1, value))
        cover = max(start, min(cover, lastCover))
        fade = min(fade, length / 2)
    }

    func validate(_ tool: Tool, duration: Double) throws {
        if tool.isDesign { try design.validate(for: tool) }
        if tool.repairs {
            try RepairRegion.validate(repairs, duration: tool == .repairVideo ? duration : nil)
        }
        guard tool.category != .image else { return }
        guard duration.isFinite, start >= 0, end.isFinite, end <= duration + 0.001,
              end - start >= 0.0999 else { throw MediaError("片段至少需要 0.1 秒，请调整起止时间。") }
        if tool == .live {
            guard length >= 0.4999, length <= 3.0001, cover >= start, cover <= lastCover + 0.0001
            else { throw MediaError("请选取 0.5 至 3 秒的视频，并在片段内选一帧封面。") }
        }
        if tool == .gif, length > 60.0001 || length * Double(gifFPS) > 600.0001 {
            throw MediaError("动图最多 60 秒、600 帧。请缩短片段或降低帧率。")
        }
        if tool == .rotate && !mirrorX && !mirrorY && rotation == 0 {
            throw MediaError("请选择旋转角度或镜像方向。")
        }
        if tool == .videozip && (!targetMB.isFinite || !(0...1_000_000).contains(targetMB)) {
            throw MediaError("视频体积请输入 0 到 1000000 MB 之间的数字。")
        }
    }
}

struct Job: Sendable {
    let tool: Tool
    let inputs: [URL]
    let folder: URL
    let options: Settings

    func output(_ ext: String) -> URL {
        folder.appendingPathComponent("映匣-" + tool.rawValue).appendingPathExtension(ext)
    }
}

struct Product: Identifiable, Hashable, Sendable {
    let id = UUID()
    let tool: Tool
    let files: [URL]
    let bytes: Int64
    let sourceSize: Int64
    let date = Date()
    var repairCheckpoints: [Double] = []
    var folder: URL { files[0].deletingLastPathComponent() }
    var savings: Int? {
        guard tool == .shrink || tool == .videozip, bytes < sourceSize else { return nil }
        return Int((100 * (1 - Double(bytes) / Double(sourceSize))).rounded(.down))
    }
}

func fileSize(_ url: URL) -> Int64 {
    Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
}

func sizeString(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func clockString(_ seconds: Double) -> String {
    guard seconds.isFinite, abs(seconds) < 4_000_000_000 else { return "--:--.--" }
    let ticks = max(0, Int64((seconds * 100).rounded()))
    return String(format: "%02lld:%02lld.%02lld", ticks / 6000, ticks / 100 % 60, ticks % 100)
}
