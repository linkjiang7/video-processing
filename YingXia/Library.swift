import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum Workspace {
    private static let fm = FileManager.default
    private static let root = fm.temporaryDirectory.appendingPathComponent("YingXia-session", isDirectory: true)

    static func beginSession() {
        // Only this app's own scratch directory. Originals are never moved.
        try? fm.removeItem(at: root)
    }

    static func makeFolder() throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func discard(_ folder: URL) {
        guard folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              UUID(uuidString: folder.lastPathComponent) != nil else { return }
        try? fm.removeItem(at: folder)
    }

    static func copy(_ url: URL, to folder: URL, index: Int) throws -> URL {
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
        let subfolder = folder.appendingPathComponent(String(index), isDirectory: true)
        try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let result = subfolder.appendingPathComponent(url.lastPathComponent)
        try fm.copyItem(at: url, to: result)
        guard fileSize(result) > 0 else { throw MediaError("选中的文件为空。") }
        return result
    }
}

private struct TransferredFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try retainFile($0.file) }
        FileRepresentation(importedContentType: .image) { try retainFile($0.file) }
    }
    private static func retainFile(_ source: URL) throws -> Self {
        let folder = try Workspace.makeFolder()
        do {
            let target = folder.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: target)
            return Self(url: target)
        } catch {
            Workspace.discard(folder)
            throw error
        }
    }
}

struct Selection {
    let folder: URL
    var urls: [URL]
    let duration: Double
    var bytes: Int64 { urls.reduce(0) { $0 + fileSize($1) } }

    static func load(tool: Tool, pair: Bool, items: [PhotosPickerItem] = [], files: [URL] = []) async throws -> Selection {
        let count = items.count + files.count
        let folder = try Workspace.makeFolder()
        do {
            if pair {
                guard count == 2 else { throw MediaError("请同时选中实况照片的 JPG 和 MOV 文件。") }
            } else if tool == .stitch {
                guard (2...30).contains(count) else { throw MediaError("请选择 2 至 30 张图片。") }
            } else if tool == .wallpaper {
                guard (1...4).contains(count) else { throw MediaError("请选择 1 至 4 张照片。") }
            } else if count != 1 {
                throw MediaError("这项工具一次处理一个文件。")
            }
            var urls: [URL] = []
            for item in items {
                try Task.checkCancellation()
                guard let transfer = try await item.loadTransferable(type: TransferredFile.self)
                else { throw MediaError("无法获取原片。请检查 iCloud 下载，或改从「文件」导入。") }
                defer { Workspace.discard(transfer.url.deletingLastPathComponent()) }
                let sub = folder.appendingPathComponent(String(urls.count), isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                let destination = sub.appendingPathComponent(transfer.url.lastPathComponent)
                try FileManager.default.moveItem(at: transfer.url, to: destination)
                urls.append(destination)
            }
            for file in files {
                try Task.checkCancellation()
                urls.append(try Workspace.copy(file, to: folder, index: urls.count))
            }
            var duration: Double = 0
            if pair {
                urls = try await LivePair.ordered(urls)
            } else if tool.category == .image {
                for url in urls {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          CGImageSourceGetCount(source) > 0 else {
                        throw MediaError("无法读取图片「\(url.lastPathComponent)」。")
                    }
                }
            } else {
                let asset = AVURLAsset(url: urls[0])
                duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0, duration < 1_000_000_000 else {
                    throw MediaError("无法读取媒体时长。")
                }
                if tool == .live && duration < 0.4999 {
                    throw MediaError("实况照片需要至少 0.5 秒的画面，请选择长一点的视频。")
                }
                let type: AVMediaType = tool.category == .audio ? .audio : .video
                guard try await !asset.loadTracks(withMediaType: type).isEmpty else {
                    throw MediaError(type == .audio ? "没有找到音轨。" : "没有找到视频画面。")
                }
            }
            try Task.checkCancellation()
            return Selection(folder: folder, urls: urls, duration: duration)
        } catch {
            Workspace.discard(folder)
            throw error
        }
    }
}

enum LivePair {
    static func ordered(_ files: [URL]) async throws -> [URL] {
        guard files.count == 2,
              let photo = files.first(where: { ["jpg", "jpeg", "heic"].contains($0.pathExtension.lowercased()) }),
              let video = files.first(where: { $0.pathExtension.lowercased() == "mov" }) else {
            throw MediaError("请先解压实况包，再同时选择一张 JPG 或 HEIC 和一段 MOV。")
        }
        let asset = AVURLAsset(url: video)
        let tags = try await asset.load(.metadata)
        let identifier = tags.first {
            $0.identifier == .quickTimeMetadataContentIdentifier || ($0.key as? String) == VideoLivePhoto.identifierKey
        }
        guard let id = try await identifier?.load(.stringValue), !id.isEmpty else {
            throw MediaError("MOV 缺少实况配对标识。可用「从视频制作」重新生成。")
        }
        if let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let maker = props[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any],
           let key = maker["17"] as? String, key != id {
            throw MediaError("照片和视频的实况标识不一致，请从同一组文件中选择。")
        }
        return [photo, video]
    }

    static func preview(_ files: [URL]) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            let callback = LiveCallback(continuation)
            PHLivePhoto.request(withResourceFileURLs: files, placeholderImage: nil,
                                targetSize: .zero, contentMode: .aspectFit) { photo, info in
                callback.receive(photo, info)
            }
        }
    }

    private final class LiveCallback: @unchecked Sendable {
        private let lock = NSLock()
        private var completion: CheckedContinuation<PHLivePhoto, Error>?
        init(_ completion: CheckedContinuation<PHLivePhoto, Error>) { self.completion = completion }
        func receive(_ photo: PHLivePhoto?, _ info: [AnyHashable: Any]) {
            let error = info[PHLivePhotoInfoErrorKey] as? Error
            let cancelled = info[PHLivePhotoInfoCancelledKey] as? Bool == true
            if !cancelled && error == nil && info[PHLivePhotoInfoIsDegradedKey] as? Bool == true { return }
            lock.lock()
            let callback = completion
            completion = nil
            lock.unlock()
            if cancelled { callback?.resume(throwing: CancellationError()) }
            else if let error { callback?.resume(throwing: error) }
            else if let photo { callback?.resume(returning: photo) }
            else { callback?.resume(throwing: MediaError("系统未识别这组实况文件，请核对来源。")) }
        }
    }
}

enum Library {
    static func save(_ product: Product) async throws {
        guard !product.tool.producesAudio else { throw MediaError("音频请保存到「文件」。") }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaError("没有添加照片的权限。请在系统设置中允许映匣添加照片，或选择保存到「文件」。")
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let isMovie = product.tool.category == .video && ![Tool.live, .gif].contains(product.tool)
            request.addResource(with: isMovie ? .video : .photo, fileURL: product.files[0], options: nil)
            if product.tool == .live {
                request.addResource(with: .pairedVideo, fileURL: product.files[1], options: nil)
            }
        }
    }
}

enum Processor {
    static func process(_ tool: Tool, selection: Selection, options: Settings, pair: Bool,
                        progress: @escaping ProgressReport) async throws -> Product {
        let folder = try Workspace.makeFolder()
        do {
            let job = Job(tool: tool, inputs: selection.urls, folder: folder, options: options)
            var files: [URL]
            if pair {
                let pairFiles = try await LivePair.ordered(job.inputs)
                files = try pairFiles.map { source in
                    let file = job.output(source.pathExtension.lowercased())
                    try FileManager.default.copyItem(at: source, to: file)
                    return file
                }
            } else {
                try options.validate(tool, duration: selection.duration)
                switch tool {
                case .convert, .shrink, .stitch, .privacy, .gif, .repairImage, .wallpaper, .watermark:
                    files = try await ImageEngine.run(job, progress: progress)
                case .audio, .trim, .extract:
                    files = try await AudioEngine.run(job, progress: progress)
                case .live, .reverse, .rotate, .speed, .videozip, .repairVideo:
                    files = try await VideoEngine.run(job, progress: progress)
                }
            }
            guard files.count == (tool == .live ? 2 : 1), files.allSatisfy({ fileSize($0) > 0 }) else {
                throw MediaError("没有生成完整的文件，请检查可用空间后重试。")
            }
            if tool == .live {
                files = try await LivePair.ordered(files)
                _ = try await LivePair.preview(files)
            }
            try Task.checkCancellation()
            return Product(tool: tool, files: files, bytes: files.reduce(0) { $0 + fileSize($1) },
                           sourceSize: selection.bytes,
                           repairCheckpoints: tool == .repairVideo ? options.repairCheckpoints : [])
        } catch {
            Workspace.discard(folder)
            throw error
        }
    }
}
