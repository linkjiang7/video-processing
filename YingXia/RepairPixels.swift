import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// Sample the upright original, never the editor overlay or the repaired preview.
enum WhiteSampler {
    private static func sample(_ frame: CGImage, rect: CGRect) throws -> (width: Int, height: Int, rgba: [UInt8]) {
        try Task.checkCancellation()
        let x0 = Int(floor(rect.minX * CGFloat(frame.width) + 0.000001))
        let y0 = Int(floor(rect.minY * CGFloat(frame.height) + 0.000001))
        let x1 = min(frame.width, Int(ceil(rect.maxX * CGFloat(frame.width) - 0.000001)))
        let y1 = min(frame.height, Int(ceil(rect.maxY * CGFloat(frame.height) - 0.000001)))
        let w = x1 - x0, h = y1 - y0
        try WhiteStencil.check(w, h)
        guard let crop = frame.cropping(to: CGRect(x: x0, y: y0, width: w, height: h)) else {
            throw MediaError("无法读取白字选区，请重新框选。")
        }
        // Premultiplication excludes transparent white pixels from the mask.
        let surface = try ImageEngine.canvas(width: w, height: h, alpha: true)
        surface.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = surface.data else { throw MediaError("无法读取白字选区。") }
        var packed: [UInt8] = []
        packed.reserveCapacity(w * h * 4)
        for row in 0..<h {
            let start = bytes.advanced(by: row * surface.bytesPerRow)
            packed.append(contentsOf: UnsafeRawBufferPointer(start: start, count: w * 4))
        }
        return (w, h, packed)
    }

    static func extractStill(url: URL, region: RepairRegion) async throws -> WhiteStencil {
        guard !region.isBrush else { throw MediaError("请用矩形框选白字。") }
        try RepairRegion.validate([region], duration: nil, editing: true)
        try Task.checkCancellation()
        let input = try ImageEngine.Photo(url)
        // For larger originals the editor supports a maximum resized output edge of 3840.
        let edge = input.width * input.height > 25_000_000 || max(input.width, input.height) > 65_000 ? 3840 : 0
        let crop = try autoreleasepool {
            try sample(input.decode(edge: edge), rect: region.rect)
        }
        return try WhiteStencil.detectStill(width: crop.width, height: crop.height, rgba: crop.rgba)
    }

    static func extract(url: URL, region: RepairRegion) async throws -> WhiteStencil {
        guard !region.isBrush, region.start >= 0, region.end > region.start,
              region.end.isFinite else { throw MediaError("请选择有效的时间段。") }
        try RepairRegion.validate([region], duration: region.end, editing: true)
        let movie = AVURLAsset(url: url)
        guard let track = try await movie.loadTracks(withMediaType: .video).first else {
            throw MediaError("无法读取视频画面。")
        }
        let nominal = Double(try await track.load(.nominalFrameRate))
        let fps = nominal.isFinite && nominal > 0 ? nominal : 30.0
        let span = region.end - region.start
        guard span + 0.000001 >= 5 / fps else {
            throw MediaError("这一段不足 5 帧，请延长时间段或改用整框。")
        }
        let reader = AVAssetImageGenerator(asset: movie)
        reader.appliesPreferredTrackTransform = true
        reader.maximumSize = CGSize(width: 3840, height: 3840)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        var frames: [[UInt8]] = []
        var w = 0, h = 0
        for index in 0..<5 {
            try Task.checkCancellation()
            let seconds = region.start + (Double(index) + 0.5) * span / 5
            let target = CMTime(seconds: seconds, preferredTimescale: 60_000)
            let frame = try await reader.image(at: target).image
            let crop = try sample(frame, rect: region.rect)
            if index == 0 { w = crop.width; h = crop.height }
            guard w == crop.width, h == crop.height else {
                throw MediaError("取样画面尺寸不一致，请检查选框。")
            }
            frames.append(crop.rgba)
        }
        return try WhiteStencil.detect(width: w, height: h, frames: frames)
    }
}

enum RepairPixels {
    static func render(_ image: CGImage, regions: [RepairRegion], alpha: Bool, ai: Bool = false,
                       memo: RepairMemo? = nil) throws -> CGImage {
        try Task.checkCancellation()
        let w = image.width, h = image.height
        let mask = try RepairMask(width: w, height: h, regions: regions)
        let surface = try ImageEngine.canvas(width: w, height: h, alpha: alpha)
        surface.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = surface.data else { throw MediaError("无法读取待修补的图片。") }
        let row = surface.bytesPerRow
        if !ai || alpha {
            try mask.apply(to: UnsafeMutableRawBufferPointer(start: bytes, count: row * h),
                           stride: row, channels: 4)
        }
        if ai {
            let natural = try NaturalRepair(mask: mask, memo: memo)
            let base = bytes.assumingMemoryBound(to: UInt8.self)
            try natural.renderRGBA(base, row: row, alpha: alpha)
            try RepairTexture.refine(base, row: row, alpha: alpha, mask: mask)
        }
        guard let result = surface.makeImage() else { throw MediaError("无法生成修补后的图片。") }
        return result
    }
}

/// One instance per encoding pass. The reader may share its source buffers,
/// so only lock those for reading and write to a separate, recyclable buffer.
final class VideoRepair {
    private let regions: [RepairRegion]
    private let ai: Bool
    private var natural: NaturalRepair?
    private var active: [RepairRegion] = []
    private var masks: [RepairMask] = []
    private var pool: CVPixelBufferPool?
    private var width = 0
    private var height = 0

    init(regions: [RepairRegion], ai: Bool = false) {
        self.regions = regions
        self.ai = ai
    }

    private func outputBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        if pool == nil || width != self.width || height != self.height {
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var replacement: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary,
                                          &replacement) == kCVReturnSuccess else {
                throw MediaError("无法分配修补缓存，请缩小视频尺寸。")
            }
            pool = replacement
            self.width = width
            self.height = height
            masks.removeAll()
        }
        var output: CVPixelBuffer?
        guard let pool,
              CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output) == kCVReturnSuccess,
              let output else { throw MediaError("视频修补内存不足，请缩小视频尺寸。") }
        return output
    }

    func render(_ source: CVPixelBuffer, time: Double) throws -> CVPixelBuffer {
        try Task.checkCancellation()
        let visible = regions.filter { $0.active(at: time) }
        if visible.isEmpty {
            active = []
            natural = nil
            return source
        }
        guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(source) == 2 else {
            throw MediaError("不支持当前视频的像素格式。")
        }
        let dest = try outputBuffer(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        if masks.isEmpty || active != visible {
            masks = try (0..<2).map { plane in
                try RepairMask(width: CVPixelBufferGetWidthOfPlane(source, plane),
                               height: CVPixelBufferGetHeightOfPlane(source, plane), regions: visible)
            }
            natural = ai ? try NaturalRepair(mask: masks[0]) : nil
            active = visible
        }
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
            throw MediaError("无法读取视频帧。")
        }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(dest, []) == kCVReturnSuccess else {
            throw MediaError("无法写入修补后的画面。")
        }
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }
        CVBufferPropagateAttachments(source, dest)
        for plane in 0..<2 {
            let mask = masks[plane], channels = plane + 1
            let readStride = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
            let writeStride = CVPixelBufferGetBytesPerRowOfPlane(dest, plane)
            let count = mask.width * channels
            guard let input = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                  let output = CVPixelBufferGetBaseAddressOfPlane(dest, plane),
                  CVPixelBufferGetWidthOfPlane(dest, plane) == mask.width,
                  CVPixelBufferGetHeightOfPlane(dest, plane) == mask.height,
                  readStride >= count, writeStride >= count else {
                throw MediaError("视频帧尺寸不一致。")
            }
            for y in 0..<mask.height {
                output.advanced(by: y * writeStride).copyMemory(from: input.advanced(by: y * readStride),
                                                                byteCount: count)
            }
            if !ai {
                let data = UnsafeMutableRawBufferPointer(start: output, count: writeStride * mask.height)
                try mask.apply(to: data, stride: writeStride, channels: channels)
            }
        }
        if ai {
            guard let natural else { throw MediaError("AI 修补未能初始化。") }
            try natural.renderVideo(source, to: dest, mask: masks[0], time: time)
        }
        return dest
    }
}
