import Foundation

/// Real, newly revealed background for small video selections. The matching
/// step and every confidence estimate ignore covered pixels in both frames.
/// Keep only six local crops, never the full movie or a chain of moving fills.
final class BackgroundHistory {
    typealias Pixel = SIMD4<UInt8>
    private typealias Color = SIMD4<Float>

    private struct Sample {
        let time: Double
        let pixels: [Pixel]
    }
    private struct Match {
        var dx: Int
        var dy: Int
        var error: Double
        var score: Double
    }

    private let side: Int
    private let left: Int
    private let top: Int
    private let width: Int
    private let height: Int
    private let covered: [Bool]
    private let holes: [Int]
    private let probes: [Int]
    private var samples: [Sample] = []

    init?(mask: [UInt8], side: Int, validX: Range<Int>, validY: Range<Int>) {
        guard (1...800).contains(side), mask.count == side * side,
              validX.lowerBound >= 0, validX.upperBound <= side,
              validY.lowerBound >= 0, validY.upperBound <= side else { return nil }
        var x0 = side, y0 = side, x1 = 0, y1 = 0
        var count = 0
        for y in validY {
            for x in validX where mask[y * side + x] != 0 {
                x0 = min(x0, x)
                x1 = max(x1, x + 1)
                y0 = min(y0, y)
                y1 = max(y1, y + 1)
                count += 1
                if count > 40_000 { return nil }
            }
        }
        guard count > 0 else { return nil }
        x0 = max(validX.lowerBound, x0 - 12)
        x1 = min(validX.upperBound, x1 + 12)
        y0 = max(validY.lowerBound, y0 - 12)
        y1 = min(validY.upperBound, y1 + 12)
        let w = x1 - x0, h = y1 - y0
        guard w * h <= 150_000 else { return nil }

        let step = max(2, Int(sqrt(Double(w * h) / 640).rounded()))
        var mark = [Bool](repeating: false, count: w * h)
        var probes: [Int] = [], targets: [Int] = []
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                if mask[(y + y0) * side + x + x0] != 0 {
                    mark[i] = true
                    targets.append(i)
                } else if x % step == step / 2 && y % step == step / 2 {
                    probes.append(i)
                }
            }
        }
        guard probes.count >= 32 else { return nil }
        self.side = side
        self.left = x0
        self.top = y0
        self.width = w
        self.height = h
        self.covered = mark
        self.holes = targets
        self.probes = probes
    }

    func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    private func translated(_ i: Int, by m: Match) -> Int? {
        let x = i % width + m.dx, y = i / width + m.dy
        guard x >= 0 && y >= 0 && x < width && y < height else { return nil }
        return y * width + x
    }

    private func match(_ current: [Pixel], _ old: [Pixel]) -> Match {
        func cost(_ dx: Int, _ dy: Int) -> Match {
            var result = Match(dx: dx, dy: dy, error: .infinity, score: .infinity)
            var sum = 0, count = 0
            for i in probes {
                guard let j = translated(i, by: result), !covered[j] else { continue }
                let a = current[i], b = old[j]
                let d = abs(Int(a.x) - Int(b.x)) + abs(Int(a.y) - Int(b.y)) + abs(Int(a.z) - Int(b.z))
                sum += min(150, d)
                count += 1
            }
            guard count * 100 >= probes.count * 52 else { return result }
            result.error = Double(sum) / Double(count * 3)
            result.score = result.error + 0.075 * Double(abs(dx) + abs(dy))
            return result
        }
        var best = cost(0, 0)
        guard best.error > 0.85 else { return best }
        let initial = best
        for step in (best.error > 10 ? [4, 2, 1] : [2, 1]) {
            let x = best.dx, y = best.dy
            for v in -2...2 {
                for u in -2...2 where u != 0 || v != 0 {
                    let test = cost(x + u * step, y + v * step)
                    if test.score < best.score { best = test }
                }
            }
        }
        // Fine, high-contrast patterns can look like a scene change before
        // alignment. Accept these only with strong evidence after translation.
        return initial.error >= 44 && best.error > 4 ? initial : best
    }

    private func meanAbs(_ v: Color) -> Float {
        (abs(v.x) + abs(v.y) + abs(v.z)) / 3
    }

    /// Summed-area tables give the number, mean color drift and mean
    /// absolute difference of jointly visible neighbors in constant time.
    private func accumulate(_ current: [Pixel], _ old: [Pixel], match: Match,
                            latest: Bool, still: Bool, colors: inout [Color],
                            weights: inout [Float]) throws {
        let stride = width + 1
        var fields = [Color](repeating: .zero, count: (height + 1) * stride)
        var counts = [Int](repeating: 0, count: fields.count)
        for y in 0..<height {
            if y % 32 == 0 { try Task.checkCancellation() }
            var sum = Color.zero
            var count = 0
            for x in 0..<width {
                let i = y * width + x, k = (y + 1) * stride + x + 1
                if !covered[i], let j = translated(i, by: match), !covered[j] {
                    var diff = Color(current[i]) - Color(old[j])
                    diff.w = meanAbs(diff)
                    sum += diff
                    count += 1
                }
                fields[k] = fields[k - stride] + sum
                counts[k] = counts[k - stride] + count
            }
        }

        func attenuation(_ v: Float, scale: Float) -> Float { 1 / (1 + v * v / (scale * scale)) }
        for (n, i) in holes.enumerated() {
            if n % 1024 == 0 { try Task.checkCancellation() }
            guard let j = translated(i, by: match), latest || !covered[j] else { continue }
            let x = i % width, y = i / width
            let x0 = max(0, x - 6), x1 = min(width, x + 7)
            let a = max(0, y - 6) * stride, b = min(height, y + 7) * stride
            let count = counts[a + x0] + counts[b + x1] - counts[a + x1] - counts[b + x0]
            guard count > 10 else { continue }
            let upper = fields[a + x0] - fields[a + x1]
            let lower = fields[b + x1] - fields[b + x0]
            let avg = (upper + lower) / Float(count)
            var value = Color(old[j])
            if !still {
                for c in 0..<3 { value[c] += min(9, max(-9, avg[c])) }
            }
            let distance = max(0, avg.w)
            let residual = meanAbs(value - Color(current[i]))
            let weight: Float
            if !covered[j] {
                weight = 4 * attenuation(distance, scale: 6.5) * attenuation(residual, scale: 52)
            } else if still {
                weight = distance < 0.8 && residual < 6 ? 200 :
                    2 * attenuation(distance, scale: 2.5) * attenuation(residual, scale: 8)
            } else {
                weight = 1.45 * attenuation(distance, scale: 5.5) * attenuation(residual, scale: 20)
            }
            let confidence = min(1, Float(count - 10) / 32) * weight
            colors[n] += value * confidence
            weights[n] += confidence
        }
    }

    func stabilize(_ pixels: inout [Pixel], at time: Double) throws {
        try Task.checkCancellation()
        guard pixels.count == side * side, time.isFinite else { reset(); return }
        if let last = samples.first, time <= last.time || time - last.time > 0.22 { reset() }
        var current = [Pixel](repeating: .zero, count: width * height)
        for row in 0..<height {
            let i = (row + top) * side + left
            current[(row * width)..<((row + 1) * width)] = pixels[i..<(i + width)]
        }
        var still = false
        if !samples.isEmpty {
            var colors = holes.map { Color(current[$0]) }
            var weights = [Float](repeating: 1, count: holes.count)
            for age in [0, 2, 5] where age < samples.count {
                try Task.checkCancellation()
                let old = samples[age]
                if time - old.time > 0.32 { break }
                let m = match(current, old.pixels)
                if age == 0 && m.error > 20 { reset(); break }
                if m.error > 15 || (age > 0 && m.dx == 0 && m.dy == 0) { continue }
                still = age == 0 && m.error < 0.7 && m.dx == 0 && m.dy == 0
                try accumulate(current, old.pixels, match: m, latest: age == 0,
                               still: still, colors: &colors, weights: &weights)
                if still { break }
            }
            for (n, i) in holes.enumerated() {
                let p = (colors[n] / weights[n]).rounded(.toNearestOrAwayFromZero)
                let pixel = Pixel(clamping: SIMD4<Int>(p))
                pixels[(i / width + top) * side + i % width + left] = pixel
                if still { current[i] = pixel }
            }
        }
        samples.insert(Sample(time: time, pixels: current), at: 0)
        if samples.count > 6 { samples.removeLast() }
    }
}
