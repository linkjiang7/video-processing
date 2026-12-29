import SwiftUI

private struct DesignRequest: Equatable {
    let urls: [URL]
    let style: PhotoDesign
    let tool: Tool
}

/// No system overlay is part of the exported bitmap. While editing, the same
/// render plan paints a lower-resolution proof off the main thread.
struct PhotoStudioPanel: View {
    let tool: Tool
    let urls: [URL]
    @Binding var style: PhotoDesign
    var pick: (Bool, Bool) -> Void
    var move: (Int, Int) -> Void
    var remove: (Int) -> Void

    @State private var image: CGImage?
    @State private var message: String?
    @State private var dimensions = ""
    @State private var pending = true
    @State private var locked = true
    @State private var tab = 0
    @State private var current = 0
    @FocusState private var typing: Bool

    private var wallpaper: Bool { tool == .wallpaper }
    private var key: DesignRequest { DesignRequest(urls: urls, style: style, tool: tool) }
    private var active: Int { max(0, min(urls.count - 1, current)) }
    private let teal = Color(red: 0.09, green: 0.43, blue: 0.42)

    var body: some View {
        Section {
            VStack(spacing: 10) {
                header
                if let image {
                    if wallpaper {
                        wallProof(image)
                    } else {
                        Image(decorative: image, scale: 1)
                            .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 354)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .accessibilityElement().accessibilityLabel("水印预览")
                            .accessibilityIdentifier("studio.proof")
                    }
                } else if message == nil {
                    ProgressView("正在准备预览").frame(maxWidth: .infinity, minHeight: 200)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.red) }
                if image != nil {
                    HStack(spacing: 6) {
                        if pending { ProgressView().controlSize(.mini) }
                        Text(dimensions).monospacedDigit()
                        if wallpaper && locked { Text("· 锁屏元素不导出") }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            .task(id: key) { await redraw(key) }
        }
        .listRowInsets(EdgeInsets(top: 11, leading: 12, bottom: 12, trailing: 12))
        .buttonStyle(.borderless)

        if wallpaper {
            papers
            cropSection
        } else {
            textSection
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(wallpaper ? "已选 \(urls.count) / 4" : "效果预览").font(.subheadline.weight(.medium))
            Spacer()
            if wallpaper {
                Button { locked.toggle() } label: {
                    Image(systemName: locked ? "lock.fill" : "lock.open")
                        .frame(minWidth: 32, minHeight: 34)
                }
                .accessibilityLabel(locked ? "隐藏锁屏预览" : "显示锁屏预览")
                .accessibilityIdentifier("studio.lock")
            }
            Menu {
                if wallpaper && urls.count < 4 {
                    Button("从相册添加") { pick(true, false) }
                    Button("从文件添加") { pick(true, true) }
                }
                Button(wallpaper ? "重选全部照片" : "从相册更换") { pick(false, false) }
                Button("从文件更换") { pick(false, true) }
            } label: {
                Label(wallpaper && urls.count < 4 ? "添加" : "更换", systemImage: wallpaper && urls.count < 4 ? "photo.badge.plus" : "arrow.triangle.2.circlepath")
                    .font(.subheadline.bold()).frame(minHeight: 34)
            }
            .accessibilityIdentifier("studio.pick")
        }.tint(teal)
    }

    private func wallProof(_ image: CGImage) -> some View {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let height: CGFloat = 348
        let width = height * aspect
        let dark = style.backdrop == .night
        return Image(decorative: image, scale: 1)
            .resizable().aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: width, maxHeight: height)
            .overlay {
                if locked {
                    GeometryReader { proxy in
                        let w = proxy.size.width, h = proxy.size.height
                        VStack(spacing: 0) {
                            Capsule().fill(Color.black)
                                .frame(width: w * 0.27, height: h * 0.043).padding(.top, h * 0.018)
                            Text(Date(), format: .dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN")))
                                .font(.system(size: h * 0.025, weight: .semibold))
                                .padding(.top, h * 0.022)
                            Text(Date(), format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()
                                .locale(Locale(identifier: "zh_CN")))
                                .font(.system(size: h * 0.09, weight: .medium, design: .rounded))
                                .monospacedDigit()
                            Spacer()
                            HStack {
                                Image(systemName: "flashlight.off.fill")
                                    .frame(width: 19, height: 19).background(.white.opacity(0.23), in: Circle())
                                Spacer()
                                Image(systemName: "camera.fill")
                                    .frame(width: 19, height: 19).background(.white.opacity(0.23), in: Circle())
                            }
                            .padding(.horizontal, w * 0.085).foregroundStyle(.white).font(.caption2)
                            Capsule().frame(width: w * 0.31, height: 2.5)
                                .padding(.top, h * 0.03).padding(.bottom, 5)
                        }
                        .foregroundStyle(dark ? Color.white : Color.black.opacity(0.8))
                        .frame(width: w, height: h)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: locked ? 25 : 6, style: .continuous))
            .overlay {
                if locked {
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .strokeBorder(Color(white: 0.10), lineWidth: 4)
                }
            }
            .shadow(color: .black.opacity(0.19), radius: 9, y: 4)
            .padding(.vertical, 5).frame(maxWidth: .infinity)
            .accessibilityElement().accessibilityLabel(locked ? "锁屏效果预览" : "壁纸预览")
            .accessibilityIdentifier("studio.proof")
    }

    private var papers: some View {
        Section {
            VStack(spacing: 11) {
                Picker("相框", selection: $style.paper) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("背景", selection: $style.backdrop) {
                    ForEach(Backdrop.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                HStack(spacing: 8) {
                    TextField("底部手写配字（可选）", text: $style.caption)
                        .focused($typing).submitLabel(.done)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: style.caption) { _, text in
                            if text.count > 24 { style.caption = String(text.prefix(24)) }
                        }
                        .accessibilityIdentifier("studio.caption")
                    Button { style.showDate.toggle() } label: {
                        Label(style.showDate ? "隐藏日期" : "显示日期印记", systemImage: "calendar")
                            .lineLimit(1).minimumScaleFactor(0.83)
                    }.buttonStyle(.bordered).tint(teal)
                        .accessibilityIdentifier("studio.date")
                }
                if style.showDate {
                    DatePicker("照片日期", selection: $style.date, displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                }
            }.font(.subheadline).padding(.vertical, 5)
            Picker("壁纸尺寸", selection: $style.size) {
                ForEach(WallpaperSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
    }

    private var cropSection: some View {
        Section("照片顺序与取景") {
            HStack(spacing: 10) {
                ForEach(Array(urls.enumerated()), id: \.element) { i, url in
                    Button { current = i } label: {
                        StillPreview(url: url, edge: 180)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(active == i ? teal : .clear, lineWidth: 2))
                    }.accessibilityLabel("第 \(i + 1) 张照片")
                }
            }.buttonStyle(.plain)
            if urls.count > 1 {
                HStack {
                    Button("向前移") { let i = active; move(i, i - 1); current = i - 1 }
                        .disabled(active == 0)
                    Button("向后移") { let i = active; move(i, i + 1); current = i + 1 }
                        .disabled(active + 1 == urls.count)
                    Spacer()
                    Button("移除", role: .destructive) {
                        let i = active
                        current = max(0, i - 1)
                        remove(i)
                    }.accessibilityIdentifier("studio.remove")
                }.buttonStyle(.borderless)
            }
            DisclosureGroup("调整第 \(active + 1) 张") {
                HStack { Text("放大"); Slider(value: $style.crops[active].zoom, in: 1...3) }
                HStack { Text("水平"); Slider(value: $style.crops[active].x) }
                HStack { Text("垂直"); Slider(value: $style.crops[active].y) }
                Button("恢复居中裁切") { style.crops[active] = CardCrop() }
            }
        }
    }

    private var textSection: some View {
        Section {
            VStack(spacing: 14) {
                Picker("水印设置", selection: $tab) {
                    Text("文字与位置").tag(0)
                    Text("透明度与字号").tag(1)
                }.pickerStyle(.segmented)
                if tab == 0 {
                    HStack {
                        TextField("输入水印文字", text: $style.text)
                            .focused($typing).textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done).accessibilityIdentifier("studio.mark")
                            .onChange(of: style.text) { _, text in
                                if text.count > 48 { style.text = String(text.prefix(48)) }
                            }
                        Text("\(style.text.count)/48").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("位置", selection: $style.placement) {
                        ForEach(MarkPlacement.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                } else {
                    HStack {
                        Text("不透明度")
                        Slider(value: $style.opacity, in: 0.05...1, step: 0.01)
                            .accessibilityLabel("水印不透明度")
                        Text(style.opacity, format: .percent).monospacedDigit()
                    }
                    HStack {
                        Text("字号")
                        Slider(value: $style.scale, in: 0.015...0.10, step: 0.001)
                            .accessibilityLabel("水印字号")
                        Text(String(format: "%.1f%%", style.scale * 100)).monospacedDigit()
                    }
                    Picker("颜色", selection: $style.ink) {
                        ForEach(MarkInk.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
            }.padding(.vertical, 6)
        } footer: {
            Text("字号按图片短边计算，长文字会缩小以免被截断。超大图片缩至 2500 万像素内。动图仅处理首帧。")
        }
    }

    @MainActor private func redraw(_ request: DesignRequest) async {
        pending = true
        message = nil
        do {
            if image != nil { try await Task.sleep(nanoseconds: 105_000_000) }
            let render = Task.detached(priority: .userInitiated) { () throws -> (CGImage, String) in
                let proof = try DesignRenderer.render(request.tool, inputs: request.urls, design: request.style, proof: true)
                let dimensions: (Int, Int)
                if request.tool == .wallpaper { dimensions = request.style.pixels }
                else { dimensions = try DesignRenderer.markDimensions(ImageEngine.Photo(request.urls[0])) }
                return (proof, "\(dimensions.0) × \(dimensions.1) · PNG")
            }
            let output = try await withTaskCancellationHandler {
                try await render.value
            } onCancel: { render.cancel() }
            try Task.checkCancellation()
            guard request == key else { return }
            image = output.0
            dimensions = output.1
            pending = false
        } catch {
            if !Task.isCancelled, request == key {
                message = error.localizedDescription
                pending = false
                image = nil
            }
        }
    }
}
