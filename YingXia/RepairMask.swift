import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Immutable row runs shared by the editor, the preview and both NV12 planes.
/// Videos vote across five crops. Photos use one oriented crop at source resolution.
struct WhiteStencil: Equatable, Sendable {
    let width: Int
    let height: Int
    let rows: [[Range<Int>]]
    let percent: Int
    private(set) var margin: Int = 0
    // Preserve the detector's exact runs so changing the control is reversible.
    // Undo states share the immutable rows through Array's copy-on-write storage.
    private(set) var detected: [[Range<Int>]]?

    func adjusted(by amount: Int) throws -> Self {
        guard (-1...2).contains(amount) else { throw MediaError("请选择有效的白字边缘。") }
        if amount == margin { return self }
        try Self.check(width, height)
        let source = detected ?? rows
        let stride = width + 1
        var sums = [Int](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            if y % 64 == 0 { try Task.checkCancellation() }
            var row = 0
            var current = 0
            for x in 0..<width {
                while current < source[y].count && source[y][current].upperBound <= x { current += 1 }
                if current < source[y].count && source[y][current].contains(x) { row += 1 }
                sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row
            }
        }
        var lines = [[Range<Int>]](repeating: [], count: height)
        var area = 0
        let radius = abs(amount)
        for y in 0..<height {
            if y % 64 == 0 { try Task.checkCancellation() }
            let top = max(0, y - radius) * stride
            let bottom = min(height, y + radius + 1) * stride
            var start: Int?
            for x in 0..<width {
                let l = max(0, x - radius), r = min(width, x + radius + 1)
                let count = sums[bottom + r] + sums[top + l] - sums[bottom + l] - sums[top + r]
                let selected = amount < 0 ? count == 9 : count > 0
                if selected {
                    area += 1
                    if start == nil { start = x }
                } else if let left = start {
                    lines[y].append(left..<x)
                    start = nil
                }
            }
            if let start { lines[y].append(start..<width) }
        }
        guard area > 0 else { throw MediaError("收窄后没有笔画，已保留当前范围。") }
        let n = width * height
        guard area * 100 <= n * 62 else {
            throw MediaError("扩展范围过大，已保留当前范围。请减少扩展或改用整框。")
        }
        var result = Self(width: width, height: height, rows: lines, percent: (area * 100 + n / 2) / n)
        result.margin = amount
        if amount != 0 { result.detected = source }
        return result
    }

    static func check(_ w: Int, _ h: Int) throws {
        guard w >= 8, h >= 8 else { throw MediaError("选框太小，请在白字周围留几像素。") }
        guard w <= 4096, h <= 4096, w * h <= 262_144 else {
            throw MediaError("请只框住一小块白字，大范围可分几个框处理。")
        }
    }

    static func detect(width w: Int, height h: Int, frames: [[UInt8]]) throws -> Self {
        guard frames.count == 5 else { throw MediaError("视频取样不完整，请重新提取白字。") }
        return try analyze(width: w, height: h, frames: frames)
    }

    static func detectStill(width w: Int, height h: Int, rgba: [UInt8]) throws -> Self {
        try analyze(width: w, height: h, frames: [rgba])
    }

    private static func analyze(width w: Int, height h: Int, frames: [[UInt8]]) throws -> Self {
        try check(w, h)
        let count = w * h, photo = frames.count == 1
        guard frames.allSatisfy({ $0.count == count * 4 }) else {
            throw MediaError("取样不完整，请重新提取白字。")
        }
        var histogram = [Int](repeating: 0, count: 256)
        for p in 0..<count {
            if p % 4096 == 0 { try Task.checkCancellation() }
            let i = p * 4
            var a = 256, b = 256
            for f in frames {
                let v = Int(min(f[i], f[i + 1], f[i + 2]))
                if v < a { b = a; a = v } else if v < b { b = v }
            }
            histogram[photo ? a : b] += 1
        }
        var sum = 0, mid = 0
        for i in 0..<256 {
            sum += histogram[i]
            if sum > count / 2 { mid = i; break }
        }
        let level = max(175, mid + 42)
        guard level <= 245 else { throw MediaError("背景太亮，无法分清白字和背景。请改用整框修补。") }
        var votes = [UInt8](repeating: 0, count: count)
        var lights = [Int](repeating: 0, count: frames.count), hits = lights
        var edge = 0, selected = 0
        for (j, frame) in frames.enumerated() {
            try Task.checkCancellation()
            for p in 0..<count {
                let i = p * 4
                let v = min(frame[i], frame[i + 1], frame[i + 2])
                if Int(v) >= level && max(frame[i], frame[i + 1], frame[i + 2]) - v <= 68 {
                    votes[p] |= UInt8(1 << j)
                    lights[j] += 1
                }
            }
        }
        var expanded = [Bool](repeating: false, count: count)
        let required = photo ? 1 : 4
        for p in 0..<count where votes[p].nonzeroBitCount >= required {
            if p % 4096 == 0 { try Task.checkCancellation() }
            let x = p % w, y = p / w
            selected += 1
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { edge += 1 }
            for j in frames.indices where votes[p] & UInt8(1 << j) != 0 { hits[j] += 1 }
            for row in max(0, y - 1)...min(y + 1, h - 1) {
                for col in max(0, x - 1)...min(x + 1, w - 1) { expanded[row * w + col] = true }
            }
        }
        guard selected >= 10, selected * 500 >= count,
              selected * 100 >= lights.sorted()[frames.count / 2] * 34, (hits.min() ?? 0) * 10 >= selected * 7 else {
            if photo { throw MediaError("未找到清晰的白字。请框紧字迹，或用画笔涂抹。") }
            throw MediaError("没有找到稳定的白字。请框紧角标，换位或淡入淡出时先分段。")
        }
        guard selected * 100 <= count * 38, edge * 100 <= (w + h - 2) * 24 else {
            throw MediaError("白色区域过多或紧贴选框，请在周围留一圈背景。")
        }
        var rows = [[Range<Int>]](repeating: [], count: h)
        var area = 0
        for y in 0..<h {
            try Task.checkCancellation()
            var x = 0
            while x < w {
                if !expanded[y * w + x] { x += 1; continue }
                let start = x
                while x < w && expanded[y * w + x] { x += 1 }
                rows[y].append(start..<x)
                area += x - start
            }
        }
        guard area * 100 <= count * 62 else { throw MediaError("白字之间空隙太小，请改用整框修补。") }
        return Self(width: w, height: h, rows: rows, percent: (area * 100 + count / 2) / count)
    }

    func draw(x0: Int, y0: Int, x1: Int, y1: Int, add: (Int, Int, Int) throws -> Void) throws {
        let dx = x1 - x0, dy = y1 - y0
        func limit(_ column: Int) -> Int {
            x0 + Int(ceil(Double(column * dx) / Double(width) - 0.5))
        }
        for line in 0..<dy {
            if line % 32 == 0 { try Task.checkCancellation() }
            let y = (2 * line + 1) * height / (2 * dy)
            for run in rows[y] { try add(y0 + line, limit(run.lowerBound), limit(run.upperBound)) }
        }
    }
}

/// Coordinates refer to the displayed, upright frame. The origin is the top left.
/// Brush radii are fractions of the shorter side. Video intervals exclude the end.
struct RepairRegion: Identifiable, Equatable, Sendable {
    var id = UUID()
    var rect: CGRect = .zero
    var points: [CGPoint] = []
    var radius: CGFloat = 0
    var start: Double = 0
    var end: Double = 0
    var white = false
    var ink: WhiteStencil?
    var needsInk: Bool { white && ink == nil }

    var isBrush: Bool { !points.isEmpty }

    func active(at time: Double) -> Bool {
        time + 0.000001 >= start && time + 0.000001 < end
    }

    func split(at time: Double) -> (RepairRegion, RepairRegion)? {
        guard !isBrush, time > start + 0.000001, active(at: time) else { return nil }
        var first = self, next = self
        first.end = time
        next.start = time
        next.id = UUID()
        first.ink = nil
        next.ink = nil
        return (first, next)
    }

    static func validate(_ regions: [Self], duration: Double?, editing: Bool = false) throws {
        let limit = duration == nil ? 48 : 12
        guard !regions.isEmpty else { throw MediaError("请先框选需要修补的位置。") }
        guard regions.count <= limit else { throw MediaError("最多可添加 \(limit) 个选区。") }
        for region in regions {
            if region.needsInk && !editing { throw MediaError("请重新提取白字，或改用整框修补。") }
            if region.isBrush && region.white { throw MediaError("请用矩形框选白字。") }
            if let duration {
                guard duration.isFinite, !region.isBrush, region.start >= 0,
                      region.start < region.end, region.end <= duration + 0.000001 else {
                    throw MediaError("请检查每个选框的起止时间。视频只支持矩形选框。")
                }
            }
            if region.isBrush {
                guard (0.0001...0.15).contains(region.radius), region.points.count <= 512,
                      region.points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else {
                    throw MediaError("请缩短笔画，或调整画笔大小。")
                }
            } else {
                let r = region.rect
                guard r.origin.x >= 0, r.origin.y >= 0, r.size.width > 0, r.size.height > 0,
                      r.maxX <= 1.000001, r.maxY <= 1.000001,
                      r.size.width < 1 || r.size.height < 1 else {
                    throw MediaError("请在画面内框选水印，并保留一些周围的背景。")
                }
            }
        }
    }
}

/// Rasterize the union before sampling. Overlapping marks can never pull color
/// from another selected pixel. The same plan is reusable across video frames.
struct RepairMask {
    struct Span {
        let y: Int
        let x: Range<Int>
    }

    let width: Int
    let height: Int
    let selected: [UInt8]
    let spans: [Span]

    init(width: Int, height: Int, regions: [RepairRegion]) throws {
        try Task.checkCancellation()
        try RepairRegion.validate(regions, duration: nil)
        guard (1...65_000).contains(width), (1...65_000).contains(height),
              width * height <= 25_000_000 else { throw MediaError("请缩小输出尺寸后重试。") }

        var rows = [[Range<Int>]](repeating: [], count: height)
        var fragments = 0
        func add(_ y: Int, _ left: Int, _ right: Int) throws {
            let a = max(0, left), b = min(width, right)
            if a >= b { return }
            fragments += 1
            guard fragments <= 1_500_000 else { throw MediaError("笔画过于复杂，请分几次修补。") }
            rows[y].append(a..<b)
        }
        let w = CGFloat(width), h = CGFloat(height)
        func pixel(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(w - 0.5, max(0.5, p.x * w)), y: min(h - 0.5, max(0.5, p.y * h)))
        }

        // Intersect each scan line with the two end circles and the body of a
        // capsule. This keeps even long fast diagonal strokes continuous.
        func stroke(_ p: CGPoint, _ q: CGPoint, _ r: CGFloat) throws {
            let a = p.y <= q.y ? p : q, b = p.y <= q.y ? q : p
            let dx = b.x - a.x, dy = b.y - a.y
            let length = sqrt(dx * dx + dy * dy)
            let offset = length > 0 ? dx * r / length : 0
            let y0 = max(0, Int(floor(a.y - r))), y1 = min(height, Int(ceil(b.y + r)))
            for y in y0..<y1 {
                let cy = CGFloat(y) + 0.5
                var left = w, right = -w
                for center in [a, b] {
                    let d = cy - center.y
                    if abs(d) <= r {
                        let half = sqrt(max(0, r * r - d * d))
                        left = min(left, center.x - half)
                        right = max(right, center.x + half)
                    }
                }
                if dy > 0 {
                    for sign: CGFloat in [-1, 1] {
                        let sy = cy - a.y - sign * offset
                        if sy >= 0 && sy <= dy {
                            let x = a.x + dx * (sy / dy) - sign * dy * r / length
                            left = min(left, x)
                            right = max(right, x)
                        }
                    }
                }
                if right >= left {
                    try add(y, Int(ceil(left - 0.5)), Int(floor(right - 0.5)) + 1)
                }
            }
        }

        for region in regions {
            try Task.checkCancellation()
            if let first = region.points.first {
                let radius = max(1, region.radius * min(w, h))
                var last = pixel(first)
                for point in region.points {
                    try Task.checkCancellation()
                    let next = pixel(point)
                    try stroke(last, next, radius)
                    last = next
                }
            } else {
                let r = region.rect
                let x0 = min(width - 1, Int(floor(r.minX * w + 0.000001)))
                let x1 = max(x0 + 1, Int(ceil(r.maxX * w - 0.000001)))
                let y0 = min(height - 1, Int(floor(r.minY * h + 0.000001)))
                let y1 = min(height, max(y0 + 1, Int(ceil(r.maxY * h - 0.000001))))
                if let ink = region.ink, region.white {
                    try ink.draw(x0: x0, y0: y0, x1: x1, y1: y1, add: add)
                } else {
                    for y in y0..<y1 { try add(y, x0, x1) }
                }
            }
        }
        var covered = [UInt8](repeating: 0, count: width * height)
        var intervals = [Span]()
        var area = 0
        for y in 0..<height where !rows[y].isEmpty {
            if y % 32 == 0 { try Task.checkCancellation() }
            let parts = rows[y].sorted { $0.lowerBound < $1.lowerBound }
            var x = parts[0]
            for index in 1...parts.count {
                if index < parts.count, parts[index].lowerBound <= x.upperBound {
                    x = x.lowerBound..<max(x.upperBound, parts[index].upperBound)
                    continue
                }
                area += x.count
                guard area <= 8_000_000 else { throw MediaError("修补区域过大，请缩小选区或输出尺寸。") }
                intervals.append(Span(y: y, x: x))
                let row = y * width
                for column in x { covered[row + column] = 1 }
                if index < parts.count { x = parts[index] }
            }
        }
        guard area > 0 && area < width * height else {
            throw MediaError("没有足够的背景可供修补，请缩小选区。")
        }
        self.width = width
        self.height = height
        self.spans = intervals
        self.selected = covered
    }

    /// Apply to RGBA, Y, or interleaved CbCr. Rows may include alignment padding.
    func apply(to buffer: UnsafeMutableRawBufferPointer, stride: Int, channels: Int) throws {
        guard [1, 2, 4].contains(channels), stride >= width * channels,
              stride <= buffer.count / height, let base = buffer.baseAddress else {
            throw MediaError("图像像素格式异常。")
        }
        let data = base.assumingMemoryBound(to: UInt8.self)
        var above = [Int](repeating: -1, count: width)
        var below = [Int](repeating: -1, count: width)
        for span in spans {
            try Task.checkCancellation()
            let y = span.y, row = y * stride
            let left = span.x.lowerBound - 1, right = span.x.upperBound
            let l = row + max(0, left) * channels
            let r = row + min(width - 1, right) * channels
            for x in span.x {
                if below[x] <= y {
                    above[x] = y - 1
                    var next = y + 1
                    while next < height && selected[next * width + x] != 0 { next += 1 }
                    below[x] = next
                }
                let upper = above[x], lower = below[x]
                let offset = x * channels
                let u = max(0, upper) * stride + offset
                let d = min(height - 1, lower) * stride + offset
                let wl: Float = left < 0 ? 0 : 1 / Float(x - left)
                let wr: Float = right >= width ? 0 : 1 / Float(right - x)
                let wu: Float = upper < 0 ? 0 : 1 / Float(y - upper)
                let wd: Float = lower >= height ? 0 : 1 / Float(lower - y)
                let total = wl + wr + wu + wd
                guard total > 0 else {
                    throw MediaError("交叠选区挡住了全部参考背景，请缩小选区。")
                }
                for c in 0..<channels {
                    let horizontal = Float(data[l + c]) * wl + Float(data[r + c]) * wr
                    let vertical = Float(data[u + c]) * wu + Float(data[d + c]) * wd
                    data[row + offset + c] = UInt8(clamping: Int((horizontal + vertical) / total + 0.5))
                }
            }
        }
    }
}
