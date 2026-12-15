import Foundation
import ImageIO

extension ImageEngine {
    static func removeMetadata(_ input: URL, _ options: Settings, ext: String, to url: URL,
                               progress: ProgressReport) throws {
        let photo = try Photo(input)
        let color = photo.info[kCGImagePropertyColorModel] as? String
        let profile = photo.info[kCGImagePropertyProfileName] as? String
        let plainRGB = color == "RGB" && (profile?.localizedCaseInsensitiveContains("sRGB") ?? true)
        let keepSize = options.imageEdge == 0 || options.imageEdge >= max(photo.width, photo.height)
        progress(0.12)
        // Removing the orientation tag from a rotated JPEG would rotate it on screen.
        // Likewise, stripping a wide-gamut profile would change colors without conversion.
        if photo.isJPEG, photo.orientation == 1, keepSize,
           color == "Gray" || plainRGB,
           fileSize(input) <= 64 * 1024 * 1024 {
            let data = try Data(contentsOf: input, options: .mappedIfSafe)
            if let clean = try cleanJPEG(data) {
                try Task.checkCancellation()
                progress(0.82)
                try clean.write(to: url)
                return
            }
        }
        let image = try photo.decode(edge: options.imageEdge)
        progress(0.4)
        let pixels = try redraw(image, alpha: ext == "png")
        progress(0.7)
        try write(pixels, ext: ext, quality: 0.98, to: url)
    }

    static func verifyPrivacy(_ result: Photo) throws {
        let info = result.info
        let sensitive = [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary,
                         kCGImagePropertyMakerAppleDictionary, kCGImagePropertyExifAuxDictionary]
        let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let camera = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFArtist,
                      kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFCopyright,
                      kCGImagePropertyTIFFImageDescription, kCGImagePropertyTIFFSoftware,
                      kCGImagePropertyTIFFHostComputer, kCGImagePropertyTIFFDocumentName]
        let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let allowed = [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension,
                       kCGImagePropertyExifColorSpace]
        guard sensitive.allSatisfy({ info[$0] == nil }),
              camera.allSatisfy({ tiff[$0] == nil }),
              exif.keys.allSatisfy({ allowed.contains($0) }) else {
            throw MediaError("导出检查发现残留的拍摄信息，文件未保存。")
        }
    }

    /// Copy only the JPEG image stream. APP0–APP15, comments and any post-EOI payload
    /// are excluded, even when a progressive JPEG has metadata between successive scans.
    static func cleanJPEG(_ input: Data) throws -> Data? {
        try input.withUnsafeBytes { (data: UnsafeRawBufferPointer) throws -> Data? in
            guard data.count >= 4, data[0] == 0xff, data[1] == 0xd8 else { return nil }
            var out = Data([0xff, 0xd8])
            out.reserveCapacity(data.count)
            var sawScan = false
            var i = 2
            while i + 1 < data.count {
                try Task.checkCancellation()
                guard data[i] == 0xff else { return nil }
                while i < data.count && data[i] == 0xff { i += 1 }
                guard i < data.count else { return nil }
                let marker = data[i]
                i += 1
                if marker == 0xd9 {
                    guard sawScan else { return nil }
                    out.append(contentsOf: [0xff, 0xd9])
                    return out
                }
                guard marker != 0x00, !(0xd0...0xd8).contains(marker), marker != 0x01,
                      i + 1 < data.count else { return nil }
                let length = Int(data[i]) * 256 + Int(data[i + 1])
                guard length >= 2, i + length <= data.count else { return nil }
                if !(0xe0...0xef).contains(marker) && marker != 0xfe {
                    out.append(contentsOf: data[(i - 2)..<(i + length)])
                }
                i += length
                if marker == 0xda {
                    sawScan = true
                    let start = i
                    while i + 1 < data.count {
                        if i & 0xffff == 0 { try Task.checkCancellation() }
                        if data[i] != 0xff {
                            i += 1
                        } else if data[i + 1] == 0 || (0xd0...0xd7).contains(data[i + 1]) {
                            // An escaped 0xff or a restart marker belongs to the compressed image.
                            i += 2
                        } else {
                            break
                        }
                    }
                    out.append(contentsOf: data[start..<i])
                }
            }
            return nil
        }
    }
}
