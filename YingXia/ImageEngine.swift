import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImageEngine {
    /// Write beside the final file so cancellation or a failed encoder cannot expose a partial export.
    static func run(_ job: Job, progress: @escaping ProgressReport) async throws -> [URL] {
        try Task.checkCancellation()
        let options = job.options
        guard let first = job.inputs.first, job.inputs.allSatisfy({ $0.isFileURL }) else {
            throw MediaError("请选择本地图片或视频。")
        }
        guard job.tool == .stitch || job.tool == .wallpaper || job.inputs.count == 1 else {
            throw MediaError("这项工具一次只能处理一个文件。")
        }
        progress(0)
        let ext: String
        switch job.tool {
        case .watermark, .wallpaper:
            try options.design.validate(for: job.tool)
            ext = "png"
        case .convert:
            ext = options.imageFormat.lowercased()
        case .repairImage:
            try RepairRegion.validate(options.repairs, duration: nil)
            ext = options.imageFormat.lowercased()
            guard ["png", "jpg"].contains(ext) else { throw MediaError("请选择 PNG 或 JPG。") }
        case .shrink:
            ext = "jpg"
        case .privacy:
            let input = try Photo(first)
            guard CGImageSourceGetCount(input.source) == 1 else {
                throw MediaError("请先将动图或多页图片转换为单张图片，再清除隐私。")
            }
            ext = input.isJPEG ? "jpg" : "png"
        case .stitch:
            ext = options.transparent ? "png" : options.imageFormat.lowercased()
            guard ["jpg", "png"].contains(ext) else { throw MediaError("拼接仅支持 JPG 和 PNG。") }
        case .gif:
            ext = "gif"
        default:
            throw MediaError("工具类型与图片处理方式不匹配。")
        }
        guard ["jpg", "png", "heic", "tiff", "gif"].contains(ext),
              ext != "gif" || job.tool == .gif else {
            throw MediaError("不支持这种输出格式。")
        }
        let url = job.output(ext)
        let scratch = job.folder.appendingPathComponent(".\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let frameCount: Int
        if job.tool == .gif {
            frameCount = try await exportGIF(first, options, to: scratch, progress: progress)
        } else {
            frameCount = 1
            guard (0...120_000).contains(options.imageEdge), (0.0...1.0).contains(options.quality) else {
                throw MediaError("请检查图片尺寸与质量设置。")
            }
            try autoreleasepool {
                switch job.tool {
                case .watermark, .wallpaper:
                    let output = try DesignRenderer.render(job.tool, inputs: job.inputs,
                                                           design: options.design, proof: false, progress: progress)
                    try write(output, ext: ext, quality: 1, to: scratch)
                case .privacy:
                    try removeMetadata(first, options, ext: ext, to: scratch, progress: progress)
                case .repairImage:
                    let input = try Photo(first)
                    let pixels = try autoreleasepool {
                        let source = try input.decode(edge: options.imageEdge)
                        progress(0.15)
                        return try RepairPixels.render(source, regions: options.repairs, alpha: ext == "png",
                                                       ai: options.aiRepair, memo: options.repairMemo)
                    }
                    progress(0.88)
                    try write(pixels, ext: ext, quality: options.quality, to: scratch)
                case .stitch:
                    let canvas = try stitch(job, progress: progress)
                    try write(canvas, ext: ext, quality: options.quality, to: scratch)
                default:
                    let input = try Photo(first)
                    let pixels = try autoreleasepool {
                        let image = try input.decode(edge: options.imageEdge)
                        progress(0.15)
                        return try redraw(image, alpha: ext == "png" || ext == "tiff")
                    }
                    if job.tool == .shrink && options.targetKB != 0 {
                        try compress(pixels, options, to: scratch, progress: progress)
                    } else {
                        progress(0.45)
                        try write(pixels, ext: ext, quality: options.quality, to: scratch)
                    }
                }
            }
        }
        try Task.checkCancellation()
        progress(0.98)
        try autoreleasepool {
            let check = try Photo(scratch)
            guard CGImageSourceGetCount(check.source) == frameCount,
                  CGImageSourceGetStatus(check.source) == .statusComplete else {
                throw MediaError("导出文件不完整，请重试。")
            }
            _ = try check.decode(edge: 512)
            if job.tool == .privacy { try verifyPrivacy(check) }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: scratch, to: url)
        progress(1)
        return [url]
    }

    struct Photo {
        let source: CGImageSource
        let info: [CFString: Any]
        let width: Int
        let height: Int
        let orientation: Int

        var isJPEG: Bool {
            guard let type = CGImageSourceGetType(source) else { return false }
            return type as String == UTType.jpeg.identifier
        }

        init(_ url: URL) throws {
            let flags = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let src = CGImageSourceCreateWithURL(url as CFURL, flags),
                  CGImageSourceGetCount(src) > 0,
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, flags) as? [CFString: Any],
                  let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  (1...120_000).contains(w), (1...120_000).contains(h), w * h <= 150_000_000 else {
                throw MediaError("无法读取图片，文件可能损坏、尺寸过大或格式不受支持。")
            }
            source = src
            info = props
            let tag = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            orientation = tag
            width = (5...8).contains(tag) ? h : w
            height = (5...8).contains(tag) ? w : h
        }

        func decode(edge: Int) throws -> CGImage {
            let original = max(width, height)
            let limit = edge > 0 ? min(edge, original) : original
            let ratio = Double(limit) / Double(original)
            let w = max(1, Int((Double(width) * ratio).rounded()))
            let h = max(1, Int((Double(height) * ratio).rounded()))
            try ImageEngine.checkSize(w, h)
            let flags: [CFString: Any] = [
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, flags as CFDictionary) else {
                throw MediaError("无法解码图片，请尝试较小的尺寸或其他文件。")
            }
            return image
        }
    }

    static func checkSize(_ width: Int, _ height: Int) throws {
        guard (1...65_000).contains(width), (1...65_000).contains(height), width * height <= 25_000_000 else {
            throw MediaError("输出超过 2500 万像素或单边 65000 像素，请缩小尺寸或减少拼接数量。")
        }
    }

    static func canvas(width: Int, height: Int, alpha: Bool) throws -> CGContext {
        try checkSize(width, height)
        let channel: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: channel.rawValue) else {
            throw MediaError("图片占用内存过大，请尝试较小的尺寸。")
        }
        ctx.interpolationQuality = .high
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if alpha {
            ctx.clear(bounds)
        } else {
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(bounds)
        }
        return ctx
    }

    /// Redraw into a clean sRGB surface without reusing the source's metadata or color profile.
    static func redraw(_ image: CGImage, alpha: Bool, scale: Double = 1) throws -> CGImage {
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        let ctx = try canvas(width: w, height: h, alpha: alpha)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = ctx.makeImage() else { throw MediaError("图片绘制失败。") }
        return pixels
    }

    static func write(_ image: CGImage, ext: String, quality: Double, to url: URL) throws {
        try Task.checkCancellation()
        let type: UTType
        switch ext {
        case "jpg": type = .jpeg
        case "png": type = .png
        case "heic": type = .heic
        case "tiff": type = .tiff
        default: throw MediaError("不支持这种图片格式。")
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw MediaError("此设备无法写入 \(ext.uppercased())，请尝试 JPG 或 PNG。")
        }
        let flags: [CFString: Any] = (type == .jpeg || type == .heic)
            ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
        CGImageDestinationAddImage(dest, image, flags as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw MediaError("无法导出 \(ext.uppercased())，请检查可用空间或更换格式。")
        }
    }

    private static func compress(_ pixels: CGImage, _ options: Settings, to url: URL,
                                 progress: ProgressReport) throws {
        guard (1...102_400).contains(options.targetKB) else {
            throw MediaError("图片体积请输入 1 到 102400 KB。")
        }
        let target = options.targetKB * 1024
        var scale = 1.0
        for pass in 0..<12 {
            try Task.checkCancellation()
            let image = try pass == 0 ? pixels : redraw(pixels, alpha: false, scale: scale)
            let baseline = 0.17 + Double(pass) * 0.065
            progress(baseline)
            func encode(_ quality: Double) throws -> Data {
                try Task.checkCancellation()
                return try autoreleasepool {
                    let buffer = NSMutableData()
                    guard let dest = CGImageDestinationCreateWithData(buffer as CFMutableData,
                                                                       UTType.jpeg.identifier as CFString, 1, nil) else {
                        throw MediaError("无法初始化图片压缩。")
                    }
                    let flags = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
                    CGImageDestinationAddImage(dest, image, flags)
                    guard CGImageDestinationFinalize(dest) else { throw MediaError("图片压缩失败。") }
                    return buffer as Data
                }
            }

            // First keep every pixel. Only shrink dimensions if even a low quality JPEG is too big.
            var high = options.quality
            var low = min(0.22, high)
            let initial = try encode(high)
            if initial.count <= target {
                try initial.write(to: url)
                return
            }
            var best = try low == high ? initial : encode(low)
            if best.count <= target {
                for step in 1...7 {
                    let mid = (low + high) / 2
                    let candidate = try encode(mid)
                    if candidate.count <= target {
                        best = candidate
                        low = mid
                    } else {
                        high = mid
                    }
                    progress(baseline + 0.008 * Double(step))
                }
                try best.write(to: url)
                return
            }
            if max(image.width, image.height) == 1 { break }
            let ratio = sqrt(Double(target) / Double(best.count)) * 0.92
            scale *= max(0.1, min(0.82, ratio))
        }
        throw MediaError("无法压到指定体积，请提高目标 KB 数。")
    }

    private static func stitch(_ job: Job, progress: ProgressReport) throws -> CGImage {
        let o = job.options
        let count = job.inputs.count
        guard (2...30).contains(count), (0...200).contains(o.spacing) else {
            throw MediaError("请选择 2 到 30 张图片，间距限 0 到 200 像素。")
        }
        let sizes: [(across: Int, along: Int)] = try job.inputs.map { url in
            try Task.checkCancellation()
            return try autoreleasepool {
                let photo = try Photo(url)
                return o.horizontal ? (photo.height, photo.width) : (photo.width, photo.height)
            }
        }
        let across = o.imageEdge > 0 ? o.imageEdge : sizes.map(\.across).min() ?? 1
        let lengths = sizes.map { size in
            max(1, Int((Double(size.along) * Double(across) / Double(size.across)).rounded()))
        }
        let along = lengths.reduce(0, +) + (count - 1) * o.spacing
        let ctx = try canvas(width: o.horizontal ? along : across, height: o.horizontal ? across : along,
                             alpha: o.transparent)
        var offset = 0
        for (index, url) in job.inputs.enumerated() {
            try Task.checkCancellation()
            let length = lengths[index]
            try autoreleasepool {
                let image = try Photo(url).decode(edge: max(across, length))
                // A Core Graphics bitmap's origin is at the lower left.
                let rect = o.horizontal
                    ? CGRect(x: offset, y: 0, width: length, height: across)
                    : CGRect(x: 0, y: along - offset - length, width: across, height: length)
                ctx.draw(image, in: rect)
            }
            offset += length + o.spacing
            progress(0.85 * Double(index + 1) / Double(count))
        }
        guard let composite = ctx.makeImage() else { throw MediaError("无法创建拼接图片，请尝试缩小尺寸。") }
        return composite
    }
}
