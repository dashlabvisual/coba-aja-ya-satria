import BingkaiCore
import CoreImage
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ImagingError: LocalizedError {
    case unreadable(String)
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "Foto \(name) tidak bisa dibaca. Formatnya mungkin belum didukung iOS."
        case .writeFailed: return "Hasil tidak bisa disimpan. Periksa sisa penyimpanan iPhone."
        }
    }
}

enum ImageDecoder {
    /// Membuka JPEG, HEIC, PNG, TIFF, dan RAW dengan orientasi yang sudah benar.
    /// `maxPixel` membatasi memori: file 45 MP utuh bisa memakan 180 MB.
    static func load(_ url: URL, maxPixel: Int) throws -> CGImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(url as CFURL, options) {
            let thumbnail = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ] as CFDictionary
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail) { return image }
        }
        if PhotoFormat.isRaw(url.lastPathComponent), let image = loadRaw(url, maxPixel: maxPixel) { return image }
        throw ImagingError.unreadable(url.lastPathComponent)
    }

    private static func loadRaw(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        let native = max(filter.nativeSize.width, filter.nativeSize.height)
        if native > 0 { filter.scaleFactor = Float(min(1, CGFloat(maxPixel) / native)) }
        guard let output = filter.outputImage else { return nil }
        return FilterEngine.context.createCGImage(output, from: output.extent)
    }

    /// Rasio lebar/tinggi setelah orientasi EXIF diterapkan, tanpa membuka gambar penuh.
    static func aspect(_ url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (info[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? height / width : width / height
    }
}

enum ImageWriter {
    /// JPEG dengan metadata DPI supaya lab foto membaca ukuran cetak yang benar.
    static func jpeg(_ image: CGImage, to url: URL, dpi: Int, quality: Double) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImagingError.writeFailed
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagingError.writeFailed }
        try (data as Data).write(to: url, options: .atomic)
    }

    /// GIF bolak-balik dari beberapa jepretan.
    static func gif(_ frames: [CGImage], to url: URL, secondsPerFrame: Double = 0.45) throws {
        let sequence = frames.count > 2 ? frames + frames.dropFirst().dropLast().reversed() : frames
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, sequence.count, nil) else {
            throw ImagingError.writeFailed
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: secondsPerFrame]] as CFDictionary
        sequence.forEach { CGImageDestinationAddImage(destination, $0, frame) }
        guard CGImageDestinationFinalize(destination) else { throw ImagingError.writeFailed }
        try (data as Data).write(to: url, options: .atomic)
    }
}

enum FilterEngine {
    static let context = CIContext(options: [.cacheIntermediates: false])

    static func apply(_ filter: PhotoFilter, to image: CGImage) -> CGImage {
        guard filter != .original else { return image }
        let input = CIImage(cgImage: image)
        let output: CIImage
        switch filter {
        case .original: output = input
        case .mono: output = input.applyingFilter("CIPhotoEffectMono")
        case .noir: output = input.applyingFilter("CIPhotoEffectNoir")
        case .warm: output = temperature(input, target: 5000)
        case .cool: output = temperature(input, target: 8000)
        case .faded:
            output = input
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.75, kCIInputContrastKey: 0.88, kCIInputBrightnessKey: 0.04])
        case .vivid:
            output = input
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.6])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.06])
        }
        return context.createCGImage(output, from: input.extent) ?? image
    }

    /// `CITemperatureAndTint` memetakan titik netral; target lebih rendah dari 6500 K membuat gambar hangat.
    private static func temperature(_ image: CIImage, target: CGFloat) -> CIImage {
        image.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: 6500, y: 0),
            "inputTargetNeutral": CIVector(x: target, y: 0),
        ])
    }
}
