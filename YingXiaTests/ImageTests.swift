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
        // Library creates a new directory per export. Run all design variants
        // without colliding with earlier PNGs or weakening overwrite checks.
        let destination: URL
        if tool.isDesign {
            destination = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        } else {
            destination = folder
        }
        let job = Job(tool: tool, inputs: files, folder: destination, options: options)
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

    func testAIStillMemoRequiresExactPixelsAndSelection() throws {
        let settings = Settings()
        let second = settings
        let input = [RepairMemo.Pixel](repeating: .zero, count: 4)
        var calls = 0
        func predict() -> [RepairMemo.Pixel] {
            calls += 1
            return [RepairMemo.Pixel](repeating: RepairMemo.Pixel(repeating: UInt8(calls)), count: 4)
        }
        let first = try settings.repairMemo.result(input, mask: [0, 0, 0, 255], predict: predict)
        XCTAssertEqual(try second.repairMemo.result(input, mask: [0, 0, 0, 255], predict: predict), first)
        var changed = input
        changed[0].x = 1
        XCTAssertNotEqual(try second.repairMemo.result(changed, mask: [0, 0, 0, 255], predict: predict), first)
        _ = try second.repairMemo.result(changed, mask: [0, 0, 255, 0], predict: predict)
        _ = try Settings().repairMemo.result(changed, mask: [0, 0, 255, 0], predict: predict)
        XCTAssertEqual(calls, 4)
    }

    func testWhiteStrokeMarginsAreAbsoluteBoundedAndReversible() throws {
        var rows = [[Range<Int>]](repeating: [], count: 16)
        for y in 5..<11 { rows[y] = [0..<4, 11..<14] }
        let base = WhiteStencil(width: 16, height: 16, rows: rows, percent: 16)
        let wide = try base.adjusted(by: 2)
        XCTAssertEqual(wide.rows[4], [0..<6, 9..<16])
        let narrow = try wide.adjusted(by: -1)
        XCTAssertEqual(narrow.rows[7], [1..<3, 12..<13])
        XCTAssertTrue(narrow.rows[5].isEmpty)
        XCTAssertEqual(try narrow.adjusted(by: 0), base)
        XCTAssertEqual(try narrow.adjusted(by: 1), try base.adjusted(by: 1))
        XCTAssertThrowsError(try wide.adjusted(by: -2))
        let thin = WhiteStencil(width: 16, height: 16, rows: Array(repeating: [6..<7], count: 16), percent: 6)
        XCTAssertThrowsError(try thin.adjusted(by: -1))
        let heavy = WhiteStencil(width: 16, height: 16, rows: Array(repeating: [4..<12], count: 16), percent: 50)
        XCTAssertThrowsError(try heavy.adjusted(by: 2))
    }

    func testAIStrokeGuideRebuildsThinGapsAndRejectsMirroredBorders() throws {
        typealias Pixel = NaturalRepair.Pixel
        let background = Pixel(72, 114, 142, 255)
        let artifact = Pixel(217, 216, 212, 255)
        let n = 24
        var image = [Pixel](repeating: background, count: n * n)
        var mask = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in [2, 11, 12] { mask[y * n + x] = 255; image[y * n + x] = artifact }
        }
        let guide = try NaturalRepair.StrokeGuide(mask: mask, side: n, validX: 2..<n, validY: 0..<n)
        try guide.refine(&image, propagated: true)
        for y in 0..<n {
            XCTAssertEqual(image[y * n + 2], artifact)
            for x in [11, 12] { XCTAssertEqual(image[y * n + x], background) }
        }
        for i in image.indices where mask[i] == 0 { XCTAssertEqual(image[i], background) }
    }

    func testAIProtectsFlatCornersWithoutClippingTexture() throws {
        typealias Pixel = NaturalRepair.Pixel
        let flat = Pixel(129, 83, 39, 255)
        let mark = Pixel(255, 255, 255, 255)
        var colors = [Pixel](repeating: flat, count: 65)
        colors[0] = mark
        let samples = Array(1...64)
        let field = try XCTUnwrap(NaturalRepair.FlatField(context: colors, samples: samples))
        XCTAssertEqual(field.constrain(mark), Pixel(131, 85, 41, 255))
        XCTAssertEqual(field.constrain(Pixel(130, 82, 38, 255)), Pixel(130, 82, 38, 255))
        XCTAssertNil(NaturalRepair.FlatField(context: colors, samples: [1, 2, 3]))
        colors[32] = Pixel(35, 217, 36, 255)
        XCTAssertNil(NaturalRepair.FlatField(context: colors, samples: samples))
    }

    func testRepeatedTextureRepairsOpaquePatternAndKeepsGapsAndAlpha() throws {
        let w = 224, h = 160
        let row = w * 4 + 12
        let region = RepairRegion(rect: CGRect(x: 0.375, y: 0.40, width: 0.25, height: 0.10))
        let mask = try RepairMask(width: w, height: h, regions: [region])
        var ground = [UInt8](repeating: 197, count: h * row)
        var selected: [Int] = []
        for y in 0..<h {
            for x in 0..<w {
                let offset = y*row + x*4
                let value: UInt8 = ((x/8 + y/8) % 2 == 0) ? 42 : 206
                ground[offset+3] = 255
                for c in 0..<3 {
                    ground[offset+c] = value + UInt8(c*5)
                    if mask.selected[y*w+x] != 0 { selected.append(offset+c) }
                }
            }
        }
        func refined(_ input: [UInt8]) throws -> [UInt8] {
            var pixels = input
            try pixels.withUnsafeMutableBufferPointer { buffer in
                try RepairTexture.refine(buffer.baseAddress!, row: row, alpha: true, mask: mask)
            }
            return pixels
        }
        var flat = ground
        for i in selected { flat[i] = 128 }
        let output = try refined(flat)
        let editable = Set(selected)
        let drift = output.indices.first { !editable.contains($0) && output[$0] != flat[$0] }
        XCTAssertNil(drift, "only marked colors may change, including padded rows")
        let error = selected.reduce(0) { $0 + abs(Int(output[$1]) - Int(ground[$1])) }
        XCTAssertLessThan(error, 22 * selected.count)
        var translucent = flat
        translucent[72*row + 81*4 + 3] = 127
        XCTAssertEqual(try refined(translucent), translucent)
        let blank = [UInt8](repeating: 255, count: h*row)
        XCTAssertEqual(try refined(blank), blank)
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

extension ImageTests {
    func testWallpaperRendersEveryPaperAndLayoutWithoutPreviewChrome() async throws {
        let red = try still(width: 160, height: 100)
        let blue = try still(width: 90, height: 170, blue: true)
        let inputs = [red, blue, red, blue]
        let original = try Data(contentsOf: red)
        var cfg = Settings(tool: .wallpaper, duration: 0)
        for i in 0..<4 {
            cfg.design.paper = Paper.allCases[i]
            cfg.design.backdrop = Backdrop.allCases[i % 3]
            cfg.design.size = WallpaperSize.allCases[i % 3]
            cfg.design.showDate = i > 0
            cfg.design.caption = i > 0 ? "好天气 · 2026" : ""
            let file = try await render(.wallpaper, Array(inputs.prefix(i+1)), cfg)
            let output = try ImageEngine.Photo(file)
            let (w, h) = cfg.design.pixels
            XCTAssertEqual([output.width, output.height], [w, h])
            XCTAssertEqual(file.pathExtension, "png")
            let image = try output.decode(edge: 0)
            let ctx = try ImageEngine.canvas(width: w, height: h, alpha: false)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            func value(_ x: Int, _ y: Int, _ c: Int) -> Int { Int(bytes[y * ctx.bytesPerRow + 4 * x + c]) }
            for (j, slot) in cfg.design.slots(i+1).enumerated() {
                let x = Int(slot.x * CGFloat(w)), y = Int(slot.y * CGFloat(h))
                let c = j.isMultiple(of: 2) ? 0 : 2
                XCTAssertGreaterThan(value(x, y, c), 210)
                XCTAssertLessThan(value(x, y, 2-c), 60)
            }
            if i == 0 {
                // The mock phone and clock may never get baked into the wallpaper.
                for y in stride(from: 0, to: h/4, by: 7) {
                    for x in stride(from: 0, to: w, by: 17) {
                        if value(x, y, 0) < 208 { return XCTFail("检测到异常的顶部覆盖层") }
                    }
                }
            }
        }
        XCTAssertEqual(try Data(contentsOf: red), original)
        XCTAssertThrowsError(try DesignRenderer.render(.wallpaper, inputs: inputs + [red], design: cfg.design, proof: false))
    }

    func testWatermarkPlacementOpacityAndOrientation() async throws {
        let url = try still(width: 512, height: 320, blue: true)
        let bytes = try Data(contentsOf: url)
        var options = Settings(tool: .watermark, duration: 0)
        options.design.text = "   "
        XCTAssertThrowsError(try options.validate(.watermark, duration: 0))
        options.design.text = "映匣 · photo"
        options.design.scale = 0.08
        var peaks: [UInt8] = []
        for mode in [MarkPlacement.right, .center, .tiled, .right] {
            options.design.placement = mode
            options.design.opacity = peaks.isEmpty ? 0.28 : 1
            let output = try await render(.watermark, [url], options)
            let image = try ImageEngine.Photo(output).decode(edge: 0)
            let ctx = try ImageEngine.canvas(width: 512, height: 320, alpha: true)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 320))
            let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            var high: UInt8 = 0, left = 512, right = 0, top = 320, bottom = 0
            for y in 0..<320 {
                for x in 0..<512 {
                    let red = pixels[y * ctx.bytesPerRow + 4 * x]
                    if red < 24 { continue }
                    high = max(red, high)
                    left = min(left, x); right = max(right, x)
                    top = min(top, y); bottom = max(bottom, y)
                }
            }
            XCTAssertGreaterThan(high, 35)
            peaks.append(high)
            if mode == .tiled {
                XCTAssertLessThan(top, 100)
                XCTAssertGreaterThan(bottom, 240)
            } else {
                XCTAssertGreaterThan(top, 250)
                if mode == .center { XCTAssertEqual((left + right)/2, 256, accuracy: 12) }
                else { XCTAssertGreaterThan(left, 280); XCTAssertLessThan(right, 510) }
            }
        }
        XCTAssertLessThan(peaks[0], peaks[3])
        let rotated = try still(width: 96, height: 64, orientation: 6)
        let result = try await render(.watermark, [rotated], options)
        let photo = try ImageEngine.Photo(result)
        XCTAssertEqual([photo.width, photo.height], [64, 96])
        XCTAssertNil(photo.info[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
