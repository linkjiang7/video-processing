import SwiftUI

struct OptionsPanel: View {
    let tool: Tool
    @Binding var options: Settings
    let duration: Double
    let seek: (Double) -> Void
    let play: () -> Void
    @FocusState private var editingSize: Bool

    var body: some View {
        if tool.category != .image && tool != .audio && !tool.repairs { timeline }
        switch tool {
        case .convert, .shrink, .stitch, .privacy, .repairImage: image
        case .repairVideo:
            Section("视频输出") {
                Toggle("保留原声", isOn: Binding(get: { !options.mute }, set: { options.mute = !$0 }))
                Picker("最长边", selection: $options.videoEdge) {
                    Text("原尺寸（最多 3840 px）").tag(0)
                    Text("1920 px").tag(1920)
                    Text("1280 px").tag(1280)
                }
                Text("保留完整视频，只有选定时段会被修补。").font(.footnote).foregroundStyle(.secondary)
            }
        case .extract, .trim, .audio: audio
        case .gif: animation
        default: video
        }
    }

    private var timeline: some View {
        Section {
            timeControl("开始", value: Binding(get: { options.start }, set: {
                options.setStart($0, duration: duration, tool: tool)
                seek(options.start)
            }), range: 0...max(0, duration - (tool == .live ? 0.5 : 0.1)))
            let maxTime = tool == .live ? 3.0 : (tool == .gif ? 60.0 : duration)
            let lower = min(duration, options.start + (tool == .live ? 0.5 : 0.1))
            timeControl("结束", value: Binding(get: { options.end }, set: {
                options.setEnd($0, duration: duration)
                seek(max(options.start, options.end - 0.033))
            }), range: lower...max(lower, min(duration, options.start + maxTime)))
            if tool == .live {
                timeControl("封面", value: Binding(get: { options.cover }, set: {
                    options.cover = $0
                    seek($0)
                }), range: options.start...options.lastCover)
            }
            HStack {
                Button(action: play) {
                    Label(tool.category == .audio ? "试听片段" : "预览原片", systemImage: "play.circle")
                }
                Spacer()
                Text("已选 " + clockString(options.length)).monospacedDigit().foregroundStyle(.secondary)
            }
        } header: { Text("片段范围") } footer: {
            if tool == .live { Text("拖动封面滑块，在上方选取静态画面。实况时长为 0.5 至 3 秒。") }
            if tool == .speed { Text("变速后约 " + clockString(options.length / options.rate)) }
        }
    }

    private func timeControl(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(clockString(value.wrappedValue)).monospacedDigit()
                Stepper(title, onIncrement: {
                    value.wrappedValue = min(range.upperBound, value.wrappedValue + 0.01)
                }, onDecrement: {
                    value.wrappedValue = max(range.lowerBound, value.wrappedValue - 0.01)
                }).labelsHidden().disabled(range.upperBound <= range.lowerBound)
            }
            if range.upperBound > range.lowerBound {
                Slider(value: value, in: range) { Text(title) }
            }
        }.padding(.vertical, 4)
    }

    private var image: some View {
        Section {
            if tool == .privacy {
                Label("清除拍摄信息和定位", systemImage: "checkmark.shield")
                Text("正向 JPG 会尽量保留原始像素。需要旋转的照片会校正方向。请另行检查画面中可见的个人信息。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if tool == .stitch {
                Picker("方向", selection: $options.horizontal) {
                    Text("竖向拼接").tag(false)
                    Text("横向拼接").tag(true)
                }.pickerStyle(.segmented)
                Stepper("间距  \(options.spacing) 像素", value: $options.spacing, in: 0...200, step: 2)
                Toggle("透明背景（PNG）", isOn: $options.transparent)
            }
            if tool == .convert || tool == .repairImage || (tool == .stitch && !options.transparent) {
                Picker("输出格式", selection: $options.imageFormat) {
                    Text("JPG").tag("jpg")
                    Text("PNG").tag("png")
                    if tool == .convert {
                        Text("HEIC").tag("heic")
                        Text("TIFF").tag("tiff")
                    }
                }
            }
            if tool == .shrink {
                numberField("体积上限", value: $options.targetKB, unit: "KB")
            }
            if tool == .shrink || (tool != .privacy && !options.transparent && ["jpg", "heic"].contains(options.imageFormat)) {
                VStack {
                    LabeledContent("画质", value: options.quality.formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: $options.quality, in: 0.1...1, step: 0.01) { Text("画质") }
                }
            }
            Picker(tool == .stitch ? (options.horizontal ? "统一高度" : "统一宽度") : "最长边",
                   selection: $options.imageEdge) {
                Text(tool == .stitch ? "自动" : "保留原尺寸").tag(0)
                ForEach([640, 1080, 1600, 2048, 2560, 3840], id: \.self) { Text("\($0) px").tag($0) }
            }
        } header: { Text("导出设置") } footer: {
            if tool == .shrink { Text("输出 JPG。填 0 则只按画质导出。为满足体积上限，可能降低画质或缩小尺寸。") }
            if tool == .convert { Text("动图仅转换第一帧。HEIC 编码需要设备支持。") }
        }
    }

    private func numberField(_ title: String, value: Binding<Int>, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 116)
                .focused($editingSize)
                .accessibilityLabel(title)
            Text(unit).foregroundStyle(.secondary)
        }.toolbar { sizeKeyboard }
    }

    @ToolbarContentBuilder private var sizeKeyboard: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("完成") { editingSize = false }
        }
    }

    private var animation: some View {
        Section {
            Stepper("帧率  \(options.gifFPS) 帧/秒", value: $options.gifFPS, in: 1...20)
            Picker("最长边", selection: $options.gifEdge) {
                ForEach([240, 320, 480, 640, 800, 1080], id: \.self) { Text("\($0) px").tag($0) }
            }
            Toggle("循环播放", isOn: $options.loop)
        } header: { Text("GIF 设置") } footer: {
            Text("预计 \(Int((options.length * Double(options.gifFPS)).rounded())) 帧。上限为 600 帧，解码后累计不超过一亿像素。")
        }
    }

    private var audio: some View {
        Section {
            Picker("输出格式", selection: $options.audioFormat) {
                ForEach(["m4a", "wav", "caf", "aiff"], id: \.self) { Text($0.uppercased()).tag($0) }
            }
            if options.audioFormat == "m4a" {
                Picker("AAC 码率", selection: $options.kbps) {
                    ForEach([64, 96, 128, 192, 256], id: \.self) { Text("\($0) kbps").tag($0) }
                }
            }
            if tool == .trim && options.length > 0 {
                VStack {
                    LabeledContent("首尾淡入淡出", value: String(format: "各 %.2f 秒", options.fade))
                    Slider(value: $options.fade, in: 0...min(10, options.length / 2)) { Text("淡入淡出秒数") }
                }
            }
        } header: { Text("声音设置") }
    }

    private var video: some View {
        Section {
            if tool == .rotate {
                Picker("顺时针旋转", selection: $options.rotation) {
                    ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
                }
                Toggle("左右镜像", isOn: $options.mirrorX)
                Toggle("上下镜像", isOn: $options.mirrorY)
            }
            if tool == .speed {
                Picker("速度", selection: $options.rate) {
                    ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) {
                        Text(String(format: "%g×", $0)).tag($0)
                    }
                }
                if !options.mute { Toggle("保持音调", isOn: $options.keepPitch) }
            }
            if tool == .videozip {
                HStack {
                    Text("体积上限")
                    Spacer()
                    TextField("0", value: $options.targetMB,
                              format: .number.grouping(.never).precision(.fractionLength(0...3)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 116)
                        .focused($editingSize).accessibilityLabel("体积上限")
                    Text("MB").foregroundStyle(.secondary)
                }.toolbar { sizeKeyboard }
            }
            Picker("最长边", selection: $options.videoEdge) {
                if tool != .live { Text("自动，最多 3840").tag(0) }
                ForEach([640, 960, 1280, 1920], id: \.self) { Text("\($0) px").tag($0) }
            }
            Toggle("静音导出", isOn: $options.mute)
        } header: { Text("视频设置") } footer: {
            if tool == .videozip { Text("支持小数，例如 1.5 MB。填 0 则按分辨率自动分配码率。输出大小还取决于画面内容和片段长度。") }
            if tool == .reverse { Text("保留声音时，音轨也会倒放。长视频会占用更多临时空间。") }
        }
    }
}
