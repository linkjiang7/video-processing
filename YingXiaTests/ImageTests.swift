import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import YingXia

final class ImageTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    /// Each test creates its own inputs. No photo library access or sample downloads.
    private func still(width: Int = 96, height: Int = 64, blue: Bool = false,
                       orientation: Int? = nil, noise: Bool = false) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if noise {
            let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            var state: UInt32 = 31
            for i in 0..<(width * height * 4) {
                state = state &* 1_664_525 &+ 1_013_904_223
                bytes[i] = i % 4 == 3 ? 255 : UInt8(state >> 24)
            }
        } else {
            ctx.setFillColor(red: blue ? 0 : 1, green: 0, blue: blue ? 1 : 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let pixels = try XCTUnwrap(ctx.makeImage())
        let name = UUID().uuidString + (orientation == nil ? ".png" : ".jpg")
        let input = folder.appendingPathComponent(name)
        let type: UTType = orientation == nil ? .png : .jpeg
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(input as CFURL, type.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [:]
        if let orientation {
            props[kCGImagePropertyOrientation] = orientation
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 10.0, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any]
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "CameraBrand"]
            props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: "2020:01:01 00:00:00"]
        }
        CGImageDestinationAddImage(writer, pixels, props as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw MediaError("无法生成测试图片。") }
        return input
    }

    private func render(_ tool: Tool, _ files: [URL], _ options: Settings = Settings()) async throws -> URL {
        let job = Job(tool: tool, inputs: files, folder: folder, options: options)
        let output = try await ImageEngine.run(job) { _ in }
        XCTAssertEqual(output.count, 1)
        return try XCTUnwrap(output.first)
    }

    func testConvertAndResize() async throws {
        let input = try still()
        let formats: [(String, UTType)] = [("jpg", .jpeg), ("png", .png), ("tiff", .tiff)]
        for (ext, type) in formats {
            var options = Settings()
            options.imageFormat = ext
            options.imageEdge = 48
            let file = try await render(.convert, [input], options)
            let image = try ImageEngine.Photo(file)
            XCTAssertEqual(try XCTUnwrap(CGImageSourceGetType(image.source)) as String, type.identifier)
            XCTAssertEqual(image.width, 48)
            XCTAssertEqual(image.height, 32)
        }
    }

    func testHEICOnCapableDevices() async throws {
        let supported = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        try XCTSkipUnless(supported.contains(UTType.heic.identifier))
        #if targetEnvironment(simulator)
        // Some simulators advertise the type but provide no HEVC encoder.
        let probe = NSMutableData()
        let test = try XCTUnwrap(CGImageDestinationCreateWithData(
            probe as CFMutableData, UTType.heic.identifier as CFString, 1, nil))
        let frame = try ImageEngine.Photo(still(width: 640, height: 480)).decode(edge: 0)
        CGImageDestinationAddImage(test, frame, nil)
        try XCTSkipUnless(CGImageDestinationFinalize(test), "当前模拟器无法编码 HEIC。")
        #endif
        var options = Settings()
        options.imageFormat = "heic"
        let input = try still(width: 640, height: 480)
        let file = try await render(.convert, [input], options)
        let image = try ImageEngine.Photo(file)
        XCTAssertEqual(try XCTUnwrap(CGImageSourceGetType(image.source)) as String, UTType.heic.identifier)
    }

    func testTargetSizeCanReduceDimensions() async throws {
        let input = try still(width: 640, height: 480, noise: true)
        var options = Settings()
        options.targetKB = 10
        let file = try await render(.shrink, [input], options)
        XCTAssertGreaterThan(fileSize(file), 0)
        XCTAssertLessThanOrEqual(fileSize(file), 10 * 1024)
        XCTAssertLessThan(try ImageEngine.Photo(file).width, 640)
    }

    func testQualityOnlyDoesNotReduceDimensions() async throws {
        let input = try still(width: 256, height: 128, noise: true)
        var options = Settings()
        options.targetKB = 0
        options.quality = 0.6
        let file = try await render(.shrink, [input], options)
        XCTAssertEqual(try ImageEngine.Photo(file).width, 256)
    }

    func testPrivacyRemovesGPSAndLeavesOriginalUnchanged() async throws {
        let input = try still(orientation: 1)
        let original = try Data(contentsOf: input)
        XCTAssertNotNil(try ImageEngine.Photo(input).info[kCGImagePropertyGPSDictionary])
        let file = try await render(.privacy, [input])
        let result = try ImageEngine.Photo(file)
        XCTAssertNil(result.info[kCGImagePropertyGPSDictionary])
        XCTAssertNil(result.info[kCGImagePropertyExifDictionary])
        XCTAssertNil(result.info[kCGImagePropertyTIFFDictionary])
        XCTAssertEqual(try Data(contentsOf: file), try ImageEngine.cleanJPEG(original))
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testPrivacyPreservesDisplayedOrientation() async throws {
        let input = try still(orientation: 6)
        let file = try await render(.privacy, [input])
        let result = try ImageEngine.Photo(file)
        XCTAssertEqual(result.orientation, 1)
        XCTAssertEqual(result.width, 64)
        XCTAssertEqual(result.height, 96)
        XCTAssertNil(result.info[kCGImagePropertyGPSDictionary])
    }

    func testJPEGParserHandlesMultipleScansAndMalformedLengths() throws {
        let header = Data([0xff, 0xd8])
        let app = Data([0xff, 0xe1, 0, 4, 41, 42])
        let scan = Data([0xff, 0xda, 0, 2, 0x22, 0xff, 0x00, 0xff, 0xd0, 0x91])
        let comment = Data([0xff, 0xfe, 0, 3, 43])
        let eoi = Data([0xff, 0xd9])
        let original = header + app + scan + comment + scan + eoi + app
        XCTAssertEqual(try ImageEngine.cleanJPEG(original), header + scan + scan + eoi)
        XCTAssertNil(try ImageEngine.cleanJPEG(header + Data([0xff, 0xe1, 0, 1]) + scan + eoi))
        XCTAssertNil(try ImageEngine.cleanJPEG(header + scan))
        XCTAssertNil(try ImageEngine.cleanJPEG(header + app + eoi))
    }

    func testStitchOrderDimensionsAndAlpha() async throws {
        let red = try still(width: 48, height: 32)
        let blue = try still(width: 96, height: 32, blue: true)
        var o = Settings()
        o.spacing = 4
        o.transparent = true
        let vertical = try await render(.stitch, [red, blue], o)
        XCTAssertEqual(vertical.pathExtension, "png")
        let stack = try ImageEngine.Photo(vertical).decode(edge: 0)
        XCTAssertEqual(stack.width, 48)
        XCTAssertEqual(stack.height, 32 + 4 + 16)

        let ctx = try ImageEngine.canvas(width: 48, height: 52, alpha: true)
        ctx.draw(stack, in: CGRect(x: 0, y: 0, width: 48, height: 52))
        let rgba = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(rgba[4 * ctx.bytesPerRow + 8], 220)
        XCTAssertEqual(rgba[34 * ctx.bytesPerRow + 8 + 3], 0)
        XCTAssertGreaterThan(rgba[46 * ctx.bytesPerRow + 8 + 2], 220)
        o.horizontal = true
        o.transparent = false
        o.imageFormat = "jpg"
        let side = try await render(.stitch, [red, blue], o)
        let strip = try ImageEngine.Photo(side)
        XCTAssertEqual(strip.width, 48 + 4 + 96)
        XCTAssertEqual(strip.height, 32)
    }

    func testRejectedStitchKeepsOnlyOriginals() async throws {
        let input = try still()
        var o = Settings()
        o.imageEdge = 8192
        for files in [[input], [input, input]] {
            do {
                _ = try await render(.stitch, files, o)
                XCTFail("应拒绝单张拼接或超大画布")
            } catch is MediaError {}
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
    }

    func testCancelledCompressionDoesNotLeaveAnExport() async throws {
        let input = try still(width: 128, height: 128, noise: true)
        let job = Job(tool: .shrink, inputs: [input], folder: folder, options: Settings())
        let task = Task {
            try await ImageEngine.run(job) { progress in
                if progress > 0 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        do {
            _ = try await task.value
            XCTFail("取消任务后不应导出图片")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
    }

    func testPrivacyDoesNotReplaceExistingFiles() async throws {
        let input = try still()
        let job = Job(tool: .privacy, inputs: [input], folder: folder, options: Settings())
        let old = job.output("png")
        let bytes = Data("already saved".utf8)
        try bytes.write(to: old)
        do {
            _ = try await ImageEngine.run(job) { _ in }
            XCTFail("不能覆盖之前保存的文件")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteFileExists)
        }
        XCTAssertEqual(try Data(contentsOf: old), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testGIFTimingAndLoop() async throws {
        let movie = try await VideoFixture.make(in: folder)
        var o = Settings()
        o.start = 0.25
        o.end = 1.25
        o.gifFPS = 12
        o.gifEdge = 80
        let file = try await render(.gif, [movie], o)
        let gif = try ImageEngine.Photo(file)
        XCTAssertEqual(CGImageSourceGetCount(gif.source), 12)
        XCTAssertEqual(gif.width, 80)
        XCTAssertEqual(gif.height, 48)
        let header = try XCTUnwrap(CGImageSourceCopyProperties(gif.source, nil) as? [CFString: Any])
        let gifInfo = try XCTUnwrap(header[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        XCTAssertEqual(gifInfo[kCGImagePropertyGIFLoopCount] as? Int, 0)
        var duration = 0.0
        for i in 0..<12 {
            let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(gif.source, i, nil) as? [CFString: Any])
            let timing = try XCTUnwrap(props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            duration += try XCTUnwrap(timing[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                                     ?? timing[kCGImagePropertyGIFDelayTime] as? Double)
        }
        XCTAssertEqual(duration, 1, accuracy: 0.01)
    }
}

extension ImageTests {
    func testRepairPhotoWhitePreservesGreenAndAlpha() async throws {
        let input = try VideoFixture.makeStamp(in: folder)
        let original = try Data(contentsOf: input)
        var region = RepairRegion(rect: CGRect(x: 0.20, y: 0.125, width: 0.60, height: 0.75), white: true)
        let ink = try await WhiteSampler.extractStill(url: input, region: region)
        XCTAssertEqual([ink.width, ink.height], [96, 72])
        XCTAssertTrue(ink.rows[36].contains { $0.contains(23) })
        XCTAssertFalse(ink.rows[36].contains { $0.contains(48) })
        region.ink = ink
        var options = Settings(tool: .repairImage, duration: 0)
        options.repairs = [region]
        let file = try await render(.repairImage, [input], options)
        let decoded = try ImageEngine.Photo(file).decode(edge: 0)
        let output = try ImageEngine.canvas(width: 160, height: 96, alpha: true)
        output.draw(decoded, in: CGRect(x: 0, y: 0, width: 160, height: 96))
        let pixels = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
        func at(_ x: Int, _ y: Int, _ c: Int) -> Int { Int(pixels[y * output.bytesPerRow + 4 * x + c]) }
        for (x, y) in [(55, 48), (105, 48), (47, 31), (113, 65), (140, 30)] {
            XCTAssertLessThanOrEqual(at(x, y, 0), 1)
            XCTAssertLessThanOrEqual(at(x, y, 1), 1)
            XCTAssertEqual(at(x, y, 2), 128, accuracy: 1)
            XCTAssertEqual(at(x, y, 3), 128, accuracy: 1)
        }
        XCTAssertGreaterThanOrEqual(at(80, 48, 1), 254)
        XCTAssertEqual(at(80, 48, 3), 255)
        XCTAssertEqual(at(4, 48, 3), 0)
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testRepairPhotoWhiteRejectsMissingInkAndInvalidCrops() async throws {
        let input = try still(blue: true, orientation: 6)
        let box = RepairRegion(rect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), white: true)
        let tiny = RepairRegion(rect: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02), white: true)
        let brush = RepairRegion(points: [CGPoint(x: 0.5, y: 0.5)], radius: 0.05)
        for region in [box, tiny, brush] {
            do {
                _ = try await WhiteSampler.extractStill(url: input, region: region)
                XCTFail("A blue background, a tiny crop or a brush cannot be a white stamp.")
            } catch is MediaError {}
        }
        XCTAssertThrowsError(try RepairRegion.validate([box], duration: nil))
        try RepairRegion.validate([box], duration: nil, editing: true)
    }

    func testRepairRemovesCornerAndBrushPreservingTransparencyAndOriginal() async throws {
        let canvas = try ImageEngine.canvas(width: 100, height: 100, alpha: true)
        let bytes = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<100 {
            for x in 0..<100 {
                let p = bytes.advanced(by: y * canvas.bytesPerRow + 4 * x)
                let mark = (x < 12 && y < 10) || ((30..<72).contains(x) && (49...50).contains(y))
                p[0] = mark ? 255 : 0
                p[1] = 0
                p[2] = mark ? 0 : 128
                p[3] = mark ? 255 : 128
            }
        }
        let input = folder.appendingPathComponent("stamp.png")
        try ImageEngine.write(XCTUnwrap(canvas.makeImage()), ext: "png", quality: 1, to: input)
        let sourceBytes = try Data(contentsOf: input)
        var options = Settings(tool: .repairImage, duration: 0)
        options.repairs = [
            RepairRegion(rect: CGRect(x: 0, y: 0, width: 0.14, height: 0.12)),
            RepairRegion(points: [CGPoint(x: 0.30, y: 0.50), CGPoint(x: 0.72, y: 0.50)], radius: 0.04)
        ]
        let file = try await render(.repairImage, [input], options)
        XCTAssertEqual(file.pathExtension, "png")
        let decoded = try ImageEngine.Photo(file).decode(edge: 0)
        XCTAssertEqual([decoded.width, decoded.height], [100, 100])
        let output = try ImageEngine.canvas(width: 100, height: 100, alpha: true)
        output.draw(decoded, in: CGRect(x: 0, y: 0, width: 100, height: 100))
        let pixels = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
        for (x, y) in [(0,0), (11,9), (30,49), (51,50), (71,50), (78,95)] {
            let p = pixels.advanced(by: y * output.bytesPerRow + x * 4)
            XCTAssertLessThan(p[0], 2)
            XCTAssertGreaterThan(p[2], 125)
            XCTAssertEqual(Int(p[3]), 128, accuracy: 1)
        }
        XCTAssertEqual(try Data(contentsOf: input), sourceBytes)
    }

    func testRepairUsesEXIFOrientationAndRejectsEmptySelection() async throws {
        let input = try still(orientation: 6)
        var options = Settings(tool: .repairImage, duration: 0)
        do {
            _ = try await render(.repairImage, [input], options)
            XCTFail("An empty mask must not export a file.")
        } catch is MediaError {}
        options.imageFormat = "jpg"
        options.repairs = [RepairRegion(rect: CGRect(x: 0.5, y: 0.1, width: 0.3, height: 0.15))]
        let file = try await render(.repairImage, [input], options)
        let output = try ImageEngine.Photo(file)
        XCTAssertTrue(output.isJPEG)
        XCTAssertEqual([output.width, output.height], [64, 96])
        XCTAssertNil(output.info[kCGImagePropertyGPSDictionary])
    }
}

extension ImageTests {
    func testAINaturalRepairUsesModelAndOnlyWritesInk() async throws {
        let input = try VideoFixture.makeStamp(in: folder)
        let original = try Data(contentsOf: input)
        var region = RepairRegion(rect: CGRect(x: 0.2, y: 0.125, width: 0.6, height: 0.75), white: true)
        region.ink = try await WhiteSampler.extractStill(url: input, region: region)
        let mask = try RepairMask(width: 160, height: 96, regions: [region])
        var options = Settings(tool: .repairImage, duration: 0)
        options.aiRepair = true
        options.repairs = [region]
        let file = try await render(.repairImage, [input], options)
        func colors(_ url: URL) throws -> [UInt8] {
            let output = try ImageEngine.canvas(width: 160, height: 96, alpha: true)
            let image = try ImageEngine.Photo(url).decode(edge: 0)
            output.draw(image, in: CGRect(x: 0, y: 0, width: 160, height: 96))
            let bytes = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
            return (0..<96).flatMap { y in
                Array(UnsafeBufferPointer(start: bytes.advanced(by: y * output.bytesPerRow), count: 160 * 4))
            }
        }
        let before = try colors(input), after = try colors(file)
        for i in 0..<(160 * 96) where mask.selected[i] == 0 {
            if before[(4 * i)..<(4 * i + 4)] != after[(4 * i)..<(4 * i + 4)] {
                return XCTFail("AI 改变了选区以外的像素 \(i)")
            }
        }
        for x in [55, 105] {
            let p = 4 * (48 * 160 + x)
            XCTAssertEqual(after[p + 3], 128, accuracy: 1)
            XCTAssertGreaterThan(after[p + 2], 80)
            XCTAssertLessThan(after[p], 55)
            XCTAssertLessThan(after[p + 1], 55)
        }
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testAIRejectsFullMaskAndHonorsCancellation() async throws {
        let image = try ImageEngine.Photo(still()).decode(edge: 0)
        let h = RepairRegion(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        var other = h
        other.rect.origin.x = 0.5
        XCTAssertThrowsError(try RepairPixels.render(image, regions: [h, other], alpha: true, ai: true))
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try RepairPixels.render(image, regions: [h], alpha: true, ai: true)
        }
        do { try await task.value; XCTFail("未响应取消") } catch is CancellationError { }
    }
}
