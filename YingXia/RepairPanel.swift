import SwiftUI
import AVFoundation

private enum RepairMode { case box, brush, adjust, pan }
private enum RepairDisplay { case edit, original, result }

private struct RepairFrame {
    let image: CGImage
    let time: Double
    let fps: Double

    static func load(url: URL, time: Double, video: Bool) async throws -> Self {
        if !video {
            let image = try ImageEngine.Photo(url).decode(edge: 1440)
            return Self(image: image, time: 0, fps: 30)
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError("没有可以预览的视频轨道。")
        }
        let nominal = Double(try await track.load(.nominalFrameRate))
        let fps = nominal.isFinite && nominal > 0 ? max(1, min(60, nominal.rounded())) : 30
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1440, height: 1440)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let target = CMTime(seconds: time, preferredTimescale: 60_000)
        let image: CGImage
        do {
            image = try await generator.image(at: target).image
        } catch {
            try Task.checkCancellation()
            // At a gap or at the very last presentation tick, allow the closest frame.
            generator.requestedTimeToleranceBefore = .positiveInfinity
            generator.requestedTimeToleranceAfter = .positiveInfinity
            image = try await generator.image(at: target).image
        }
        return Self(image: image, time: time, fps: fps)
    }
}

private struct PreviewRequest: Equatable {
    let time: Double?
    let enabled: Bool
    let regions: [RepairRegion]
    let alpha: Bool
}

private struct RepairSnapshot {
    let regions: [RepairRegion]
    let focus: UUID?
    let time: Double
}

struct RepairPanel: View {
    let url: URL
    let duration: Double
    @Binding var options: Settings
    @State private var frame: RepairFrame?
    @State private var result: CGImage?
    @State private var time: Double = 0
    @State private var mode: RepairMode = .box
    @State private var display: RepairDisplay = .edit
    @State private var brushSize: Double = 5
    @State private var focus: UUID?
    @State private var zoom: CGFloat = 1
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var past: [RepairSnapshot] = []
    @State private var future: [RepairSnapshot] = []
    @State private var loadError: String?
    @State private var previewError: String?
    @State private var hint: String?

    private var video: Bool { duration > 0 }
    private var limit: Int { video ? 12 : 48 }
    private var rate: Double { frame?.fps ?? 30 }
    private var lastTick: Double { max(0, ceil(duration * rate - 0.0000001) - 1) }
    private var tick: Double { (time * rate).rounded() }
    private var selected: RepairRegion? { options.repairs.first { $0.id == focus } }
    private var shown: [RepairRegion] {
        video ? options.repairs.filter { $0.active(at: time) } : options.repairs
    }
    private var request: PreviewRequest {
        PreviewRequest(time: frame?.time == time ? time : nil, enabled: display == .result,
                       regions: shown, alpha: !video && options.imageFormat == "png")
    }
    private var snapshot: RepairSnapshot {
        RepairSnapshot(regions: options.repairs, focus: focus, time: time)
    }

    var body: some View {
        Section {
            VStack(spacing: 12) {
                Picker("对比", selection: $display) {
                    Text("编辑").tag(RepairDisplay.edit)
                    Text("原图").tag(RepairDisplay.original)
                    Text("修补预览").tag(RepairDisplay.result)
                }.pickerStyle(.segmented)
                stage
                if video { timeline }
                if display == .edit {
                    controls
                } else if display == .result {
                    if let previewError {
                        Text(previewError).foregroundStyle(.red)
                    } else {
                        Text(shown.isEmpty ? "当前画面没有选区。" : "缩略图预览，导出后的细节可能略有差异。")
                            .foregroundStyle(.secondary)
                    }
                }
                if let hint { Text(hint).foregroundStyle(.secondary) }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .task(id: time) { await loadFrame(at: time) }
            .task(id: request) { await updatePreview(request) }
            if !options.repairs.isEmpty {
                selection
            }
        } header: {
            HStack {
                Text(video ? "画面与时间段" : "修补选区")
                Spacer()
                Text("\(options.repairs.count) / \(limit)").monospacedDigit()
            }
        } footer: {
            Text(video
                 ? "导出整段视频。每个选框独立生效，水印换位置时可分段调整。不会自动跟踪。"
                 : "框住或涂满水印，向外多留一点边缘。优先选择简单背景，复杂纹理可能留痕。动图只导出首帧。")
        }
    }

    @ViewBuilder private var stage: some View {
        if let frame {
            let previewing = display == .result && !shown.isEmpty
            let image = previewing ? result ?? frame.image : frame.image
            let waiting = frame.time != time || (previewing && result == nil && previewError == nil)
            RepairCanvas(image: image, regions: display == .edit ? shown : [],
                         focus: focus, mode: mode, radius: CGFloat(brushSize) / 200,
                         zoom: zoom, center: $center, duration: duration,
                         didFinish: finish, message: { hint = $0 })
                .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 335)
                .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 9))
                .allowsHitTesting(display == .edit && !waiting && loadError == nil)
                .overlay {
                    if waiting && loadError == nil {
                        ProgressView().padding(10).background(.thinMaterial, in: Circle())
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("修补画面")
                .accessibilityIdentifier("repair.canvas")
        } else if loadError == nil {
            ProgressView().frame(height: 158)
        }
        if let loadError { Text(loadError).foregroundStyle(.red) }
    }

    private var controls: some View {
        VStack(spacing: 9) {
            Picker("操作", selection: $mode) {
                Text("框选").tag(RepairMode.box)
                if !video { Text("画笔").tag(RepairMode.brush) }
                Text("调整").tag(RepairMode.adjust)
                if zoom > 1 { Text("平移").tag(RepairMode.pan) }
            }.pickerStyle(.segmented)
            if mode == .brush {
                HStack {
                    Text("笔宽 \(Int(brushSize))%").monospacedDigit()
                    Slider(value: $brushSize, in: 1...20, step: 1).accessibilityLabel("笔宽")
                }
            }
            HStack(spacing: 9) {
                Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(past.isEmpty).accessibilityLabel("撤销").accessibilityIdentifier("repair.undo")
                Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(future.isEmpty).accessibilityLabel("重做").accessibilityIdentifier("repair.redo")
                Spacer()
                ForEach([1, 2, 4], id: \.self) { factor in
                    Button("\(factor)×") {
                        if factor == 1 {
                            center = CGPoint(x: 0.5, y: 0.5)
                            if mode == .pan { mode = .box }
                        } else if let region = selected, !region.isBrush {
                            center = CGPoint(x: region.rect.midX, y: region.rect.midY)
                        }
                        zoom = CGFloat(factor)
                    }.disabled(zoom == CGFloat(factor))
                }
            }
            Text(instruction).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var instruction: String {
        switch mode {
        case .box: return "在画面上拖出矩形。若要修改已有选框，请切换到「调整」。"
        case .brush: return "在需要修补的地方涂抹。每次抬手保存一笔。"
        case .adjust: return "拖动画面移动所选区域，拖动矩形四角调整大小。"
        case .pan: return "拖动查看放大的画面。切换回框选或调整后即可继续编辑。"
        }
    }

    private var timeline: some View {
        VStack(spacing: 4) {
            HStack {
                Button { seek(tick - 1) } label: { Image(systemName: "backward.frame") }
                    .disabled(tick <= 0).accessibilityLabel("上一帧")
                Slider(value: Binding(get: { min(tick, max(1, lastTick)) }, set: { seek($0) }),
                       in: 0...max(1, lastTick), step: 1)
                    .disabled(lastTick < 1).accessibilityLabel("视频位置")
                Button { seek(tick + 1) } label: { Image(systemName: "forward.frame") }
                    .disabled(tick >= lastTick).accessibilityLabel("下一帧")
            }
            HStack {
                Text("\(clockString(time)) / \(clockString(duration))").monospacedDigit()
                Spacer()
                Text("当前 \(shown.count) 个选框")
            }.foregroundStyle(.secondary)
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu {
                    ForEach(Array(options.repairs.enumerated()), id: \.element.id) { index, region in
                        Button(regionLabel(region, at: index)) { choose(region) }
                    }
                } label: {
                    Label(selectionTitle, systemImage: "list.bullet")
                        .lineLimit(1)
                }.accessibilityLabel("选择修补区域")
                Spacer()
                Button("删除", role: .destructive) { deleteSelected() }.disabled(selected == nil)
                Button("清空", role: .destructive) { commit([], focus: nil) }
            }
            if video, let selected {
                Text("\(clockString(selected.start))  –  \(clockString(selected.end))")
                    .monospacedDigit()
                HStack {
                    Button("设为开始") { setInterval(start: time) }.disabled(time >= selected.end)
                    Button("设为结束") { setInterval(end: time) }.disabled(time <= selected.start)
                    Button("全片") { setInterval(start: 0, end: duration) }
                }
                Button {
                    split(selected)
                } label: {
                    Label("从当前帧换位置", systemImage: "scissors").frame(maxWidth: .infinity)
                }
                .disabled(selected.split(at: time) == nil || options.repairs.count >= limit)
                .accessibilityIdentifier("repair.split")
                if !selected.active(at: time) {
                    Button("回到此选框的开始位置") { choose(selected) }
                }
            }
        }.buttonStyle(.bordered).font(.footnote)
    }

    private var selectionTitle: String {
        guard let index = options.repairs.firstIndex(where: { $0.id == focus }) else { return "选择区域" }
        return "\(options.repairs[index].isBrush ? "笔画" : "选框") \(index + 1)"
    }

    private func regionLabel(_ region: RepairRegion, at index: Int) -> String {
        let label = "\(region.isBrush ? "笔画" : "选框") \(index + 1)"
        return video ? "\(label) · \(clockString(region.start)) – \(clockString(region.end))" : label
    }

    private func choose(_ region: RepairRegion) {
        focus = region.id
        mode = .adjust
        display = .edit
        hint = nil
        if video && !region.active(at: time) { seek((region.start * rate).rounded()) }
        if zoom > 1 {
            center = region.points.first ?? CGPoint(x: region.rect.midX, y: region.rect.midY)
        }
    }

    private func finish(_ region: RepairRegion) {
        var next = options.repairs
        if let index = next.firstIndex(where: { $0.id == region.id }) {
            if next[index] == region { return }
            next[index] = region
        } else {
            guard next.count < limit else { hint = "最多可添加 \(limit) 个选区。"; return }
            next.append(region)
        }
        commit(next, focus: region.id)
    }

    private func setInterval(start: Double? = nil, end: Double? = nil) {
        guard var current = selected else { return }
        if let start { current.start = start }
        if let end { current.end = end }
        finish(current)
    }

    private func split(_ region: RepairRegion) {
        guard let index = options.repairs.firstIndex(where: { $0.id == region.id }),
              let (first, next) = region.split(at: time) else { return }
        var list = options.repairs
        list[index] = first
        list.insert(next, at: index + 1)
        commit(list, focus: next.id)
        mode = .adjust
        hint = "已分成两段。拖动新选框到水印的新位置，前面一段保持不变。"
    }

    private func deleteSelected() {
        let list = options.repairs.filter { $0.id != focus }
        let next = list.last(where: { !video || $0.active(at: time) }) ?? list.last
        commit(list, focus: next?.id)
        if let next, video && !next.active(at: time) { choose(next) }
    }

    private func commit(_ list: [RepairRegion], focus: UUID?) {
        do {
            if !list.isEmpty { try RepairRegion.validate(list, duration: video ? duration : nil) }
        } catch {
            hint = error.localizedDescription
            return
        }
        past.append(snapshot)
        if past.count > 48 { past.removeFirst() }
        future.removeAll()
        options.repairs = list
        self.focus = focus
        display = .edit
        if list.isEmpty && mode == .adjust { mode = .box }
        hint = nil
    }

    private func undo() {
        guard let previous = past.popLast() else { return }
        future.append(snapshot)
        restore(previous)
    }

    private func redo() {
        guard let next = future.popLast() else { return }
        past.append(snapshot)
        restore(next)
    }

    private func restore(_ state: RepairSnapshot) {
        options.repairs = state.regions
        focus = state.focus
        time = state.time
        display = .edit
        if state.regions.isEmpty && mode == .adjust { mode = .box }
        hint = nil
    }

    private func seek(_ index: Double) {
        hint = nil
        time = min(lastTick, max(0, index.rounded())) / rate
    }

    @MainActor private func loadFrame(at target: Double) async {
        loadError = nil
        do {
            if frame?.time == target { return }
            if frame != nil { try await Task.sleep(nanoseconds: 65_000_000) }
            let next = try await RepairFrame.load(url: url, time: target, video: video)
            try Task.checkCancellation()
            guard time == target else { return }
            result = nil
            frame = next
        } catch {
            if !Task.isCancelled { loadError = "预览失败。\(error.localizedDescription)" }
        }
    }

    @MainActor private func updatePreview(_ key: PreviewRequest) async {
        previewError = nil
        result = nil
        guard key.enabled, let frame, key.time == time, !key.regions.isEmpty else { return }
        do {
            let task = Task.detached(priority: .userInitiated) {
                try RepairPixels.render(frame.image, regions: key.regions, alpha: key.alpha)
            }
            let preview = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            if key == request { result = preview }
        } catch {
            if !Task.isCancelled { previewError = error.localizedDescription }
        }
    }
}

private struct RepairCanvas: View {
    let image: CGImage
    let regions: [RepairRegion]
    let focus: UUID?
    let mode: RepairMode
    let radius: CGFloat
    let zoom: CGFloat
    @Binding var center: CGPoint
    let duration: Double
    let didFinish: (RepairRegion) -> Void
    let message: (String) -> Void
    @State private var draft: RepairRegion?
    @State private var anchor: CGPoint?
    @State private var initialCenter: CGPoint?
    @State private var initialRegion: RepairRegion?

    private func limited(_ point: CGPoint, margin: CGFloat = 0) -> CGPoint {
        CGPoint(x: min(1 - margin, max(margin, point.x)), y: min(1 - margin, max(margin, point.y)))
    }

    private func viewport(_ size: CGSize) -> CGRect {
        let c = limited(center, margin: 0.5 / zoom)
        return CGRect(x: size.width * (0.5 - c.x * zoom), y: size.height * (0.5 - c.y * zoom),
                      width: size.width * zoom, height: size.height * zoom)
    }

    private func screen(_ p: CGPoint, _ area: CGRect) -> CGPoint {
        CGPoint(x: area.minX + p.x * area.width, y: area.minY + p.y * area.height)
    }

    private func unit(_ p: CGPoint, _ area: CGRect) -> CGPoint {
        limited(CGPoint(x: (p.x - area.minX) / max(1, area.width),
                        y: (p.y - area.minY) / max(1, area.height)))
    }

    private func corners(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let area = viewport(size)
                context.draw(Image(decorative: image, scale: 1), in: area)
                for region in regions where region.id != draft?.id {
                    draw(region, active: region.id == focus && draft == nil, area: area, context: &context)
                }
                if let draft { draw(draft, active: true, area: area, context: &context) }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { drag($0, size: proxy.size) }
                .onEnded { value in
                    defer { reset() }
                    guard let draft else { return }
                    if !draft.isBrush {
                        let area = viewport(proxy.size)
                        guard draft.rect.width * area.width >= 2, draft.rect.height * area.height >= 2 else {
                            message("请在水印上拖出一个矩形，可先放大画面。")
                            return
                        }
                    }
                    didFinish(draft)
                })
            .onChange(of: mode) { _, _ in reset() }
            .onChange(of: zoom) { _, _ in reset() }
            .onDisappear { reset() }
        }.clipped()
    }

    private func draw(_ region: RepairRegion, active: Bool, area: CGRect, context: inout GraphicsContext) {
        let tint = active ? Color.mint : Color.orange
        if let first = region.points.first {
            let width = max(2, CGFloat(2) * region.radius * min(area.width, area.height))
            let p = screen(first, area)
            if region.points.count == 1 {
                let r = CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width)
                context.fill(Path(ellipseIn: r), with: .color(tint.opacity(0.6)))
            } else {
                var path = Path()
                path.move(to: p)
                for point in region.points.dropFirst() { path.addLine(to: screen(point, area)) }
                context.stroke(path, with: .color(tint.opacity(0.6)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        } else {
            let r = region.rect
            let rect = CGRect(origin: screen(r.origin, area),
                              size: CGSize(width: r.width * area.width, height: r.height * area.height))
            let path = Path(rect)
            context.fill(path, with: .color(tint.opacity(0.2)))
            context.stroke(path, with: .color(.black.opacity(0.55)), lineWidth: 3.5)
            context.stroke(path, with: .color(tint), lineWidth: 2)
            if mode == .adjust && active {
                for p in corners(rect) {
                    let dot = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
                    context.fill(dot, with: .color(.white))
                    context.stroke(dot, with: .color(.black.opacity(0.55)), lineWidth: 1)
                }
            }
        }
    }

    private func reset() {
        draft = nil
        initialCenter = nil
        initialRegion = nil
        anchor = nil
    }

    private func drag(_ value: DragGesture.Value, size: CGSize) {
        let area = viewport(size)
        let first = unit(value.startLocation, area), point = unit(value.location, area)
        switch mode {
        case .pan:
            let margin = 0.5 / zoom
            let origin = initialCenter ?? limited(center, margin: margin)
            initialCenter = origin
            center = limited(CGPoint(x: origin.x - value.translation.width / max(1, area.width),
                                     y: origin.y - value.translation.height / max(1, area.height)), margin: margin)
        case .box:
            var mark = draft ?? RepairRegion(end: duration)
            mark.rect = rectangle(first, point)
            draft = mark
        case .brush:
            var stroke = draft ?? RepairRegion(points: [first], radius: radius)
            if let last = stroke.points.last, point != last {
                if stroke.points.count >= 512 {
                    stroke.points = stroke.points.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }
                }
                stroke.points.append(point)
            }
            draft = stroke
        case .adjust:
            guard let current = initialRegion ?? regions.first(where: { $0.id == focus }) else {
                message("请先选择当前画面中的选区，或切换到框选模式。")
                return
            }
            if initialRegion == nil {
                initialRegion = current
                if !current.isBrush {
                    let handles = corners(current.rect)
                    var nearest: CGFloat = 18
                    for i in handles.indices {
                        let p = screen(handles[i], area)
                        let distance = hypot(p.x - value.startLocation.x, p.y - value.startLocation.y)
                        if distance < nearest {
                            anchor = handles[3 - i]
                            nearest = distance
                        }
                    }
                }
            }
            var mark = current
            if let anchor {
                mark.rect = rectangle(anchor, point)
            } else {
                let dx = value.translation.width / max(1, area.width)
                let dy = value.translation.height / max(1, area.height)
                if current.isBrush {
                    let xs = current.points.map(\.x), ys = current.points.map(\.y)
                    let x = min(1 - (xs.max() ?? 1), max(-(xs.min() ?? 0), dx))
                    let y = min(1 - (ys.max() ?? 1), max(-(ys.min() ?? 0), dy))
                    mark.points = current.points.map { limited(CGPoint(x: $0.x + x, y: $0.y + y)) }
                } else {
                    let r = current.rect
                    mark.rect.origin = CGPoint(x: min(1 - r.width, max(0, r.minX + dx)),
                                               y: min(1 - r.height, max(0, r.minY + dy)))
                }
            }
            draft = mark
        }
    }

    private func rectangle(_ p: CGPoint, _ q: CGPoint) -> CGRect {
        CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
    }
}
