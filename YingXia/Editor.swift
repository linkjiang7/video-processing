import SwiftUI
import PhotosUI
import AVKit
import UniformTypeIdentifiers

struct Editor: View {
    let tool: Tool
    @EnvironmentObject private var history: History
    @State private var pair = false
    @State private var showingFiles = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var selection: Selection?
    @State private var options = Settings()
    @State private var player: AVPlayer?
    @State private var processing: Task<Void, Never>?
    @State private var operation: UUID?
    @State private var progress: Double?
    @State private var problem: String?
    @State private var result: Product?

    private var busy: Bool { operation != nil }
    private var isImage: Bool { tool.category == .image }
    private var multi: Bool { tool == .stitch || pair }
    private var fileTypes: [UTType] {
        if pair { return [.jpeg, .heic, .quickTimeMovie] }
        switch tool.category {
        case .audio: return [.audio]
        case .image: return [.image]
        default: return [.movie]
        }
    }

    var body: some View {
        Form {
            if tool == .live {
                Section {
                    Picker("选择来源", selection: $pair) {
                        Text("从视频制作").tag(false)
                        Text("导入已有配对").tag(true)
                    }.pickerStyle(.segmented)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let selection {
                if tool.repairs {
                    RepairPanel(url: selection.urls[0], duration: selection.duration, options: $options)
                        .id(selection.urls[0])
                }
                sourceSection(selection)
                if !pair {
                    OptionsPanel(tool: tool, options: $options, duration: selection.duration,
                                 seek: seek, play: play)
                }
            } else {
                chooser
            }
        }
        .disabled(busy)
        .navigationTitle(tool.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if busy || selection != nil { controlBar }
        }
        #if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
        .task {
            guard let sample = VideoFixture.requestedRepair, tool == sample.tool, selection == nil else { return }
            do {
                let scratch = try Workspace.makeFolder()
                if sample == .photo {
                    load(files: [try VideoFixture.makeStamp(in: scratch)])
                } else {
                    let movie = try await VideoFixture.make(in: scratch, moveStripe: true, whiteLetters: sample == .letters)
                    load(files: [movie])
                }
            } catch { show(error) }
        }
        #endif
        .onChange(of: pair) { reset() }
        .onChange(of: picked) { _, items in
            if !items.isEmpty { picked = []; load(items: items) }
        }
        .fileImporter(isPresented: $showingFiles, allowedContentTypes: fileTypes, allowsMultipleSelection: multi) { response in
            switch response {
            case .success(let urls): if !urls.isEmpty { load(files: urls) }
            case .failure(let error): show(error)
            }
        }
        .navigationDestination(item: $result) { item in ResultScreen(product: item) }
        .alert("未能完成", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .onDisappear {
            player?.pause()
            if result == nil {
                processing?.cancel()
                if !busy { reset() }
            }
        }
    }

    private var chooser: some View {
        Section {
            VStack(spacing: 16) {
                Image(systemName: pair ? "livephoto" : tool.symbol)
                    .font(.system(size: 40, weight: .medium)).foregroundStyle(tool.category.tint)
                    .frame(width: 92, height: 92)
                    .background(tool.category.tint.opacity(0.1), in: Circle())
                Text(instruction).font(.headline).multilineTextAlignment(.center)
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineSpacing(4)
                if tool.category != .audio && !pair {
                    PhotosPicker(selection: $picked, maxSelectionCount: multi ? 30 : 1,
                                 selectionBehavior: .ordered, matching: isImage ? .images : .videos,
                                 preferredItemEncoding: .current) {
                        Label("从相册选择", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("pick.photos")
                }
                Button { showingFiles = true } label: {
                    Label("从「文件」导入", systemImage: "folder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                .accessibilityIdentifier("pick.files")
            }
            .padding(.vertical, 28).frame(maxWidth: .infinity)
        } footer: {
            Label("映匣不会上传所选文件", systemImage: "checkmark.shield")
        }
    }

    private var instruction: String {
        if pair { return "选择一组实况文件" }
        if tool == .stitch { return "依次选择 2 至 30 张图片" }
        if tool.category == .image { return "选择一张图片" }
        if tool.category == .video { return "选择一段视频" }
        return "选择一段音频"
    }
    private var note: String {
        if pair { return "将电脑导出的实况 ZIP 存到「文件」并轻点解压。打开文件夹，同时选中 JPG 和 MOV。" }
        if tool.repairs { return "请仅处理自己拥有或已获授权的素材。适合简单背景上的小水印，复杂纹理可能留痕。结果会另存，原文件不受影响。" }
        if tool == .privacy { return "导出副本会移除定位、相机和拍摄时间等元数据。请另行检查画面中的人脸、地址和文字。" }
        if tool == .live { return "截取 0.5 至 3 秒，选择静态封面。生成后可长按预览，确认后存入相册。" }
        if tool == .stitch { return "导入后可以调整顺序、方向和图片间距。" }
        if tool == .gif { return "选取最多 60 秒的片段。较短的片段更方便分享。" }
        if tool == .convert { return "格式转换输出单张静态图片，动图只取第一帧。" }
        return tool.hint
    }

    @ViewBuilder private func sourceSection(_ source: Selection) -> some View {
        Section {
            if tool == .stitch {
                ForEach(Array(source.urls.enumerated()), id: \.element) { idx, url in
                    HStack {
                        StillPreview(url: url, edge: 180).frame(width: 48, height: 48)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { selection?.urls.swapAt(idx, idx - 1) } label: {
                            Image(systemName: "arrow.up").padding(5)
                        }.disabled(idx == 0).accessibilityLabel("上移")
                        Button { selection?.urls.swapAt(idx, idx + 1) } label: {
                            Image(systemName: "arrow.down").padding(5)
                        }.disabled(idx + 1 == source.urls.count).accessibilityLabel("下移")
                    }.buttonStyle(.borderless)
                }
            } else {
                if !tool.repairs && (isImage || pair) {
                    StillPreview(url: source.urls[0], edge: 1080)
                        .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 248)
                } else if let player {
                    MediaPlayerView(player: player, audio: tool.category == .audio)
                }
                ForEach(source.urls, id: \.self) { url in
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.subheadline)
                }
            }
            Button("重新选择") { reset() }
        } header: {
            HStack {
                Text(pair ? "实况文件" : "已选素材")
                Spacer()
                Text(sizeString(source.bytes))
            }
        } footer: {
            if pair { Text("系统识别配对成功后，可以长按预览实况效果。") }
        }
    }

    private var controlBar: some View {
        VStack(spacing: 10) {
            if busy {
                HStack {
                    if let progress {
                        ProgressView(value: progress)
                        Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                    } else {
                        ProgressView()
                        Text("正在导入…")
                        Spacer()
                    }
                    Button("取消", role: .cancel) { processing?.cancel() }
                }
                Text("请保持映匣在前台").font(.footnote).foregroundStyle(.secondary)
            } else {
                Button(action: process) {
                    Label(pair ? "验证与预览" : "开始处理", systemImage: pair ? "livephoto" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(tool.repairs && (options.repairs.isEmpty || options.repairs.contains(where: \.needsInk)))
                .accessibilityIdentifier("process")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
    }

    private func load(items: [PhotosPickerItem] = [], files: [URL] = []) {
        guard !busy else { return }
        operation = UUID()
        progress = nil
        processing = Task { @MainActor in
            defer { processing = nil; operation = nil }
            do {
                let loaded = try await Selection.load(tool: tool, pair: pair, items: items, files: files)
                if Task.isCancelled { Workspace.discard(loaded.folder); return }
                selection = loaded
                options = Settings(tool: tool, duration: loaded.duration)
                if loaded.duration > 0 && !tool.repairs {
                    player = AVPlayer(url: loaded.urls[0])
                    if tool == .live { seek(options.cover) }
                }
            } catch { show(error) }
        }
    }

    private func seek(_ time: Double) {
        player?.pause()
        player?.currentItem?.forwardPlaybackEndTime = .invalid
        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func play() {
        guard let player else { return }
        seek(options.start)
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: options.end, preferredTimescale: 600)
        player.play()
    }

    private func process() {
        guard let selection, !busy else { return }
        player?.pause()
        let id = UUID()
        operation = id
        progress = 0
        processing = Task { @MainActor in
            defer { processing = nil; operation = nil; progress = nil }
            do {
                let product = try await Processor.process(tool, selection: selection, options: options, pair: pair) { value in
                    Task { @MainActor in
                        if operation == id { progress = min(1, max(progress ?? 0, value)) }
                    }
                }
                if Task.isCancelled { Workspace.discard(product.folder); return }
                history.add(product)
                result = product
            } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        guard !(error is CancellationError), (error as NSError).code != NSUserCancelledError,
              processing?.isCancelled != true else { return }
        problem = error.localizedDescription
    }

    private func reset() {
        player?.pause()
        player = nil
        if let selection { Workspace.discard(selection.folder) }
        selection = nil
        options = Settings()
    }
}
