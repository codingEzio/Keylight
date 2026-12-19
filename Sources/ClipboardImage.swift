import AppKit
import UniformTypeIdentifiers

@_silgen_name("WebPEncodeRGBA")
private func encodeRGBA(_ pixels: UnsafePointer<UInt8>, _ width: Int32, _ height: Int32,
                        _ stride: Int32, _ quality: Float, _ output: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int
@_silgen_name("WebPFree")
private func releaseWebP(_ bytes: UnsafeMutableRawPointer)

enum ClipboardImage {
    static var invalid: ConfigError {
        .io(NSLocalizedString("Could not process this clipboard image.", comment: ""))
    }

    static func encode(_ data: Data) throws -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else { throw invalid }
        guard UTType(type as String)?.conforms(to: .gif) == false,
              CGImageSourceGetCount(source) == 1 else { return nil }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16383).contains(width), (1...16383).contains(height),
              width * height <= 64_000_000 else { throw invalid }
        // Apply EXIF orientation before dropping source metadata.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { throw invalid }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // libwebp takes straight alpha.
        for i in stride(from: 0, to: image.width * image.height * 4, by: 4) {
            let alpha = Int(pixels[i + 3])
            if alpha > 0 && alpha < 255 {
                for j in i...i+2 { pixels[j] = UInt8(clamping: (Int(pixels[j]) * 255 + alpha / 2) / alpha) }
            }
        }
        var output: UnsafeMutablePointer<UInt8>?
        let size = withExtendedLifetime(context) {
            encodeRGBA(pixels, Int32(image.width), Int32(image.height), Int32(context.bytesPerRow), 60, &output)
        }
        guard size > 0, let output else { throw invalid }
        defer { releaseWebP(output) }
        return Data(bytes: output, count: size)
    }

    static func png(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw invalid }
        return png
    }
}
