import Foundation

@main
enum CoreChecks {
    static func main() throws {
        precondition(Tool.allCases.count == 13)
        precondition(Tool.allCases.filter { $0.category == .video }.count == 7)
        precondition(Tool.allCases.filter { $0.matches("隐私", in: .all) } == [.privacy])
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
        print("OK: 13 tools, \(cases) timing and range cases, format limits and compression retries")
    }
}
