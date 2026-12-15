import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension ImageEngine {
    static func exportGIF(_ input: URL, _ options: Settings, to url: URL,
                          progress: ProgressReport) async throws -> Int {
        guard (1...20).contains(options.gifFPS), (64...1080).contains(options.gifEdge) else {
            throw MediaError("请选择每秒 1 到 20 帧，长边 64 到 1080 像素。")
        }
        let asset = AVURLAsset(url: input)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw MediaError("文件中没有可用的视频轨道。")
        }
        let duration = try await asset.load(.duration)
        try options.validate(.gif, duration: duration.seconds)
        let count = max(1, Int((options.length * Double(options.gifFPS)).rounded()))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: options.gifEdge, height: options.gifEdge)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                                count, nil) else {
            throw MediaError("无法创建动图，请检查可用空间。")
        }
        if options.loop {
            let settings = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
            CGImageDestinationSetProperties(destination, settings as CFDictionary)
        }

        // GIF delays are integers in hundredths of a second. Round the running clock
        // instead of each frame independently so 12 or 15 fps does not drift.
        var elapsed = 0
        let interval = options.length / Double(count)
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: options.start + interval * Double(index), preferredTimescale: 60_000)
            let (frame, _) = try await generator.image(at: time)
            guard frame.width * frame.height * count <= 100_000_000 else {
                throw MediaError("动图总像素超过一亿，请缩短片段或降低帧率、分辨率。")
            }
            let deadline = Int((interval * Double(index + 1) * 100).rounded())
            let delay = Double(deadline - elapsed) / 100
            elapsed = deadline
            try autoreleasepool {
                let pixels = try redraw(frame, alpha: false)
                let timing = [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]
                CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyGIFDictionary: timing] as CFDictionary)
            }
            progress(0.94 * Double(index + 1) / Double(count))
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else { throw MediaError("动图写入失败，请检查可用空间。") }
        return count
    }
}
