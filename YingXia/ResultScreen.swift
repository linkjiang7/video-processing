import SwiftUI
import AVKit
import PhotosUI
import QuickLook
import ImageIO

struct StillPreview: View {
    let url: URL
    let edge: Int
    @State private var thumb: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let thumb { Image(uiImage: thumb).resizable().scaledToFit() }
            else if failed { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .task(id: url) {
            failed = false
            thumb = nil
            let image = await Self.decode(url, edge)
            if !Task.isCancelled { thumb = image; failed = image == nil }
        }
    }

    nonisolated private static func decode(_ url: URL, _ edge: Int) async -> UIImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: edge
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct MediaPlayerView: View {
    let player: AVPlayer
    let audio: Bool
    @State private var playing = false
    var body: some View {
        if audio {
            VStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 45)).foregroundStyle(Category.audio.tint)
                Button {
                    if playing { player.pause() }
                    else {
                        if let item = player.currentItem, item.currentTime() >= item.duration {
                            player.seek(to: .zero)
                        }
                        player.play()
                    }
                } label: {
                    Label(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.bordered)
            }
            .padding().frame(maxWidth: .infinity)
            .onReceive(player.publisher(for: \.timeControlStatus)) { playing = $0 != .paused }
        } else {
            VideoPlayer(player: player).frame(height: 234).clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// Read the real encoded frames so review still works after the input was discarded.
struct RepairedFrame {
    let image: CGImage
    let time: Double

    static func read(url: URL, time: Double) async throws -> Self {
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let target = CMTime(seconds: time, preferredTimescale: 60_000)
        let frame = try await generator.image(at: target)
        try Task.checkCancellation()
        return Self(image: frame.image, time: frame.actualTime.seconds)
    }
}

private struct RepairReview: View {
    let url: URL
    let times: [Double]
    let player: AVPlayer
    @State private var index = 0
    @State private var frame: RepairedFrame?
    @State private var failed = false
    @State private var playback = false

    var body: some View {
        VStack(spacing: 10) {
            if playback {
                MediaPlayerView(player: player, audio: false)
                    .onAppear { player.play() }
                Button("返回修补帧") { player.pause(); playback = false }
                    .accessibilityIdentifier("repair.return")
            } else {
                Group {
                    if let frame {
                        Image(frame.image, scale: 1, orientation: .up, label: Text("导出视频修补帧"))
                            .resizable().scaledToFit()
                            .accessibilityIdentifier("repair.outputFrame")
                    } else if failed {
                        Text("这一帧暂时无法预览，请播放导出视频检查。")
                            .foregroundStyle(.secondary).font(.callout)
                    } else {
                        ProgressView("读取导出视频…")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .task(id: index) {
                    let point = index
                    failed = false
                    frame = nil
                    do {
                        let sample = try await RepairedFrame.read(url: url, time: times[point])
                        if !Task.isCancelled && index == point { frame = sample }
                    } catch {
                        if !Task.isCancelled && index == point { failed = true }
                    }
                }
                HStack {
                    if times.count > 1 {
                        Button { index -= 1 } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("上一处修补").disabled(index == 0)
                    }
                    VStack(spacing: 3) {
                        Text(times.count == 1 ? "导出视频修补帧" : "修补帧 \(index + 1) / \(times.count)")
                        Text(clockString(frame?.time ?? times[index])).monospacedDigit().foregroundStyle(.secondary)
                    }.font(.caption)
                    if times.count > 1 {
                        Button { index += 1 } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("下一处修补").disabled(index + 1 >= times.count)
                    }
                    Spacer()
                    Button {
                        player.seek(to: .zero)
                        playback = true
                    } label: {
                        Label("播放视频", systemImage: "play.fill")
                    }.accessibilityIdentifier("repair.play")
                }.buttonStyle(.bordered).font(.subheadline)
            }
        }
    }
}

private struct MotionView: UIViewRepresentable {
    let live: PHLivePhoto
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = live
        return view
    }
    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== live { view.livePhoto = live }
    }
    static func dismantleUIView(_ view: PHLivePhotoView, coordinator: ()) {
        view.stopPlayback()
        view.livePhoto = nil
    }
}

private struct FileExporter: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: files, asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

private struct SharePanel: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ResultScreen: View {
    let product: Product
    var saveOnOpen = false
    @State private var attemptedAlbumSave = false
    @State private var player: AVPlayer?
    @State private var motion: PHLivePhoto?
    @State private var showFiles = false
    @State private var showShare = false
    @State private var quickLook: URL?
    @State private var saving = false
    @State private var saved = false
    @State private var problem: String?
    private var tool: Tool { product.tool }
    private var file: URL { product.files[0] }
    private var isStatic: Bool { tool.category == .image || tool == .gif }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                preview
                VStack(spacing: 8) {
                    Text(tool.rawValue).font(.title2.bold())
                    Text(product.files.map { $0.pathExtension.uppercased() }.joined(separator: " + ")
                         + "  ·  " + sizeString(product.bytes))
                        .foregroundStyle(.secondary).font(.subheadline)
                    if let savings = product.savings {
                        Text("比原文件小 \(savings)%").font(.subheadline.bold()).foregroundStyle(.green)
                    } else if tool == .videozip || tool == .shrink {
                        Text("原文件已较小，换用更低的体积上限可继续压缩。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 12) {
                    if !tool.producesAudio {
                        Button(action: save) {
                            Label(saved ? "已保存到相册" : (saving ? "保存中…" : "保存到相册"),
                                  systemImage: saved ? "checkmark.circle" : "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).disabled(saved || saving)
                    }
                    Button { showFiles = true } label: {
                        Label("保存到「文件」", systemImage: "folder").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                    Button { showShare = true } label: {
                        Label("分享", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                }.controlSize(.large)
                Text(tool == .live ? "直接存入相册会生成一张实况照片。导出到「文件」会保留照片和视频两个文件。"
                     : "请保存或分享需要保留的结果。下次启动时会清理临时文件。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 640).padding(20).frame(maxWidth: .infinity)
        }
        .background(Color.paper).navigationTitle("处理完成").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFiles) { FileExporter(files: product.files) }
        .sheet(isPresented: $showShare) { SharePanel(files: product.files) }
        .quickLookPreview($quickLook)
        .task(id: product.id) {
            if saveOnOpen && !attemptedAlbumSave && !saving && !saved {
                attemptedAlbumSave = true
                save()
            }
            if tool == .live {
                do { motion = try await LivePair.preview(product.files) }
                catch { if !Task.isCancelled { problem = error.localizedDescription } }
            } else if !isStatic {
                player = AVPlayer(url: file)
            }
        }
        .onDisappear { player?.pause() }
        .alert("操作未完成", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    @ViewBuilder private var preview: some View {
        if tool == .live {
            if let motion {
                MotionView(live: motion).frame(height: 284)
                Label("长按画面播放实况", systemImage: "livephoto").foregroundStyle(.secondary).font(.footnote)
            } else {
                StillPreview(url: file, edge: 1200).frame(maxHeight: 284)
            }
        } else if isStatic {
            Button { quickLook = file } label: {
                VStack(spacing: 12) {
                    StillPreview(url: file, edge: 1440).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 300)
                    Label(tool == .gif ? "播放 GIF" : "查看完整图片", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote)
                }
            }.accessibilityIdentifier("result.still")
        } else if let player, tool == .repairVideo, !product.repairCheckpoints.isEmpty {
            RepairReview(url: file, times: product.repairCheckpoints, player: player)
        } else if let player {
            MediaPlayerView(player: player, audio: tool.producesAudio)
        }
    }

    private func save() {
        saving = true
        player?.pause()
        Task { @MainActor in
            defer { saving = false }
            do {
                try await Library.save(product)
                saved = true
            } catch { problem = error.localizedDescription }
        }
    }
}
