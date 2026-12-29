import CoreVideo
import Foundation

/// Only the union of the user's selections is writable. Large empty gaps are
/// split so two distant logos do not reduce each other to a handful of pixels.
final class NaturalRepair {
    typealias Pixel = RepairModel.Pixel

    private struct Window {
        let spans: [RepairMask.Span]
        let x: Int
        let y: Int
        let extent: Int
        let side: Int
        let columns: [Int]
        let rows: [Int]
        let stencil: [UInt8]
        let probes: [Int]

        init(_ spans: [RepairMask.Span], mask: RepairMask, left: Int, top: Int,
             right: Int, bottom: Int) throws {
            self.spans = spans
            let length = max(right - left, bottom - top)
            let shortest = min(mask.width, mask.height)
            let desired = max(min(shortest, max(448, length * 5 / 2)), length + max(16, length / 6))
            let size = min(max(mask.width, mask.height), desired)
            let n = min(RepairModel.size, size)
            func start(_ center: Int, _ limit: Int) -> Int {
                limit < size ? (limit - size) / 2 : max(0, min(limit - size, center - size / 2))
            }
            let ox = start((left + right) / 2, mask.width)
            let oy = start((top + bottom) / 2, mask.height)
            func axis(_ offset: Int, _ limit: Int) -> [Int] {
                (0..<n).map { i -> Int in
                    let j = offset + ((2 * i + 1) * size) / (2 * n)
                    let k = abs(j) % (2 * limit)
                    return k < limit ? k : 2 * limit - 1 - k
                }
            }
            let xs = axis(ox, mask.width), ys = axis(oy, mask.height)
            var holes = [UInt8](repeating: 0, count: n * n)
            for (i, v) in ys.enumerated() {
                let base = v * mask.width
                for (j, u) in xs.enumerated() where mask.selected[base + u] != 0 { holes[i * n + j] = 255 }
            }
            // Keep thin strokes alive even when the job exceeds model resolution.
            if size > n {
                for span in spans {
                    let a = (span.x.lowerBound - ox) * n / size
                    let b = ((span.x.upperBound - ox) * n + size - 1) / size
                    let c = (span.y - oy) * n / size
                    let d = ((span.y + 1 - oy) * n + size - 1) / size
                    for v in c..<d {
                        for u in a..<b { holes[v * n + u] = 255 }
                    }
                }
            }
            guard holes.contains(0) else { throw MediaError("请缩小 AI 选区，留出更多参考背景。") }
            // Match motion only on pixels the model did not synthesize.
            let step = max(1, n / 64)
            let margin = max(9, min(72, n / 7))
            var points: [Int] = []
            for v in stride(from: 0, to: n, by: step) {
                guard ys[v] >= top - margin && ys[v] < bottom + margin else { continue }
                for u in stride(from: 0, to: n, by: step)
                    where xs[u] >= left - margin && xs[u] < right + margin && holes[v * n + u] == 0 {
                    points.append(v * n + u)
                }
            }
            self.probes = points
            self.extent = size
            self.side = n
            self.x = ox
            self.y = oy
            self.columns = xs
            self.rows = ys
            self.stencil = holes
        }

        func sample(_ frame: [Pixel], atX u: Int, y v: Int) -> Pixel {
            if side == extent { return frame[(v - y) * side + u - x] }
            // Bilinear upsampling, clamped at the valid edges.
            let scale = Float(side) / Float(extent)
            let gx = max(0, (Float(u - x) + 0.5) * scale - 0.5)
            let gy = max(0, (Float(v - y) + 0.5) * scale - 0.5)
            let a = Int(gx), b = Int(gy), c = min(a + 1, side - 1), d = min(b + 1, side - 1)
            let dx = gx - Float(a), dy = gy - Float(b)
            let upper = SIMD4<Float>(frame[b * side + a]) * (1 - dx) + SIMD4<Float>(frame[b * side + c]) * dx
            let lower = SIMD4<Float>(frame[d * side + a]) * (1 - dx) + SIMD4<Float>(frame[d * side + c]) * dx
            let result = upper * (1 - dy) + lower * dy
            return Pixel(clamping: SIMD4<Int>(result.rounded(.toNearestOrAwayFromZero)))
        }
    }

    private struct History {
        let frame: [Pixel]
        let time: Double
    }

    private let windows: [Window]
    private var history: [Int: History] = [:]
    private var lastTime: Double?
    private(set) var predictions = 0

    init(mask: RepairMask) throws {
        var list: [Window] = []
        func divide(_ spans: [RepairMask.Span], depth: Int) throws {
            try Task.checkCancellation()
            guard let first = spans.first, let last = spans.last else { return }
            let top = first.y, bottom = last.y + 1
            var left = mask.width, right = 0
            var gap = 0, position = 0, horizontal = false
            var previous = top
            var delta = [Int](repeating: 0, count: mask.width + 1)
            for span in spans {
                left = min(left, span.x.lowerBound)
                right = max(right, span.x.upperBound)
                delta[span.x.lowerBound] += 1
                delta[span.x.upperBound] -= 1
                if span.y - previous > gap { gap = span.y - previous; position = span.y }
                previous = span.y + 1
            }
            var level = 0
            previous = left
            for column in left..<right {
                level += delta[column]
                if level > 0 {
                    if column - previous > gap {
                        horizontal = true
                        gap = column - previous
                        position = column
                    }
                    previous = column + 1
                }
            }
            let length = max(right - left, bottom - top)
            if depth < 3 && length > 448 && gap >= max(48, length / 7) {
                func isBefore(_ s: RepairMask.Span) -> Bool { (horizontal ? s.x.lowerBound : s.y) < position }
                try divide(spans.filter(isBefore), depth: depth + 1)
                try divide(spans.filter { !isBefore($0) }, depth: depth + 1)
            } else {
                list.append(try Window(spans, mask: mask, left: left, top: top, right: right, bottom: bottom))
            }
        }
        try divide(mask.spans, depth: 0)
        windows = list
    }

    private struct Match {
        var x = 0, y = 0
        var error = Double.greatestFiniteMagnitude
        var worstFraction = 1.0
    }

    /// Integer translation from the current patch to a real inference anchor.
    /// Never feed a propagated result back into the motion search.
    private func align(_ w: Window, _ frame: [Pixel], with old: History) -> Match {
        let n = w.side
        var best = Match()
        func evaluate(_ dx: Int, _ dy: Int) {
            var sum = 0, count = 0, large = 0
            for i in w.probes {
                let x = i % n + dx, y = i / n + dy
                guard x >= 0, x < n, y >= 0, y < n else { continue }
                let other = y * n + x
                if w.stencil[other] != 0 { continue }
                let p = frame[i], q = old.frame[other]
                let diff = abs(Int(p.x) - Int(q.x)) + abs(Int(p.y) - Int(q.y)) + abs(Int(p.z) - Int(q.z))
                sum += min(diff, 210)
                if diff > 60 { large += 1 }
                count += 1
            }
            guard count >= max(12, w.probes.count * 2 / 3) else { return }
            let error = Double(sum) / Double(count * 3) + 0.08 * Double(abs(dx) + abs(dy))
            if error < best.error {
                best = Match(x: dx, y: dy, error: error, worstFraction: Double(large) / Double(count))
            }
        }
        evaluate(0, 0)
        if best.error > 1 && best.error < 42 {
            for step in [4, 2, 1] {
                let x = best.x, y = best.y
                for dx in [-step, 0, step] {
                    for dy in [-step, 0, step] where dx != 0 || dy != 0 {
                        evaluate(x + dx, y + dy)
                    }
                }
            }
        }
        return best
    }

    /// A model may invent a bright detail near a frame corner. Only limit
    /// outliers when the real surrounding samples are consistently flat.
    /// A color transition (including a stroke between letters) opts out.
    struct FlatField {
        let low: Pixel
        let high: Pixel

        init?(context: [Pixel], samples: [Int]) {
            guard samples.count >= 32 else { return nil }
            var lo = Pixel(repeating: 255)
            var hi = Pixel(repeating: 0)
            for index in samples {
                let p = context[index]
                for c in 0..<3 {
                    lo[c] = min(lo[c], p[c])
                    hi[c] = max(hi[c], p[c])
                    if Int(hi[c]) - Int(lo[c]) > 12 { return nil }
                }
            }
            for c in 0..<3 {
                lo[c] = UInt8(clamping: Int(lo[c]) - 2)
                hi[c] = UInt8(clamping: Int(hi[c]) + 2)
            }
            low = lo
            high = hi
        }

        func constrain(_ estimate: Pixel) -> Pixel {
            var p = estimate
            for c in 0..<3 { p[c] = min(high[c], max(low[c], p[c])) }
            return p
        }
    }

    private func paint(_ index: Int, time: Double?, read: (Int, Int) -> Pixel) throws -> [Pixel] {
        let w = windows[index], n = w.side
        var values = [Pixel](repeating: Pixel(0, 0, 0, 255), count: n * n)
        for row in 0..<n {
            if row % 32 == 0 { try Task.checkCancellation() }
            let y = w.rows[row]
            for column in 0..<n where w.stencil[row * n + column] == 0 {
                values[row * n + column] = read(w.columns[column], y)
            }
        }
        let prior = history[index]
        let motion = prior.map { align(w, values, with: $0) } ?? Match()
        var reuse = false
        if let time, let prior {
            let still = motion.error <= 1.2 && motion.worstFraction < 0.005 && motion.x == 0 && motion.y == 0
            reuse = still || (motion.error < 5 && motion.worstFraction < 0.05 && time - prior.time < 0.4)
            if reuse && (motion.x != 0 || motion.y != 0) {
                // Missing context at the frame edge cannot be made up by
                // translating the crop. Refresh before it would cross the edge.
                for i in w.stencil.indices where w.stencil[i] != 0 {
                    if !(0..<n).contains(i % n + motion.x) || !(0..<n).contains(i / n + motion.y) {
                        reuse = false
                        break
                    }
                }
            }
        }
        let result: [Pixel]
        if reuse {
            result = []
        } else {
            result = try RepairModel.shared.predict(values, mask: w.stencil, side: n)
            predictions += 1
        }
        for i in w.stencil.indices where w.stencil[i] != 0 {
            if !reuse { values[i] = result[i] }
            guard let prior, motion.error < 9 && motion.worstFraction < 0.12 else { continue }
            let x = i % n + motion.x, y = i / n + motion.y
            guard x >= 0, x < n, y >= 0, y < n else { continue }
            let a = prior.frame[y * n + x]
            if reuse {
                values[i] = a
            } else {
                // Blend only small residual differences. A new feature or a
                // scene change must have no trail from the preceding anchor.
                let b = values[i]
                let diff = max(abs(Int(a.x) - Int(b.x)), abs(Int(a.y) - Int(b.y)), abs(Int(a.z) - Int(b.z)))
                if diff < 24 {
                    for c in 0..<3 { values[i][c] = UInt8((Int(a[c]) + Int(b[c]) * 2 + 1) / 3) }
                }
            }
        }
        if let flat = FlatField(context: values, samples: w.probes) {
            for i in w.stencil.indices where w.stencil[i] != 0 {
                values[i] = flat.constrain(values[i])
            }
        }
        if !reuse, let time { history[index] = History(frame: values, time: time) }
        return values
    }

    func renderRGBA(_ base: UnsafeMutablePointer<UInt8>, row: Int, alpha: Bool) throws {
        // The regular interpolation pass has already reconstructed coverage for
        // transparent images. Never expose selected RGB to the neural network.
        for (index, w) in windows.enumerated() {
            let color = try paint(index, time: nil) { u, v in
                let p = base.advanced(by: v * row + u * 4)
                let a = alpha ? Int(p[3]) : 255
                if a == 255 { return Pixel(p[2], p[1], p[0], 255) }
                if a == 0 { return Pixel(0, 0, 0, 255) }
                func straight(_ c: Int) -> UInt8 { UInt8(clamping: (Int(p[c]) * 255 + a / 2) / a) }
                return Pixel(straight(2), straight(1), straight(0), 255)
            }
            for span in w.spans {
                try Task.checkCancellation()
                for u in span.x {
                    let rgb = w.sample(color, atX: u, y: span.y)
                    let ptr = base.advanced(by: span.y * row + u * 4)
                    let a = alpha ? Int(ptr[3]) : 255
                    for c in 0..<3 { ptr[c] = UInt8((Int(rgb[2 - c]) * a + 127) / 255) }
                }
            }
        }
    }

    /// VideoPlan normalizes video to BT.709, video-range NV12. Preserve padding
    /// and unselected samples. Chroma is written once per affected 2 x 2 block.
    func renderVideo(_ source: CVPixelBuffer, to dest: CVPixelBuffer, mask: RepairMask, time: Double) throws {
        if let lastTime, time <= lastTime || time - lastTime > 0.22 { history.removeAll() }
        lastTime = time
        guard let inY = CVPixelBufferGetBaseAddressOfPlane(source, 0)?.assumingMemoryBound(to: UInt8.self),
              let inUV = CVPixelBufferGetBaseAddressOfPlane(source, 1)?.assumingMemoryBound(to: UInt8.self),
              let outY = CVPixelBufferGetBaseAddressOfPlane(dest, 0)?.assumingMemoryBound(to: UInt8.self),
              let outUV = CVPixelBufferGetBaseAddressOfPlane(dest, 1)?.assumingMemoryBound(to: UInt8.self) else {
            throw MediaError("无法读取 AI 修补的视频画面。")
        }
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(source, 0)
        let cStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
        let newYStride = CVPixelBufferGetBytesPerRowOfPlane(dest, 0)
        let newCStride = CVPixelBufferGetBytesPerRowOfPlane(dest, 1)
        func covered(_ x: Int, _ y: Int) -> Bool {
            x < mask.width && y < mask.height && mask.selected[y * mask.width + x] != 0
        }
        for (index, w) in windows.enumerated() {
            let color = try paint(index, time: time) { x, y in
                let offset = (y / 2) * cStride + (x / 2) * 2
                let luma = 298 * (Int(inY[y * yStride + x]) - 16) + 128
                let cb = Int(inUV[offset]) - 128, cr = Int(inUV[offset + 1]) - 128
                return Pixel(UInt8(clamping: (luma + 541 * cb) >> 8),
                             UInt8(clamping: (luma - 55 * cb - 136 * cr) >> 8),
                             UInt8(clamping: (luma + 459 * cr) >> 8), 255)
            }
            for span in w.spans {
                try Task.checkCancellation()
                let y = span.y
                for x in span.x {
                    let rgb = w.sample(color, atX: x, y: y)
                    let luma = (47 * Int(rgb.z) + 157 * Int(rgb.y) + 16 * Int(rgb.x) + 128) >> 8
                    outY[y * newYStride + x] = UInt8(min(235, 16 + luma))
                    let u = x - (x & 1), v = y - (y & 1)
                    if y != v && (covered(u, v) || covered(u + 1, v)) { continue }
                    if x != u && covered(u, y) { continue }
                    var b = 0, g = 0, r = 0, count = 0
                    for j in v...(v + 1) {
                        for i in u...(u + 1) where covered(i, j) {
                            let value = w.sample(color, atX: i, y: j)
                            b += Int(value.x)
                            g += Int(value.y)
                            r += Int(value.z)
                            count += 1
                        }
                    }
                    let offset = (v / 2) * newCStride + u
                    let scale = count * 256
                    outUV[offset] = UInt8(128 + (112 * b - 87 * g - 25 * r) / scale)
                    outUV[offset + 1] = UInt8(128 + (112 * r - 102 * g - 10 * b) / scale)
                }
            }
        }
    }
}
