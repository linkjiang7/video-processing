import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
enum CoreChecks {
    static func repairChecks() throws {
        var images = [[UInt8]](repeating: [UInt8](repeating: 35, count: 20 * 16 * 4), count: 5)
        for i in 0..<5 {
            for x in 0..<20 {
                for y in 0..<16 {
                    let fixed = (4...6).contains(x) && (3...12).contains(y)
                    let transient = x == 12 + i && (5...9).contains(y)
                    if fixed || transient {
                        for c in 0..<3 { images[i][4 * (y * 20 + x) + c] = 220 }
                    }
                }
            }
        }
        let ink = try WhiteStencil.detect(width: 20, height: 16, frames: images)
        precondition(ink.rows[7] == [3..<8] && ink.rows[1].isEmpty)
        let wider = try ink.adjusted(by: 1)
        let widest = try wider.adjusted(by: 2)
        precondition(wider.rows[7] == [2..<9] && wider.rows[1] == [2..<9])
        precondition(widest.rows[7] == [1..<10] && widest.rows[0] == [1..<10])
        let narrow = try widest.adjusted(by: -1)
        precondition(narrow.rows[7] == [4..<7] && narrow.rows[2].isEmpty)
        let restored = try narrow.adjusted(by: 0)
        precondition(ink == restored)
        precondition((try? ink.adjusted(by: 3)) == nil)
        let single = try WhiteStencil.detectStill(width: 20, height: 16, rgba: images[0])
        precondition(single.rows[7] == [3..<8, 11..<14] && single.rows[1].isEmpty)
        precondition((try? WhiteStencil.detect(width: 20, height: 16, frames: [images[0]])) == nil)
        precondition((try? WhiteStencil.detectStill(width: 20, height: 16, rgba: [0])) == nil)
        let inkBox = RepairRegion(rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), end: 1, white: true, ink: ink)
        var review = Settings(tool: .repairVideo, duration: 3)
        var later = inkBox
        later.start = 2
        later.end = 3
        review.repairs = [later, inkBox, later]
        precondition(review.repairCheckpoints == [0.5, 2.5])
        review.start = 1.5
        precondition(review.repairCheckpoints == [1])
        let inkMask = try RepairMask(width: 40, height: 32, regions: [inkBox])
        var plane = [UInt8](repeating: 32, count: 40 * 32)
        plane[7 * 40 + 5] = 245
        plane[7 * 40 + 13] = 106
        try plane.withUnsafeMutableBytes { try inkMask.apply(to: $0, stride: 40, channels: 1) }
        precondition(plane[7 * 40 + 5] == 32 && plane[7 * 40 + 13] == 106)
        for level: UInt8 in [18, 240] {
            let uniform = [[UInt8]](repeating: [UInt8](repeating: level, count: 20 * 16 * 4), count: 5)
            precondition((try? WhiteStencil.detect(width: 20, height: 16, frames: uniform)) == nil)
            precondition((try? WhiteStencil.detectStill(width: 20, height: 16, rgba: uniform[0])) == nil)
        }
        let box = RepairRegion(rect: CGRect(x: 0, y: 0, width: 0.4, height: 0.4), end: 2)
        let intersection = RepairRegion(rect: CGRect(x: 0.2, y: 0.1, width: 0.4, height: 0.3))
        let line = RepairRegion(points: [CGPoint(x: 0.05, y: 0.95), CGPoint(x: 0.95, y: 0.05)], radius: 0.04)
        let list = [box, intersection, line]
        try RepairRegion.validate(list, duration: nil)
        guard let (a, b) = box.split(at: 1) else { fatalError("A middle frame must split the box") }
        precondition(a.id != b.id && a.active(at: 0) && a.active(at: 0.999) && !b.active(at: 0.999))
        precondition(!a.active(at: 1) && b.active(at: 1) && !b.active(at: 2))
        precondition(a.split(at: 0) == nil && a.split(at: 1) == nil)
        var options = Settings(tool: .repairVideo, duration: 2)
        precondition((try? options.validate(.repairVideo, duration: 2)) == nil)
        options.repairs = [a, b]
        try options.validate(.repairVideo, duration: 2)
        for bad in [[line], [RepairRegion(rect: .zero, end: 2)], [box, intersection],
                    [RepairRegion(rect: box.rect, start: -1, end: 1)],
                    [RepairRegion(rect: box.rect, start: 1, end: 3)],
                    [RepairRegion(rect: box.rect, start: .nan, end: 1)], Array(repeating: box, count: 13)] {
            precondition((try? RepairRegion.validate(bad, duration: 2)) == nil)
        }
        for bad in [RepairRegion(rect: CGRect(x: 0, y: 0, width: 1, height: 1)),
                    RepairRegion(rect: CGRect(x: 0, y: 0, width: -1, height: 1)),
                    RepairRegion(rect: CGRect(x: 0.9, y: 0, width: 0.4, height: 1)),
                    RepairRegion(points: [.zero], radius: .infinity),
                    RepairRegion(points: [CGPoint(x: CGFloat.nan, y: 0)], radius: 0.03)] {
            precondition((try? RepairMask(width: 20, height: 16, regions: [bad])) == nil)
        }

        // A vertical/horizontal overlap, a corner, and a one-pixel diagonal.
        // Padding bytes must survive all three formats and repeated frames.
        let plan = try RepairMask(width: 10, height: 10, regions: list)
        for components in [1, 2, 4] {
            let stride = components * 10 + 7
            var clean = [UInt8](repeating: 251, count: 10 * stride)
            for y in 0..<10 {
                for x in 0..<10 {
                    for c in 0..<components { clean[y * stride + x * components + c] = UInt8(37 + 29 * c) }
                }
            }
            var stamped = clean
            for y in 0..<10 {
                for x in 0..<10 where (x < 4 && y < 4) || (x < 6 && x >= 2 && y >= 1 && y < 4) || x + y == 9 {
                    for c in 0..<components { stamped[y * stride + x * components + c] = 255 }
                }
            }
            try stamped.withUnsafeMutableBytes { try plan.apply(to: $0, stride: stride, channels: components) }
            precondition(stamped == clean)
        }
    }

    static func main() throws {
        precondition(Tool.allCases.count == 17)
        precondition(Tool.allCases.filter { $0.category == .video }.count == 8)
        precondition(Tool.allCases.filter { $0.matches("去水印", in: .all) } == [.repairImage, .repairVideo])
        try repairChecks()
        precondition(Tool.allCases.filter { $0.matches("隐私", in: .all) } == [.privacy])
        precondition(Tool.allCases.filter { $0.matches("加水印", in: .all) } == [.watermark])
        precondition(Tool.wallpaper.category == .image && Tool.watermark.category == .image)
        precondition((1...4).allSatisfy { PhotoDesign().slots($0).count == $0 })
        precondition(Tool.allCases.filter { $0.matches("gif", in: .all) } == [.gif])
        precondition(clockString(59.999) == "01:00.00")
        precondition(clockString(0.159) == "00:00.16")
        precondition(clockString(.nan) == "--:--.--")
        precondition(clockString(1e40) == "--:--.--")
        precondition(clockString(123 * 60 + 5.42) == "123:05.42")
        var compress = Settings(tool: .videozip, duration: 4)
        for size in [0, 0.15, 1.25, 10, 1_000_000] {
            compress.targetMB = size
            try compress.validate(.videozip, duration: 4)
        }
        for size in [-1, Double.nan, Double.infinity, 1_000_001, Double(Int.max)] {
            compress.targetMB = size
            precondition((try? compress.validate(.videozip, duration: 4)) == nil)
        }
        let dimensions = [CGSize(width: 160, height: 96), CGSize(width: 1080, height: 1920),
                          CGSize(width: 3840, height: 2160)]
        var cases = 0
        for size in dimensions {
            for fps: Double in [0, 1, 24, 29.97, 30, 59.94, 120, .nan] {
                for length: Double in [0.04, 0.5, 0.51, 1.999, 2, 2.001, 3, 19.999, 61.22] {
                    let sequence = try VideoTiming(duration: length, nominal: fps, live: false, size: size)
                    precondition((1...60).contains(sequence.fps))
                    precondition((1...48).contains(sequence.capacity))
                    var end = sequence.total
                    var frames = [Int64]()
                    while end > 0 {
                        let start = sequence.windowStart(endingAt: end)
                        precondition(start >= 0 && end > start && end - start <= sequence.capacity)
                        frames.append(contentsOf: (start..<end).reversed())
                        end = start
                    }
                    precondition(frames == Array((0..<sequence.total).reversed()))
                    cases += 1
                }
            }
        }
        for rate in [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4] {
            for nominal: Double in [24, 25, 30, 60] {
                for sourceLength in [0.1, 1.001, 2, 4.93, 87.4, 3600.123] {
                    let sequence = try VideoTiming(duration: sourceLength / rate, nominal: nominal,
                                                   live: false, size: dimensions[1])
                    let first = sequence.sourceTime(for: 0, rate: rate)
                    let last = sequence.sourceTime(for: sequence.total - 1, rate: rate)
                    let after = sequence.sourceTime(for: sequence.total, rate: rate)
                    precondition(first == 0 && last < sourceLength && after + 1e-7 >= sourceLength)
                    precondition(abs((after - last) - rate / nominal) < 1e-9)
                    cases += 1
                }
            }
        }
        for tick in 50...300 {
            let length = Double(tick) / 100
            let live = try VideoTiming(duration: length, nominal: 24, live: true, size: dimensions[1])
            precondition(live.fps == 30)
            for time in [-1, 0, 0.41, length / 2, length, length + 1, .nan] {
                let frame = live.coverFrame(relative: time)
                precondition(frame >= 0 && Double(frame + 1) / 30 <= length + 0.000001)
                cases += 1
            }
        }
        for duration in [0.5, 0.6, 1, 2.999, 3, 4.9, 120, 3600] {
            var options = Settings(tool: .live, duration: duration)
            for tick in 0...100 {
                let start = (duration - 0.5) * Double(tick) / 100
                options.setStart(start, duration: duration, tool: .live)
                try options.validate(.live, duration: duration)
                precondition(options.start <= options.cover && options.cover < options.end)
                cases += 1
            }
        }
        var gif = Settings(tool: .gif, duration: 61)
        gif.end = 60
        try gif.validate(.gif, duration: 61)
        gif.gifFPS = 11
        precondition((try? gif.validate(.gif, duration: 61)) == nil)
        let budget = try VideoBudget(size: dimensions[1], fps: 30, duration: 8, sound: true,
                                     targetMB: 2, originalVideoRate: 4_000_000)
        precondition(budget.byteLimit == 2_000_000)
        let onTarget = try budget.retryRate(bytes: 2_000_000, attempt: 0)
        precondition(onTarget == nil)
        let reduced = try budget.retryRate(bytes: 2_100_000, attempt: 0)
        precondition((reduced ?? Int.max) < budget.bitRate)
        do {
            _ = try budget.retryRate(bytes: 2_100_000, attempt: 1)
            fatalError("A second oversize result must fail")
        } catch is MediaError {}
        do {
            _ = try VideoBudget(size: dimensions[1], fps: 30, duration: 600, sound: true,
                                targetMB: 1, originalVideoRate: 5_000_000)
            fatalError("Impossible target should be rejected")
        } catch is MediaError {}
        print("OK: 17 tools, repair masks and time segments, \(cases) timing and range cases, format limits and compression retries")
    }
}
