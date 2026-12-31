import Foundation

/// Native-scale, photo-only refinement after LaMa. Covered pixels are never
/// candidates or matching evidence. On weak evidence keep the network output.
enum RepairTexture {
    private typealias RGB = SIMD4<Float>
    private struct Shift {
        let u, v: Int
        let length, score: Float
    }
    private struct Gradient {
        var x: Float = 0
        var y: Float = 0
        var energy: Float = 0
        var valid = false
    }
    private struct Box {
        let a, b, c, d: Int
    }
    private struct Vote {
        var color = RGB.zero, squared = RGB.zero
        var weight: Float = 0, largest: Float = 0, confidence: Float = 0
        var x: Float = 0, y: Float = 0
    }

    private static func unit(_ x: Float) -> Float { min(1, max(0, x)) }
    private static func peak(_ v: RGB) -> Float { max(abs(v.x), abs(v.y), abs(v.z)) }
    private static func mean(_ v: RGB) -> Float { (v.x + v.y + v.z) / 3 }
    private static func square(_ x: Float) -> Float { x * x }
    private static func falloff(_ x: Float) -> Float { 1 / (1 + square(square(x))) }

    static func refine(_ base: UnsafeMutablePointer<UInt8>, row: Int,
                       alpha: Bool, mask: RepairMask) throws {
        try Task.checkCancellation()
        guard let first = mask.spans.first, let last = mask.spans.last else { return }
        var left = mask.width, right = 0, count = 0
        for span in mask.spans {
            left = min(left, span.x.lowerBound)
            right = max(right, span.x.upperBound)
            count += span.x.count
            if count > 40_000 { return }
        }
        left = max(0, left - 61)
        let top = max(0, first.y - 61)
        let w = min(mask.width, right + 61) - left
        let h = min(mask.height, last.y + 62) - top
        guard count >= 16, w * h <= 150_000, min(w, h) >= 12 else { return }
        var colors = [RGB](repeating: .zero, count: w * h)
        var hidden = [Bool](repeating: false, count: w * h)
        var targets: [Int] = []
        targets.reserveCapacity(count)
        for y in 0..<h {
            let src = base.advanced(by: (top + y) * row + 4 * left)
            for x in 0..<w {
                let i = y * w + x, j = x * 4
                if alpha && src[j + 3] != 255 { return }
                colors[i] = RGB(Float(src[j+2]), Float(src[j+1]), Float(src[j]), 0)
                if mask.selected[(top+y) * mask.width + left+x] != 0 {
                    hidden[i] = true
                    targets.append(i)
                }
            }
        }
        guard targets.count == count else { return }
        var edges = [Gradient](repeating: Gradient(), count: w*h)
        var visible: [Int] = []
        var energy: Float = 0
        for y in 1..<h {
            for x in 1..<w {
                let i = y*w + x
                if hidden[i] || hidden[i-1] || hidden[i-w] { continue }
                let gx = luminanceDelta(colors[i] - colors[i-1])
                let gy = luminanceDelta(colors[i] - colors[i-w])
                let e = gx*gx + gy*gy
                energy += e
                edges[i] = Gradient(x: gx, y: gy, energy: e, valid: true)
                visible.append(i)
            }
        }
        guard visible.count >= 180, energy >= 24 * Float(visible.count) else { return }
        let shifts = try translations(w, h, edges, visible, energy)
        guard !shifts.isEmpty else { return }
        let boxes = neighborhoods(w, h, targets, hidden)
        var votes = [Vote](repeating: Vote(), count: count)
        var field = [Statistics](repeating: Statistics(), count: (w+1) * (h+1))
        for shift in shifts {
            for sign in [1, -1] {
                try Task.checkCancellation()
                let u = sign * shift.u, v = sign * shift.v
                let offset = v*w + u
                try accumulate(&field, width: w, height: h, u: u, v: v, hidden: hidden,
                               colors: colors, edges: edges)
                for (z, i) in targets.enumerated() {
                    let x = i%w + u, y = i/w + v
                    guard x >= 0, x < w, y >= 0, y < h, !hidden[i+offset] else { continue }
                    let box = boxes[z]
                    let stats = (field[box.a] - field[box.b]) - (field[box.c] - field[box.d])
                    stats.add(to: &votes[z], sample: colors[i+offset], u: u, v: v, length: shift.length)
                }
            }
        }
        try Task.checkCancellation()
        guard corrections(&votes, colors: colors, targets: targets) else { return }
        for (z, i) in targets.enumerated() where votes[z].confidence > 0 {
            let value = colors[i] + votes[z].color * votes[z].confidence
            let p = base.advanced(by: (top+i/w)*row + 4*(left+i%w))
            for c in 0..<3 { p[2-c] = UInt8(clamping: Int(value[c].rounded())) }
        }
    }

    private static func luminanceDelta(_ v: RGB) -> Float {
        min(48, max(-48, 0.25*v.x + 0.60*v.y + 0.15*v.z))
    }

    // A deterministic stratified sample ranks offsets. Confirm every finalist
    // against ALL jointly visible gradients before using it.
    private static func translations(_ w: Int, _ h: Int, _ edges: [Gradient],
                                     _ visible: [Int], _ energy: Float) throws -> [Shift] {
        let limit = min(64, min(w, h)/2)
        var probes: [Int] = []
        var seed: UInt32 = 133
        let step = max(1, Double(visible.count)/512)
        var k = 0.0
        while k < Double(visible.count) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let index = Int(k + Double(seed)/4_294_967_296.0 * step)
            probes.append(visible[min(visible.count - 1, index)])
            k += step
        }
        func score(_ u: Int, _ v: Int, _ indices: [Int]) -> Float {
            var sum: Float = 0, norm: Float = 0
            var hits = 0
            let offset = v*w + u
            for i in indices {
                let j = i + offset, x = i%w + u
                guard x >= 0, x < w, j >= 0, j < edges.count, edges[j].valid else { continue }
                let a = edges[i], b = edges[j]
                hits += 1
                sum += a.x*b.x + a.y*b.y
                norm += a.energy + b.energy
            }
            guard hits * 100 >= 38 * indices.count, norm > 0,
                  norm >= 0.5*energy*Float(indices.count)/Float(visible.count) else { return 0 }
            return 2 * sum / norm
        }
        var ranked: [Shift] = []
        for v in 0...limit {
            try Task.checkCancellation()
            for u in (v == 0 ? 1 : -limit)...limit {
                let square = u*u + v*v
                if square < 4 || square > limit*limit { continue }
                let s = score(u, v, probes)
                if s <= 0.44 { continue }
                let length = Float(square).squareRoot()
                ranked.append(Shift(u: u, v: v, length: length, score: s - 0.002*length))
            }
        }
        var exact: [Shift] = []
        for item in ranked.sorted(by: { $0.score > $1.score }).prefix(36) {
            try Task.checkCancellation()
            let s = score(item.u, item.v, visible)
            if s >= 0.56 {
                exact.append(Shift(u: item.u, v: item.v, length: item.length, score: s - 0.002*item.length))
            }
        }
        var picks: [Shift] = []
        for item in exact.sorted(by: { $0.score > $1.score }) {
            let close = picks.contains { other in
                let a = item.u - other.u, b = item.v - other.v
                return a*a + b*b < 9
            }
            if !close { picks.append(item) }
            if picks.count == 7 { break }
        }
        return picks
    }

    private static func neighborhoods(_ w: Int, _ h: Int, _ targets: [Int], _ hidden: [Bool]) -> [Box] {
        let stride = w + 1
        var table = [Int](repeating: 0, count: stride * (h+1))
        for y in 0..<h {
            var sum = 0
            for x in 0..<w {
                if !hidden[y*w+x] { sum += 1 }
                let index = y*stride + x+1
                table[index+stride] = table[index] + sum
            }
        }
        return targets.map { i in
            let x = i%w, y = i/w
            func area(_ radius: Int) -> Box {
                let l = max(0, x-radius), r = min(w, x+radius+1)
                let t = stride * max(0, y-radius), b = stride * min(h, y+radius+1)
                return Box(a: b+r, b: t+r, c: b+l, d: t+l)
            }
            for radius in [10, 16, 23] {
                let v = area(radius)
                if table[v.a]-table[v.b]-table[v.c]+table[v.d] >= 150 { return v }
            }
            return area(30)
        }
    }

    /// Integral sums for a single translation. Reuse them for all targets.
    private struct Statistics {
        var light = RGB.zero   // count, brightness, squared brightness, absolute difference
        var delta = RGB.zero   // RGB differences, mean squared difference
        var power: Float = 0, dot: Float = 0

        static func + (a: Statistics, b: Statistics) -> Statistics {
            Statistics(light: a.light + b.light, delta: a.delta + b.delta,
                       power: a.power + b.power, dot: a.dot + b.dot)
        }
        static func - (a: Statistics, b: Statistics) -> Statistics {
            Statistics(light: a.light - b.light, delta: a.delta - b.delta,
                       power: a.power - b.power, dot: a.dot - b.dot)
        }

        func add(to vote: inout Vote, sample: RGB, u: Int, v: Int, length: Float) {
            let n = light.x
            guard n > 30, power > 32*n, dot > 0.36*power else { return }
            let a = light/n
            var bias = delta/n
            let error = max(0, bias.w - RepairTexture.mean(bias*bias)).squareRoot()
            let variation = max(0, a.z - a.y*a.y).squareRoot()
            var confidence = RepairTexture.unit((n-30)/86)
            confidence *= RepairTexture.unit((power/n-32)/44)
            confidence *= RepairTexture.unit((dot/power-0.36)/0.5)
            confidence *= RepairTexture.falloff(error/(3 + 0.14*variation))
            confidence *= RepairTexture.falloff(a.w/24)
            let weight = confidence * confidence / (1 + 0.015*Float(abs(u)+abs(v)))
            for c in 0..<3 { bias[c] = max(-13, min(13, bias[c])) }
            bias.w = 0
            let candidate = sample + bias
            vote.weight += weight
            vote.largest = max(vote.largest, weight)
            vote.confidence = max(vote.confidence, confidence)
            vote.x += Float(u) * weight / length
            vote.y += Float(v) * weight / length
            vote.color += candidate * weight
            vote.squared += candidate * candidate * weight
        }
    }

    private static func accumulate(_ field: inout [Statistics], width w: Int, height h: Int,
                                   u: Int, v: Int, hidden: [Bool], colors: [RGB],
                                   edges: [Gradient]) throws {
        let offset = v*w + u, stride = w+1
        for y in 0..<h {
            if y % 32 == 0 { try Task.checkCancellation() }
            var line = Statistics()
            for x in 0..<w {
                let i = y*w+x, j = i + offset
                if x+u >= 0 && x+u < w && j >= 0 && j < hidden.count && !hidden[i] && !hidden[j] {
                    var change = colors[i] - colors[j]
                    let l = mean(colors[i])
                    let distance = (abs(change.x) + abs(change.y) + abs(change.z)) / 3
                    line.light += RGB(1, l, l*l, distance)
                    change.w = mean(change*change)
                    line.delta += change
                    let a = edges[i], b = edges[j]
                    if a.valid && b.valid {
                        line.power += (a.energy + b.energy)/2
                        line.dot += a.x*b.x + a.y*b.y
                    }
                }
                let index = y*stride + x+1
                field[index+stride] = field[index] + line
            }
        }
    }

    private static func corrections(_ votes: inout [Vote], colors: [RGB], targets: [Int]) -> Bool {
        var coverage: Float = 0
        for z in votes.indices {
            var vote = votes[z]
            guard vote.weight > vote.largest else { votes[z].confidence = 0; continue }
            let avg = vote.color / vote.weight
            let variance = vote.squared / vote.weight - avg*avg
            let sum = max(0, variance.x) + max(0, variance.y) + max(0, variance.z)
            let support = unit((vote.weight - vote.largest)/0.30)
            vote.confidence *= 0.96 * support / (1 + sum/675)
            vote.color = avg - colors[targets[z]]
            coverage += vote.confidence
            votes[z] = vote
        }
        coverage /= Float(votes.count)
        guard coverage > 0.15 else { return false }
        var meaningful = 0
        for z in votes.indices where votes[z].confidence > 0 {
            let vote = votes[z]
            let difference = peak(vote.color)
            if coverage < 0.60 {
                // Two translations from the same side can both copy the
                // background across a foreground boundary.
                let alignment = (vote.x*vote.x + vote.y*vote.y).squareRoot()/vote.weight
                let risk = unit((alignment-0.80)/0.15)*unit((difference-20)/20)
                let sparse = unit((coverage-0.15)/0.15)
                votes[z].confidence *= sparse * (1 - unit((0.60-coverage)/0.30)*risk)
            }
            if difference*votes[z].confidence >= 12 { meaningful += 1 }
        }
        return meaningful >= 8
    }
}
