import CoreGraphics
import CoreVideo
import Foundation

enum RepairPixels {
    static func render(_ image: CGImage, regions: [RepairRegion], alpha: Bool) throws -> CGImage {
        try Task.checkCancellation()
        let w = image.width, h = image.height
        let mask = try RepairMask(width: w, height: h, regions: regions)
        let surface = try ImageEngine.canvas(width: w, height: h, alpha: alpha)
        surface.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = surface.data else { throw MediaError("无法读取待修补的图片。") }
        let row = surface.bytesPerRow
        try mask.apply(to: UnsafeMutableRawBufferPointer(start: bytes, count: row * h),
                       stride: row, channels: 4)
        guard let result = surface.makeImage() else { throw MediaError("无法生成修补后的图片。") }
        return result
    }
}

/// One instance per encoding pass. The reader may share its source buffers,
/// so only lock those for reading and write to a separate, recyclable buffer.
final class VideoRepair {
    private let regions: [RepairRegion]
    private var active: [RepairRegion] = []
    private var masks: [RepairMask] = []
    private var pool: CVPixelBufferPool?
    private var width = 0
    private var height = 0

    init(regions: [RepairRegion]) {
        self.regions = regions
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
        if visible.isEmpty { return source }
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
            let data = UnsafeMutableRawBufferPointer(start: output, count: writeStride * mask.height)
            try mask.apply(to: data, stride: writeStride, channels: channels)
        }
        return dest
    }
}
