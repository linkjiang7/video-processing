import Foundation
import CoreGraphics
import CoreText

/// Shared by the on-screen proof and the final file. All layout coordinates
/// have their origin at the upper left. No lock-screen elements are rendered.
enum DesignRenderer {
    private static func rgb(_ color: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((color >> 16) & 255) / 255,
                green: CGFloat((color >> 8) & 255) / 255,
                blue: CGFloat(color & 255) / 255, alpha: alpha)
    }

    private static func draw(_ image: CGImage, in rect: CGRect, on ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private struct Label {
        let line: CTLine
        let width: CGFloat
        let height: CGFloat
        let ascent: CGFloat

        init(_ value: String, size: CGFloat, color: CGColor, font: String = "HelveticaNeue-Medium",
             limit: CGFloat) {
            func make(_ pointSize: CGFloat) -> CTLine {
                let face = CTFontCreateWithName(font as CFString, pointSize, nil)
                let text = NSAttributedString(string: value, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): face,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ])
                return CTLineCreateWithAttributedString(text)
            }
            let first = make(size)
            let natural = CGFloat(CTLineGetTypographicBounds(first, nil, nil, nil))
            let fitted = natural > limit ? make(max(0.05, size * limit / natural)) : first
            var a: CGFloat = 0, d: CGFloat = 0
            width = CGFloat(CTLineGetTypographicBounds(fitted, &a, &d, nil))
            ascent = a
            height = a + d
            line = fitted
        }

        func draw(_ ctx: CGContext, centerX x: CGFloat, centerY y: CGFloat) {
            ctx.saveGState()
            ctx.translateBy(x: x - width / 2, y: y + ascent - height / 2)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = .identity
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }

    /// Keep memory bounded for high-resolution phone photos without changing
    /// ordinary source dimensions. The editor shows the resolved output size.
    static func markDimensions(_ photo: ImageEngine.Photo) -> (Int, Int) {
        let w = photo.width, h = photo.height
        let factor = min(1.0, sqrt(24_990_000.0 / Double(w * h)), 65_000.0 / Double(max(w, h)))
        return (max(1, Int(Double(w) * factor)), max(1, Int(Double(h) * factor)))
    }

    static func render(_ tool: Tool, inputs: [URL], design: PhotoDesign, proof: Bool,
                       progress: ProgressReport = { _ in }) throws -> CGImage {
        try Task.checkCancellation()
        if !proof || tool != .watermark || !design.cleanText.isEmpty { try design.validate(for: tool) }
        guard tool.isDesign, !inputs.isEmpty, inputs.count <= (tool == .wallpaper ? 4 : 1) else {
            throw MediaError("壁纸支持 1 至 4 张图片，加水印一次处理 1 张。")
        }
        let width: Int, height: Int
        let original: CGImage?
        if tool == .wallpaper {
            let (w, h) = design.pixels
            height = proof ? 1152 : h
            width = proof ? Int((Double(w) * 1152 / Double(h)).rounded()) : w
            original = nil
        } else {
            let source = try ImageEngine.Photo(inputs[0])
            let (w, h) = markDimensions(source)
            let pixels = try source.decode(edge: proof ? min(1440, max(w, h)) : max(w, h))
            original = pixels
            width = pixels.width
            height = pixels.height
        }
        progress(0.12)
        let ctx = try ImageEngine.canvas(width: width, height: height, alpha: tool == .watermark)
        let w = CGFloat(width), h = CGFloat(height)
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        if let original {
            draw(original, in: CGRect(x: 0, y: 0, width: w, height: h), on: ctx)
            if !design.cleanText.isEmpty { try watermark(ctx, width: w, height: h, design: design) }
        } else {
            try wallpaper(ctx, width: w, height: h, inputs: inputs, design: design, progress: progress)
        }
        try Task.checkCancellation()
        progress(0.9)
        guard let output = ctx.makeImage() else { throw MediaError("无法生成图片，请更换较小的素材。") }
        return output
    }

    private static func watermark(_ ctx: CGContext, width w: CGFloat, height h: CGFloat,
                                  design: PhotoDesign) throws {
        let short = min(w, h)
        let size = max(1, short * CGFloat(design.scale))
        let pad = max(1, short * 0.042)
        let tiled = design.placement == .tiled
        let ink: Int = design.ink == .dark ? 0x151920 : (design.ink == .cream ? 0xFFE4AE : 0xFFFFFF)
        let label = Label(design.cleanText, size: size, color: rgb(ink),
                          limit: max(1, tiled ? short * 0.58 : w - 2 * pad))
        ctx.setAlpha(CGFloat(design.opacity))
        ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.04), blur: size * 0.09,
                      color: rgb(design.ink == .dark ? 0xFFFFFF : 0x000000, 0.46))
        if !tiled {
            let x = design.placement == .right ? w - pad - label.width / 2 : w / 2
            label.draw(ctx, centerX: x, centerY: h - pad - label.height / 2)
            return
        }
        // Staggered rows, limited to a bounded number of draws for panoramas.
        let stepX = max(short * 0.37, label.width + size * 2.1, w / 56)
        let stepY = max(short * 0.21, size * 3.4, h / 96)
        let ny = Int(ceil(h / stepY / 2)) + 1
        let nx = Int(ceil(w / stepX / 2)) + 1
        for row in -ny...ny {
            try Task.checkCancellation()
            let offset = row.isMultiple(of: 2) ? CGFloat.zero : stepX / 2
            for col in -nx...nx {
                let x = w / 2 + CGFloat(col) * stepX + offset
                let y = h / 2 + CGFloat(row) * stepY
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.rotate(by: -.pi / 7)
                label.draw(ctx, centerX: 0, centerY: 0)
                ctx.restoreGState()
            }
        }
    }

    private static func background(_ ctx: CGContext, width w: CGFloat, height h: CGFloat,
                                   style: Backdrop, first: URL) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let dark = style == .night
        let gradient = CGGradient(colorsSpace: space,
                                  colors: [rgb(dark ? 0x182137 : 0xF3EEE9),
                                           rgb(dark ? 0x080D19 : 0xDDD5CD)] as CFArray,
                                  locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w * 0.38, y: h), options: [.drawsAfterEndLocation])
        if style == .soft { return }
        var colors = [0x58699D, 0x233760, 0x734257]
        if !dark {
            // Derive three soft washes from the oriented first photo without
            // retaining a full background-sized blurred texture.
            let thumb = try ImageEngine.Photo(first).decode(edge: 96)
            let grid = try ImageEngine.canvas(width: 6, height: 6, alpha: false)
            grid.draw(thumb, in: CGRect(x: 0, y: 0, width: 6, height: 6))
            if let base = grid.data?.assumingMemoryBound(to: UInt8.self) {
                for (i, p) in [(1, 1), (4, 3), (2, 4)].enumerated() {
                    let px = base.advanced(by: p.1 * grid.bytesPerRow + p.0 * 4)
                    colors[i] = (Int(px[0]) << 16) + (Int(px[1]) << 8) + Int(px[2])
                }
            }
        }
        let spots = [CGPoint(x: w * 0.1, y: h * 0.16), CGPoint(x: w, y: h * 0.57),
                     CGPoint(x: w * 0.12, y: h * 0.96)]
        for (i, color) in colors.enumerated() {
            let halo = CGGradient(colorsSpace: space, colors: [rgb(color, dark ? 0.38 : 0.43),
                                                             rgb(color, 0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(halo, startCenter: spots[i], startRadius: 0, endCenter: spots[i],
                                   endRadius: w * 0.91, options: [])
        }
    }

    private static func wallpaper(_ ctx: CGContext, width w: CGFloat, height h: CGFloat,
                                  inputs: [URL], design: PhotoDesign, progress: ProgressReport) throws {
        try background(ctx, width: w, height: h, style: design.backdrop, first: inputs[0])
        let frames = design.slots(inputs.count)
        for (i, slot) in frames.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let crop = design.crops[i]
                let side = w * slot.width
                let source = try ImageEngine.Photo(inputs[i])
                let ratio = Double(max(source.width, source.height)) / Double(min(source.width, source.height))
                let edge = Int(min(4096.0, ceil(Double(side) * ratio * crop.zoom)))
                let photo = try source.decode(edge: edge)
                ctx.saveGState()
                defer { ctx.restoreGState() }
                ctx.translateBy(x: w * slot.x, y: h * slot.y)
                ctx.rotate(by: slot.degrees * .pi / 180)
                ctx.translateBy(x: -side / 2, y: -side * 0.606)
                ctx.scaleBy(x: side, y: side)
                drawPrint(ctx, image: photo, crop: crop, design: design, side: side)
            }
            progress(0.16 + 0.68 * Double(i + 1) / Double(frames.count))
        }
        if !design.cleanCaption.isEmpty {
            let label = Label(design.cleanCaption, size: w * 0.056,
                              color: rgb(design.backdrop == .night ? 0xF9EFE2 : 0x3C352E),
                              font: "HannotateSC-W5", limit: w * 0.82)
            label.draw(ctx, centerX: w / 2, centerY: h * 0.838)
        }
    }

    private static func drawPrint(_ ctx: CGContext, image: CGImage, crop: CardCrop,
                                  design: PhotoDesign, side: CGFloat) {
        let paper: Int
        switch design.paper {
        case .white: paper = 0xFFFEFD
        case .cream: paper = 0xF7EAD0
        case .black: paper = 0x222227
        case .film: paper = 0x392921
        }
        let dark = design.paper == .black || design.paper == .film
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1.212)
        let path = CGPath(roundedRect: rect, cornerWidth: 0.017, cornerHeight: 0.017, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.034), blur: side * 0.076,
                      color: rgb(0x19100A, design.backdrop == .night ? 0.60 : 0.31))
        ctx.setFillColor(rgb(paper))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(rgb(dark ? 0xFFFFFF : 0x5B4B3B, dark ? 0.20 : 0.10))
        ctx.setLineWidth(0.002)
        ctx.strokePath()
        let inset: CGFloat = design.paper == .film ? 0.084 : 0.064
        let area = CGRect(x: inset, y: inset, width: 1 - 2 * inset, height: 1 - 2 * inset)
        ctx.saveGState()
        ctx.clip(to: area)
        let scale = max(area.width / CGFloat(image.width), area.height / CGFloat(image.height)) * CGFloat(crop.zoom)
        let dx = CGFloat(image.width) * scale, dy = CGFloat(image.height) * scale
        draw(image, in: CGRect(x: area.minX + (area.width - dx) * CGFloat(crop.x),
                               y: area.minY + (area.height - dy) * CGFloat(crop.y),
                               width: dx, height: dy), on: ctx)
        if design.paper == .film {
            ctx.setFillColor(rgb(0xF9AB65, 0.09))
            ctx.fill(area)
        }
        ctx.restoreGState()
        ctx.setLineWidth(0.003)
        ctx.setStrokeColor(rgb(0x2B201A, 0.12))
        ctx.stroke(area)
        if design.paper == .film {
            ctx.setFillColor(rgb(0xD2A66B))
            for y in [CGFloat(0.023), CGFloat(0.944)] {
                for i in 0..<12 {
                    let cell = CGRect(x: 0.062 + CGFloat(i) * 0.076, y: y, width: 0.04, height: 0.029)
                    ctx.addPath(CGPath(roundedRect: cell, cornerWidth: 0.005, cornerHeight: 0.005, transform: nil))
                    ctx.fillPath()
                }
            }
        }
        if design.showDate {
            // Draw the type in output pixels so the font cannot be clamped
            // or rounded to a single point by the normalized card transform.
            ctx.saveGState()
            ctx.scaleBy(x: 1 / side, y: 1 / side)
            let date = Label(design.stamp, size: side * 0.056,
                             color: rgb(dark ? 0xF8CC8C : 0x8C5131), font: "Menlo-Bold", limit: side * 0.82)
            date.draw(ctx, centerX: side * 0.5, centerY: side * 1.075)
            ctx.restoreGState()
        }
    }
}
