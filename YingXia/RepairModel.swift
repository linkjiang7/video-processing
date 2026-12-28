import Accelerate
import CoreML
import CoreVideo
import Foundation

/// The app contains a compiled, hash-checked LaMa model. No downloads, keys or
/// cloud fallback. A single instance bounds peak memory when leaving a preview
/// to export, and avoids overlapping predictions on the same MLModel.
final class RepairModel: @unchecked Sendable {
    typealias Pixel = SIMD4<UInt8> // BGRA, always opaque. Alpha is handled separately.
    static let shared = RepairModel()
    static let size = 800
    private let lock = NSLock()
    private var cached: MLModel?

    private func model() throws -> MLModel {
        if let cached { return cached }
        guard let url = Bundle.main.url(forResource: "RepairNet", withExtension: "mlmodelc") else {
            throw MediaError("此安装包缺少 AI 模型。请更新映匣，或关闭「AI 自然修补」。")
        }
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly
        #else
        config.computeUnits = .all
        #endif
        let net = try MLModel(contentsOf: url, configuration: config)
        let inputs = net.modelDescription.inputDescriptionsByName
        let output = net.modelDescription.outputDescriptionsByName["output"]
        for feature in [inputs["image"], inputs["mask"], output] {
            guard let constraint = feature?.imageConstraint,
                  constraint.pixelsWide == Self.size, constraint.pixelsHigh == Self.size else {
                throw MediaError("AI 模型尺寸异常，请更新映匣。")
            }
        }
        cached = net
        return net
    }

    private func input(_ format: OSType, fill: (inout vImage_Buffer) throws -> Void) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Self.size, Self.size, format, attrs as CFDictionary,
                                  &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw MediaError("AI 修补内存不足，请关闭其他任务后重试。")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let data = CVPixelBufferGetBaseAddress(buffer) else { throw MediaError("无法写入模型图像。") }
        var image = vImage_Buffer(data: data, height: vImagePixelCount(Self.size),
                                  width: vImagePixelCount(Self.size), rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        try fill(&image)
        return buffer
    }

    func predict(_ frame: [Pixel], mask: [UInt8], side: Int) throws -> [Pixel] {
        try Task.checkCancellation()
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        guard (1...Self.size).contains(side), side * side == frame.count, mask.count == frame.count else {
            throw MediaError("AI 修补区域尺寸无效。")
        }
        let n = vImagePixelCount(side)
        let flags = vImage_Flags(kvImageNoFlags)
        return try autoreleasepool {
            let net = try model()
            let rgb = try input(kCVPixelFormatType_32BGRA) { dest in
                try frame.withUnsafeBytes { bytes in
                    var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: bytes.baseAddress),
                                            height: n, width: n, rowBytes: side * 4)
                    guard vImageScale_ARGB8888(&src, &dest, nil, flags) == kvImageNoError else {
                        throw MediaError("无法缩放 AI 修补区域。")
                    }
                }
            }
            let stencil = try input(kCVPixelFormatType_OneComponent8) { dest in
                try mask.withUnsafeBytes { bytes in
                    var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: bytes.baseAddress),
                                            height: n, width: n, rowBytes: side)
                    guard vImageScale_Planar8(&src, &dest, nil, flags) == kvImageNoError else {
                        throw MediaError("无法缩放 AI 修补选区。")
                    }
                }
                // Use a binary mask. Any resampling footprint touching the hole
                // is hidden from the model, but the write mask stays exact.
                let base = dest.data.assumingMemoryBound(to: UInt8.self)
                for y in 0..<Self.size {
                    let row = base.advanced(by: y * dest.rowBytes)
                    for x in 0..<Self.size { row[x] = row[x] == 0 ? 0 : 255 }
                }
            }
            let features = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: rgb),
                "mask": MLFeatureValue(pixelBuffer: stencil)
            ])
            try Task.checkCancellation()
            let prediction = try net.prediction(from: features)
            try Task.checkCancellation()
            guard let output = prediction.featureValue(for: "output")?.imageBufferValue,
                  CVPixelBufferGetWidth(output) == Self.size, CVPixelBufferGetHeight(output) == Self.size,
                  CVPixelBufferGetPixelFormatType(output) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(output, .readOnly) == kCVReturnSuccess else {
                throw MediaError("AI 模型未返回有效画面，请重试或关闭「AI 自然修补」。")
            }
            defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
            guard let data = CVPixelBufferGetBaseAddress(output) else { throw MediaError("无法读取 AI 修补结果。") }
            var src = vImage_Buffer(data: data, height: vImagePixelCount(Self.size), width: vImagePixelCount(Self.size),
                                    rowBytes: CVPixelBufferGetBytesPerRow(output))
            var result = [Pixel](repeating: Pixel.zero, count: frame.count)
            try result.withUnsafeMutableBytes { bytes in
                var dest = vImage_Buffer(data: bytes.baseAddress, height: n, width: n, rowBytes: side * 4)
                guard vImageScale_ARGB8888(&src, &dest, nil, flags) == kvImageNoError else {
                    throw MediaError("无法读取 AI 修补区域。")
                }
            }
            return result
        }
    }
}
