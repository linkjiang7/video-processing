import AVFoundation
import Photos
import XCTest
@testable import YingXia

final class LibraryTests: XCTestCase {
    private func scratch() throws -> URL {
        let url = try Workspace.makeFolder()
        addTeardownBlock { Workspace.discard(url) }
        return url
    }

    private func liveFiles(from source: URL) async throws -> [URL] {
        let options = Settings(tool: .live, duration: 2)
        let job = Job(tool: .live, inputs: [source], folder: try scratch(), options: options)
        return try await VideoEngine.run(job) { _ in }
    }

    func testLivePhotoCanBePreviewedAndReimportedInEitherOrder() async throws {
        let movie = try await VideoFixture.make(in: scratch(), sound: true, portrait: true)
        let files = try await liveFiles(from: movie)
        let original = try files.map { try Data(contentsOf: $0) }
        let source = try await Selection.load(tool: .live, pair: true, files: Array(files.reversed()))
        defer { Workspace.discard(source.folder) }
        XCTAssertEqual(source.urls.map(\.pathExtension), ["jpg", "mov"])
        let copy = try await Processor.process(.live, selection: source, options: Settings(), pair: true) { _ in }
        defer { Workspace.discard(copy.folder) }
        let photo = try await LivePair.preview(copy.files)
        XCTAssertGreaterThan(photo.size.height, photo.size.width)
        XCTAssertEqual(try copy.files.map { try Data(contentsOf: $0) }, original)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, original)
    }

    func testImportsDesktopLivePhotosInLandscapeAndPortrait() async throws {
        try await verifyPairImports(source: "desktop")
    }

    func testImportsAndroidLivePhotosInLandscapeAndPortrait() async throws {
        try await verifyPairImports(source: "android")
    }

    func testAndroidCoverTimesAndAudioAreReadableByAVFoundation() async throws {
        for (name, frame) in [("android-landscape", 45), ("android-portrait", 38)] {
            let url = try XCTUnwrap(Bundle(for: LibraryTests.self).url(forResource: name, withExtension: "mov"))
            let asset = AVURLAsset(url: url)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(audio.count, 1, name)
            let tracks = try await asset.loadTracks(withMediaType: .metadata)
            let metadata = try XCTUnwrap(tracks.first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: metadata, outputSettings: nil)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
            XCTAssertTrue(reader.canAdd(output))
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            let group = try XCTUnwrap(adaptor.nextTimedMetadataGroup())
            let item = try XCTUnwrap(group.items.first)
            XCTAssertEqual(item.key as? String, "com.apple.quicktime.still-image-time", name)
            let value = try await item.load(.numberValue)
            XCTAssertEqual(value?.intValue, -1, name)
            XCTAssertEqual(group.timeRange.start.seconds, Double(frame) / 30, accuracy: 0.002, name)
        }
    }

    private func verifyPairImports(source: String) async throws {
        // All pairs came from synthetic patterns and tones, without re-encoding.
        let bundle = Bundle(for: LibraryTests.self)
        for (name, expected) in [(source + "-landscape", CGSize(width: 640, height: 360)),
                                 (source + "-portrait", CGSize(width: 360, height: 640))] {
            let original = try ["jpg", "mov"].map { ext in
                try XCTUnwrap(bundle.url(forResource: name, withExtension: ext))
            }
            let selection = try await Selection.load(tool: .live, pair: true, files: Array(original.reversed()))
            defer { Workspace.discard(selection.folder) }
            let product = try await Processor.process(.live, selection: selection, options: Settings(), pair: true) { _ in }
            defer { Workspace.discard(product.folder) }
            let livePhoto = try await LivePair.preview(product.files)
            XCTAssertEqual(livePhoto.size, expected, name)
            XCTAssertEqual(try product.files.map { try Data(contentsOf: $0) },
                           try original.map { try Data(contentsOf: $0) }, name)
        }
    }

    func testMixedLiveIdentifiersAndMissingFilesAreRejected() async throws {
        let movie = try await VideoFixture.make(in: scratch())
        let a = try await liveFiles(from: movie)
        let b = try await liveFiles(from: movie)
        for pair in [[a[0], b[1]], [a[0], b[0]], [a[0]], []] {
            do {
                _ = try await LivePair.ordered(pair)
                XCTFail("来自不同实况或不完整的文件组应拒绝导入。")
            } catch is MediaError {}
        }
    }

    func testFilesWithIdenticalNamesDoNotOverwriteOneAnother() throws {
        let folder = try scratch()
        let paths = try [scratch(), scratch()].map { $0.appendingPathComponent("同名照片.jpg") }
        for (i, url) in paths.enumerated() {
            try Data([UInt8(i)]).write(to: url)
            let copy = try Workspace.copy(url, to: folder, index: i)
            XCTAssertEqual(try Data(contentsOf: copy), Data([UInt8(i)]))
        }
        Workspace.discard(folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(paths.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    func testSourceRemainsAvailableAfterRejectedInput() async throws {
        let invalid = try scratch().appendingPathComponent("bad.jpg")
        try Data([0, 1, 2]).write(to: invalid)
        do {
            _ = try await Selection.load(tool: .convert, pair: false, files: [invalid])
            XCTFail("不能把无效图片作为有效输入。")
        } catch is MediaError {}
        XCTAssertEqual(try Data(contentsOf: invalid), Data([0, 1, 2]))
    }
}
