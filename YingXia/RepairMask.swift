import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Coordinates refer to the displayed, upright frame. The origin is the top left.
/// Brush radii are fractions of the shorter side. Video intervals exclude the end.
struct RepairRegion: Identifiable, Equatable, Sendable {
    var id = UUID()
    var rect: CGRect = .zero
    var points: [CGPoint] = []
    var radius: CGFloat = 0
    var start: Double = 0
    var end: Double = 0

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
        return (first, next)
    }

    static func validate(_ regions: [Self], duration: Double?) throws {
        let limit = duration == nil ? 48 : 12
        guard !regions.isEmpty else { throw MediaError("请先框选需要修补的位置。") }
        guard regions.count <= limit else { throw MediaError("最多可添加 \(limit) 个选区。") }
        for region in regions {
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
    private struct Span {
        let y: Int
        let x: Range<Int>
    }

    let width: Int
    let height: Int
    private let selected: [UInt8]
    private let spans: [Span]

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
                for y in y0..<y1 { try add(y, x0, x1) }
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
