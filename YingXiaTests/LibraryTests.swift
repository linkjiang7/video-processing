import Photos
import XCTest
@testable import YingXia

final class LibraryTests: XCTestCase {
    #if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
    // Enabled only in a disposable GitHub-hosted simulator. The shipping target has add-only access.
    func testSavingCreatesOnePlayableLivePhotoInDisposableSimulator() async throws {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
              PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized else {
            return XCTFail("未能在临时模拟器中配置照片权限。")
        }
        let original = try await VideoFixture.make(in: scratch(), sound: true)
        let selected = try await Selection.load(tool: .live, pair: false, files: [original])
        defer { Workspace.discard(selected.folder) }
        let options = Settings(tool: .live, duration: selected.duration)
        let product = try await Processor.process(.live, selection: selected, options: options, pair: false) { _ in }
        defer { Workspace.discard(product.folder) }
        func identifiers() -> Set<String> {
            let assets = PHAsset.fetchAssets(with: nil)
            var ids = Set<String>()
            for index in 0..<assets.count { ids.insert(assets.object(at: index).localIdentifier) }
            return ids
        }
        let before = identifiers()
        try await Library.save(product)
        var created = identifiers().subtracting(before)
        for _ in 0..<20 where created.isEmpty {
            try await Task.sleep(nanoseconds: 250_000_000)
            created = identifiers().subtracting(before)
        }
        XCTAssertEqual(created.count, 1)
        let result = PHAsset.fetchAssets(withLocalIdentifiers: Array(created), options: nil)
        let asset = try XCTUnwrap(result.firstObject)
        XCTAssertEqual(asset.mediaType, .image)
        XCTAssertTrue(asset.mediaSubtypes.contains(.photoLive))
        let resources = PHAssetResource.assetResources(for: asset).map(\.type)
        XCTAssertTrue(resources.contains(.photo))
        XCTAssertTrue(resources.contains(.pairedVideo))
        XCTAssertTrue(product.files.allSatisfy { fileSize($0) > 0 })
    }
    #endif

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
