import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Turns a picked photo into the JPEG that is uploaded: decoded from pixels, EXIF orientation
/// baked in, sized per kind, and written by CGImageDestination with no properties, so no EXIF,
/// GPS or TIFF data ever leaves this iPhone. The picker's original bytes are never uploaded.
enum PhotoEncoder {
    enum Failure: Error, Equatable {
        case unreadable, blank, tooBig
    }

    // MARK: From picked bytes (JPEG, HEIC, PNG…)

    static func encode(data: Data, kind: PhotoKind) -> Result<Data, Failure> {
        guard let image = uprightImage(data: data, kind: kind) else { return .failure(.unreadable) }
        return encode(uprightImage: image, kind: kind)
    }

    /// Decodes at the size the kind needs (never the full picture) with the orientation applied.
    static func uprightImage(data: Data, kind: PhotoKind) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let long = max(w, h)
        let short = min(w, h)
        let wanted: Int
        switch kind {
        case .contacts:
            // The short side must still cover the 512 px square after the centre crop.
            wanted = Int((Double(PhotoRules.faceSide) * Double(long) / Double(short)).rounded(.up))
        case .reminders: wanted = PhotoRules.boxMaxSide
        case .album: wanted = PhotoRules.albumMaxSide
        }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(wanted, long))
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOptions)
    }

    /// Sizes an upright image for its kind, refuses blank ones and writes the JPEG.
    static func encode(uprightImage image: CGImage, kind: PhotoKind) -> Result<Data, Failure> {
        guard let sized = render(image, kind: kind) else { return .failure(.unreadable) }
        if isBlank(sized) { return .failure(.blank) }
        let qualities: [Double]
        switch kind {
        case .contacts: qualities = [PhotoRules.faceQuality, PhotoRules.shrinkQuality]
        case .reminders: qualities = [PhotoRules.boxQuality, PhotoRules.shrinkQuality]
        case .album: qualities = PhotoRules.albumQualities
        }
        let target = kind == .album ? PhotoRules.albumTargetBytes : PhotoRules.maxFileBytes
        var last: Data?
        for q in qualities {
            guard let jpeg = jpeg(sized, quality: q) else { return .failure(.unreadable) }
            last = jpeg
            if jpeg.count <= target { return .success(jpeg) }
        }
        if let last, last.count <= PhotoRules.maxFileBytes { return .success(last) }
        return .failure(.tooBig)
    }

    /// The one re-encode after a TOO_BIG answer: same pixels, SHRINK quality.
    static func shrink(jpeg data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let out = jpeg(image, quality: PhotoRules.shrinkQuality),
              out.count <= PhotoRules.maxFileBytes else { return nil }
        return out
    }

    // MARK: Pixels

    /// Faces: centre-cropped square of exactly FACE px. Boxes and album: long edge at most their
    /// limit. Always redrawn into an opaque sRGB bitmap (white behind any transparency).
    static func render(_ image: CGImage, kind: PhotoKind) -> CGImage? {
        let w = Double(image.width)
        let h = Double(image.height)
        guard w > 0, h > 0 else { return nil }
        let canvas: (Int, Int)
        let drawRect: CGRect
        switch kind {
        case .contacts:
            let side = Double(PhotoRules.faceSide)
            let scale = side / min(w, h)
            let dw = w * scale
            let dh = h * scale
            canvas = (PhotoRules.faceSide, PhotoRules.faceSide)
            drawRect = CGRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh)
        case .reminders, .album:
            let limit = Double(kind == .album ? PhotoRules.albumMaxSide : PhotoRules.boxMaxSide)
            let scale = min(1, limit / max(w, h))
            let cw = max(1, Int((w * scale).rounded()))
            let ch = max(1, Int((h * scale).rounded()))
            canvas = (cw, ch)
            drawRect = CGRect(x: 0, y: 0, width: cw, height: ch)
        }
        guard let ctx = CGContext(data: nil, width: canvas.0, height: canvas.1, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvas.0, height: canvas.1))
        ctx.draw(image, in: drawRect)
        return ctx.makeImage()
    }

    /// JPEG with no metadata keys: only the quality option is passed. ImageIO still writes an
    /// Exif block of its own (colour space and pixel size), so APP1 blocks are cut out as well.
    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString,
                                                          1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return withoutMetadataBlocks(out as Data)
    }

    /// Drops the APP1 (Exif, XMP), APP13 (IPTC) and comment blocks before the image data.
    /// JFIF (APP0) and the colour profile (APP2) stay. nil if the JPEG is malformed.
    static func withoutMetadataBlocks(_ jpeg: Data) -> Data? {
        let b = [UInt8](jpeg)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var out: [UInt8] = [0xFF, 0xD8]
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return nil }
            let marker = b[i + 1]
            if marker == 0xDA {
                out.append(contentsOf: b[i...])
                return Data(out)
            }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { return nil }
            if marker != 0xE1 && marker != 0xED && marker != 0xFE {
                out.append(contentsOf: b[i..<(i + 2 + length)])
            }
            i += 2 + length
        }
        return nil
    }

    /// BLANK on a 48×48 sample (stretched, as the phone does).
    static func isBlank(_ image: CGImage) -> Bool {
        let side = PhotoRules.blankSamplePx
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? PhotoRules.isBlank(rgba: px) : true
    }

    // MARK: Downloads (thumbnails and adopted faces and boxes)

    /// A downloaded file is used only if it starts like a JPEG and its declared size is within
    /// MAX_SIDE / MAX_PIXELS, checked before any decoding.
    static func isAcceptableDownload(_ data: Data) -> Bool {
        guard data.count <= PhotoRules.maxFileBytes, PhotoRules.isJpegMagic(data),
              let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return false }
        return PhotoRules.boundsOk(width: w, height: h)
    }

    /// A small JPEG for the album grid (THUMB px long edge), or nil.
    static func thumbnail(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: PhotoRules.thumbPx
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return nil }
        return jpeg(cg, quality: 0.8)
    }

    #if canImport(UIKit)
    // MARK: From a UIImage (the contact and medicine editors)

    /// Draws the picked UIImage (its orientation applied) at 1 pixel per point at the size the
    /// kind needs, then encodes it like any other photo. Never `resizedToFit`, which renders at
    /// the screen scale.
    static func encode(image: UIImage, kind: PhotoKind) -> Result<Data, Failure> {
        let w = image.size.width * image.scale
        let h = image.size.height * image.scale
        guard w >= 1, h >= 1 else { return .failure(.unreadable) }
        let limit: CGFloat
        switch kind {
        case .contacts: limit = CGFloat(PhotoRules.faceSide) * max(w, h) / min(w, h)
        case .reminders: limit = CGFloat(PhotoRules.boxMaxSide)
        case .album: limit = CGFloat(PhotoRules.albumMaxSide)
        }
        let scale = min(1, limit / max(w, h))
        let size = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = drawn.cgImage else { return .failure(.unreadable) }
        return encode(uprightImage: cg, kind: kind)
    }
    #endif
}
