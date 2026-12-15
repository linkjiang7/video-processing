import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// A single ID links the JPEG MakerApple entry with the QuickTime content identifier.
/// The timed metadata track and the JPEG both refer to the same rendered MOV frame.
struct VideoLivePhoto {
    static let stillKey = "com.apple.quicktime.still-image-time"
    static let identifierKey = "com.apple.quicktime.content.identifier"
    let id = UUID().uuidString
    let time: CMTime

    init(cover: Double, timing: VideoTiming) {
        time = CMTime(value: timing.coverFrame(relative: cover), timescale: timing.fps)
    }

    func configure(writer: AVAssetWriter, video: AVAssetWriterInput) throws -> AVAssetWriterInputMetadataAdaptor {
        let identifier = AVMutableMetadataItem()
        identifier.keySpace = .quickTimeMetadata
        identifier.key = Self.identifierKey as NSString
        identifier.value = id as NSString
        identifier.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [identifier]

        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/" + Self.stillKey,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8
        ]
        var description: CMMetadataFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray, formatDescriptionOut: &description
        )
        guard status == noErr, let description else { throw MediaError("无法创建实况封面标记。") }
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        input.mediaTimeScale = 600
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
        guard writer.canAdd(input) else { throw MediaError("无法添加实况时间轨道。") }
        writer.add(input)
        let type = AVAssetTrack.AssociationType.metadataReferent.rawValue
        if input.canAddTrackAssociation(withTrackOf: video, type: type) {
            input.addTrackAssociation(withTrackOf: video, type: type)
        }
        return adaptor
    }

    func appendMarker(to adaptor: AVAssetWriterInputMetadataAdaptor) throws {
        let marker = AVMutableMetadataItem()
        marker.keySpace = .quickTimeMetadata
        marker.key = Self.stillKey as NSString
        marker.value = NSNumber(value: Int8(-1))
        marker.dataType = kCMMetadataBaseDataType_SInt8 as String
        let range = CMTimeRange(start: time, duration: CMTime(value: 1, timescale: 30))
        guard adaptor.append(AVTimedMetadataGroup(items: [marker], timeRange: range)) else {
            throw MediaError("写入实况封面时间失败。")
        }
        adaptor.assetWriterInput.markAsFinished()
    }

    func writeCover(from movie: URL, to jpeg: URL) async throws {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image
        try Task.checkCancellation()
        guard let destination = CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw MediaError("无法创建实况封面。") }
        let properties: [String: Any] = [
            kCGImagePropertyMakerAppleDictionary as String: ["17": id],
            kCGImagePropertyOrientation as String: 1,
            kCGImageDestinationLossyCompressionQuality as String: 0.96
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithURL(jpeg as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let maker = info[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any],
              (maker["17"] as? String) == id else {
            throw MediaError("实况封面的配对信息校验失败。")
        }
    }
}
