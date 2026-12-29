import CoreGraphics
import Foundation
import ImageIO
import ShrinkrollCore
import UniformTypeIdentifiers
import Vision

public actor PhotoCompressionEngine {
    public init() {}

    public func compressPhoto(
        imageData: Data,
        targetMaxLongEdge: Int = 2560,
        quality: Double = 0.78,
        preserveGPS: Bool
    ) throws -> (fileURL: URL, outputBytes: Int64) {
        try Task.checkCancellation()
        guard !imageData.isEmpty else {
            throw ShrinkrollServiceError.invalidMedia("Source image data is empty.")
        }

        let clampedQuality = min(1.0, max(0.1, quality.isFinite ? quality : 0.78))
        let maxEdge = max(64, targetMaxLongEdge)

        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw ShrinkrollServiceError.invalidMedia("Could not decode source image.")
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else {
            throw ShrinkrollServiceError.invalidMedia("Source image contains no frames.")
        }
        guard frameCount == 1 else {
            throw ShrinkrollServiceError.invalidMedia("Animated or multi-frame images are not supported.")
        }
        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw ShrinkrollServiceError.invalidMedia("Source image is incomplete or truncated.")
        }

        try Task.checkCancellation()

        // Decode full image BEFORE calling CGImageSourceCopyPropertiesAtIndex: on macOS/iOS,
        // reading properties first can mask `.statusIncomplete` for truncated JPEGs.
        guard let full = CGImageSourceCreateImageAtIndex(
            source,
            0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        ) else {
            throw ShrinkrollServiceError.encodeFailed("Could not decode image pixels.")
        }
        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw ShrinkrollServiceError.invalidMedia("Source image is incomplete or truncated.")
        }

        let sourceProperties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let srcWidth = (sourceProperties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? full.width
        let srcHeight = (sourceProperties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? full.height
        let shouldDownsample = max(srcWidth, srcHeight) > maxEdge

        let renderedImage: CGImage
        let bakedTransform: Bool
        if shouldDownsample {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxEdge,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                throw ShrinkrollServiceError.encodeFailed("Could not resize image.")
            }
            guard CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
            else {
                throw ShrinkrollServiceError.invalidMedia("Source image is incomplete or truncated.")
            }
            renderedImage = thumb
            bakedTransform = true
        } else {
            renderedImage = full
            bakedTransform = false
        }

        try Task.checkCancellation()

        var metadata = Self.sanitizedMetadata(
            from: sourceProperties,
            renderedWidth: renderedImage.width,
            renderedHeight: renderedImage.height,
            preserveGPS: preserveGPS,
            resetOrientation: bakedTransform
        )
        metadata[kCGImageDestinationLossyCompressionQuality] = clampedQuality

        let supportedTypes = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        var preferredTargets: [(uti: String, ext: String)] = []
        if supportedTypes.contains(UTType.heic.identifier) {
            preferredTargets.append((UTType.heic.identifier, "heic"))
        }
        preferredTargets.append((UTType.jpeg.identifier, "jpg"))

        let sourceByteCount = Int64(imageData.count)
        for target in preferredTargets {
            try Task.checkCancellation()
            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("shrinkroll-photo-\(UUID().uuidString)")
                .appendingPathExtension(target.ext)

            guard let destination = CGImageDestinationCreateWithURL(
                outputURL as CFURL,
                target.uti as CFString,
                1,
                nil
            ) else {
                try? FileManager.default.removeItem(at: outputURL)
                continue
            }

            CGImageDestinationAddImage(destination, renderedImage, metadata as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: outputURL)
                continue
            }

            if Task.isCancelled {
                try? FileManager.default.removeItem(at: outputURL)
                throw CancellationError()
            }

            let fileSize = Int64((try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard fileSize > 0, fileSize < sourceByteCount else {
                try? FileManager.default.removeItem(at: outputURL)
                throw ShrinkrollServiceError.invalidMedia("Compressed copy was not smaller than the original.")
            }

            if !preserveGPS {
                do {
                    try Self.verifyMetadataStripped(at: outputURL)
                } catch {
                    try? FileManager.default.removeItem(at: outputURL)
                    throw error
                }
            }

            if Task.isCancelled {
                try? FileManager.default.removeItem(at: outputURL)
                throw CancellationError()
            }

            return (fileURL: outputURL, outputBytes: fileSize)
        }

        throw ShrinkrollServiceError.encodeFailed("Could not encode compressed image.")
    }

    public func computeFeaturePrint(imageData: Data) -> [Float]? {
        guard !Task.isCancelled, !imageData.isEmpty else { return nil }

        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(data: imageData, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observation = request.results?.first as? VNFeaturePrintObservation,
              observation.elementCount > 0
        else {
            return nil
        }

        let count = observation.elementCount
        let rawData = observation.data

        switch observation.elementType {
        case .float:
            let stride = MemoryLayout<Float>.stride
            guard rawData.count >= count * stride else { return nil }
            let values: [Float] = rawData.withUnsafeBytes { buffer in
                var result: [Float] = []
                result.reserveCapacity(count)
                for idx in 0..<count {
                    let val = buffer.loadUnaligned(fromByteOffset: idx * stride, as: Float.self)
                    guard val.isFinite else { return [] }
                    result.append(val)
                }
                return result
            }
            return values.count == count ? values : nil

        case .double:
            let stride = MemoryLayout<Double>.stride
            guard rawData.count >= count * stride else { return nil }
            let values: [Float] = rawData.withUnsafeBytes { buffer in
                var result: [Float] = []
                result.reserveCapacity(count)
                for idx in 0..<count {
                    let val = buffer.loadUnaligned(fromByteOffset: idx * stride, as: Double.self)
                    guard val.isFinite else { return [] }
                    result.append(Float(val))
                }
                return result
            }
            return values.count == count ? values : nil

        case .unknown:
            return nil

        @unknown default:
            return nil
        }
    }

    public func computeSharpnessEstimate(imageData: Data) -> Double {
        guard !Task.isCancelled,
              !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            return 0.0
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return 0.0
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width >= 3, height >= 3 else {
            return 0.0
        }

        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let rendered = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  )
            else {
                return false
            }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        guard rendered else { return 0.0 }

        var sum: Double = 0.0
        var sumSq: Double = 0.0
        let sampleCount = (width - 2) * (height - 2)

        for y in 1..<(height - 1) {
            let rowOffset = y * width
            let prevRow = (y - 1) * width
            let nextRow = (y + 1) * width
            for x in 1..<(width - 1) {
                let center = Int(pixels[rowOffset + x])
                let laplacian = Double(
                    (center << 2)
                        - Int(pixels[rowOffset + x - 1])
                        - Int(pixels[rowOffset + x + 1])
                        - Int(pixels[prevRow + x])
                        - Int(pixels[nextRow + x])
                )
                sum += laplacian
                sumSq += laplacian * laplacian
            }
        }

        guard sampleCount > 0 else { return 0.0 }
        let countDouble = Double(sampleCount)
        let mean = sum / countDouble
        let variance = (sumSq / countDouble) - (mean * mean)
        return variance.isFinite ? max(0.0, variance) : 0.0
    }

    // MARK: - Private Helpers

    private nonisolated static func sanitizedMetadata(
        from sourceProperties: [CFString: Any],
        renderedWidth: Int,
        renderedHeight: Int,
        preserveGPS: Bool,
        resetOrientation: Bool
    ) -> [CFString: Any] {
        if preserveGPS {
            var result = sourceProperties
            result.removeValue(forKey: kCGImagePropertyPixelWidth)
            result.removeValue(forKey: kCGImagePropertyPixelHeight)
            if resetOrientation {
                result[kCGImagePropertyOrientation] = 1
                if var tiff = result[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                    tiff[kCGImagePropertyTIFFOrientation] = 1
                    result[kCGImagePropertyTIFFDictionary] = tiff
                }
            }
            return result
        }

        // Strict allowlist when preserveGPS == false: strip {GPS}, {IPTC}, {TIFF}, {ExifAux}, UserComment, etc.
        var allowlisted: [CFString: Any] = [
            kCGImagePropertyPixelWidth: renderedWidth,
            kCGImagePropertyPixelHeight: renderedHeight
        ]
        if resetOrientation {
            allowlisted[kCGImagePropertyOrientation] = 1
        } else if let orientation = sourceProperties[kCGImagePropertyOrientation] {
            allowlisted[kCGImagePropertyOrientation] = orientation
        }
        if let colorModel = sourceProperties[kCGImagePropertyColorModel] {
            allowlisted[kCGImagePropertyColorModel] = colorModel
        }
        if let profileName = sourceProperties[kCGImagePropertyProfileName] {
            allowlisted[kCGImagePropertyProfileName] = profileName
        }

        if let sourceExif = sourceProperties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let allowedExifKeys: [CFString] = [
                kCGImagePropertyExifDateTimeOriginal,
                kCGImagePropertyExifDateTimeDigitized,
                kCGImagePropertyExifSubsecTimeOriginal,
                kCGImagePropertyExifOffsetTimeOriginal
            ]
            var filteredExif: [CFString: Any] = [:]
            for key in allowedExifKeys {
                if let value = sourceExif[key] {
                    filteredExif[key] = value
                }
            }
            if !filteredExif.isEmpty {
                allowlisted[kCGImagePropertyExifDictionary] = filteredExif
            }
        }
        return allowlisted
    }

    private nonisolated static func verifyMetadataStripped(at url: URL) throws {
        guard let destSource = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(destSource, 0, nil) as? [CFString: Any]
        else {
            throw ShrinkrollServiceError.metadataStripFailed("Could not inspect exported image metadata.")
        }
        if props[kCGImagePropertyGPSDictionary] != nil {
            throw ShrinkrollServiceError.metadataStripFailed("GPS metadata remained in exported image.")
        }
        if props[kCGImagePropertyIPTCDictionary] != nil {
            throw ShrinkrollServiceError.metadataStripFailed("IPTC metadata remained in exported image.")
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifUserComment] != nil
        {
            throw ShrinkrollServiceError.metadataStripFailed("EXIF UserComment remained in exported image.")
        }
    }
}
