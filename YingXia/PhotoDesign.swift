import Foundation

enum Paper: String, CaseIterable, Sendable {
    case white = "经典白框", cream = "奶油相纸", black = "暗夜黑框", film = "复古胶片"
}
enum Backdrop: String, CaseIterable, Sendable {
    case soft = "柔和纯底", mist = "弥散氛围", night = "深邃夜色"
}
enum WallpaperSize: String, CaseIterable, Sendable {
    case device = "适配屏幕", portrait = "9:16", tablet = "3:4"
}
enum MarkPlacement: String, CaseIterable, Sendable {
    case right = "右下角", tiled = "全屏平铺", center = "底部居中"
}
enum MarkInk: String, CaseIterable, Sendable {
    case light = "白色", dark = "黑色", cream = "米黄"
}

struct CardCrop: Equatable, Sendable {
    var x = 0.5
    var y = 0.5
    var zoom = 1.0
}

/// Each center uses normalized wallpaper coordinates. Width is relative to
/// the shorter side. Preview chrome never participates in the drawing plan.
struct PrintSlot: Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let degrees: CGFloat

    init(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ degrees: CGFloat) {
        self.x = x; self.y = y; self.width = w; self.degrees = degrees
    }
}

struct PhotoDesign: Equatable, Sendable {
    var paper = Paper.white
    var backdrop = Backdrop.soft
    var size = WallpaperSize.device
    var deviceAspect = 13.0 / 6
    var caption = ""
    var showDate = false
    var date = Date()
    var crops = [CardCrop](repeating: CardCrop(), count: 4)
    var text = ""
    var placement = MarkPlacement.right
    var opacity = 0.78
    var scale = 0.042
    var ink = MarkInk.light

    var cleanText: String { Self.singleLine(text) }
    var cleanCaption: String { Self.singleLine(caption) }

    static func singleLine(_ string: String) -> String {
        string.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    var stamp: String {
        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d.%02d.%02d", c.year ?? 0, c.month ?? 1, c.day ?? 1)
    }

    var pixels: (Int, Int) {
        switch size {
        case .device:
            let ratio = deviceAspect.isFinite ? min(2.4, max(1.25, deviceAspect)) : 13.0 / 6
            return (1440, Int((1440 * ratio).rounded()))
        case .portrait: return (1440, 2560)
        case .tablet: return (2048, 2732)
        }
    }

    func slots(_ count: Int) -> [PrintSlot] {
        let (w, h) = pixels
        let ratio = CGFloat(h) / CGFloat(w)
        let middle: CGFloat = cleanCaption.isEmpty ? 0.56 : 0.54
        let span: CGFloat = cleanCaption.isEmpty ? 0.54 : 0.49
        let single = min(0.75, span * ratio / 1.27)
        let double = min(0.49, span * ratio / 1.82)
        let four = min(0.428, span * ratio / 2.62)
        let gap = four * 0.662 / ratio
        switch count {
        case 1: return [PrintSlot(0.5, middle, single, -2.1)]
        case 2: return [PrintSlot(0.336, middle - 0.112, double, -7),
                        PrintSlot(0.664, middle + 0.112, double, 5)]
        case 3: return [PrintSlot(0.308, middle - gap * 0.86, four, -6),
                        PrintSlot(0.696, middle - gap * 0.77, four, 5),
                        PrintSlot(0.502, middle + gap, four * 1.09, -2)]
        case 4: return [PrintSlot(0.294, middle - gap, four, -5),
                        PrintSlot(0.706, middle - gap + 0.021, four, 4),
                        PrintSlot(0.3, middle + gap, four, 3.5),
                        PrintSlot(0.702, middle + gap + 0.017, four, -4)]
        default: return []
        }
    }

    func validate(for tool: Tool) throws {
        switch tool {
        case .watermark:
            guard !cleanText.isEmpty, cleanText.count <= 48, text.utf8.count <= 768 else {
                throw MediaError("请输入 1 至 48 个字的水印。")
            }
            guard (0.05...1).contains(opacity), (0.015...0.10).contains(scale) else {
                throw MediaError("请检查水印的透明度与字号。")
            }
        case .wallpaper:
            guard cleanCaption.count <= 24, caption.utf8.count <= 384,
                  deviceAspect.isFinite, crops.count == 4,
                  crops.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) && (1...3).contains($0.zoom) }) else {
                throw MediaError("请检查配字和裁切设置，配字最多 24 个字。")
            }
        default: break
        }
    }
}
