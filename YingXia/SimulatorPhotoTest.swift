#if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
import Photos
import SwiftUI

/// Only compiled on a disposable CI simulator. Never linked into a device build.
struct SimulatorPhotoTest: View {
    @State private var status = "Starting"
    @State private var started = false

    var body: some View {
        Text(status).accessibilityIdentifier("photo.test").task {
            guard !started else { return }
            started = true
            do {
                try await verify()
                status = "One playable Live Photo"
            } catch {
                status = "Failed: \(error.localizedDescription)"
                print("Photo test failed", error)
            }
        }
    }

    private func verify() async throws {
        // Request access from the test app itself, so XCUITest can handle the real system prompt.
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized else { throw MediaError("Photo access \(access.rawValue)") }
        let folder = try Workspace.makeFolder()
        defer { Workspace.discard(folder) }
        let movie = try await VideoFixture.make(in: folder, sound: true)
        let selection = try await Selection.load(tool: .live, pair: false, files: [movie])
        defer { Workspace.discard(selection.folder) }
        let options = Settings(tool: .live, duration: selection.duration)
        let product = try await Processor.process(.live, selection: selection, options: options, pair: false) { _ in }
        defer { Workspace.discard(product.folder) }
        func identifiers() -> Set<String> {
            let assets = PHAsset.fetchAssets(with: nil)
            return Set((0..<assets.count).map { assets.object(at: $0).localIdentifier })
        }
        let before = identifiers()
        try await Library.save(product)
        guard product.files.allSatisfy({ fileSize($0) > 0 }) else { throw MediaError("Source was removed") }
        var created = identifiers().subtracting(before)
        for _ in 0..<40 where created.isEmpty {
            try await Task.sleep(nanoseconds: 250_000_000)
            created = identifiers().subtracting(before)
        }
        guard created.count == 1,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: Array(created), options: nil).firstObject,
              asset.mediaType == .image, asset.mediaSubtypes.contains(.photoLive) else {
            throw MediaError("Expected one Live Photo, got \(created.count) new assets")
        }
        let resources = PHAssetResource.assetResources(for: asset).map(\.type)
        guard resources.contains(.photo), resources.contains(.pairedVideo) else {
            throw MediaError("Missing photo or paired video")
        }
        let playable = await withCheckedContinuation { continuation in
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestLivePhoto(for: asset, targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit, options: options) { photo, info in
                    if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                    continuation.resume(returning: photo != nil)
                }
        }
        guard playable else { throw MediaError("Could not read back the saved Live Photo") }
    }
}
#endif
