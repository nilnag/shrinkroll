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
        guard !imageData.isEmpty else {
            throw ShrinkrollServiceError.encodeFailed("Source image data is empty.")
        }

        let clampedQuality = min(1.0, max(0.1, quality.isFinite ? quality : 0.78))
        let maxEdge = max(64, targetMaxLongEdge)

        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            throw ShrinkrollServiceError.encodeFailed("Could not decode source image.")
        }

        let sourceProperties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let srcWidth = (sourceProperties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let srcHeight = (sourceProperties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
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
            renderedImage = thumb
            bakedTransform = true
        } else {
            let decodeOptions: [CFString: Any] = [
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let full = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
                throw ShrinkrollServiceError.encodeFailed("Could not decode image pixels.")
            }
            renderedImage = full
            bakedTransform = false
        }

        var metadata = Self.sanitizedMetadata(
            from: sourceProperties,
            preserveGPS: preserveGPS,
            resetOrientation: bakedTransform
        )
        metadata[kCGImageDestinationLossyCompressionQuality] = clampedQuality

        let supportedTypes = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        let preferredTargets: [(uti: String, ext: String)] = {
            var list: [(String, String)] = []
            if supportedTypes.contains(UTType.heic.identifier) {
                list.append((UTType.heic.identifier, "heic"))
            }
            list.append((UTType.jpeg.identifier, "jpg"))
            return list
        }()

        for target in preferredTargets {
            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("shrinkroll-photo-\(UUID().uuidString)")
                .appendingPathExtension(target.ext)

            if let destination = CGImageDestinationCreateWithURL(
                outputURL as CFURL,
                target.uti as CFString,
                1,
                nil
            ) {
                CGImageDestinationAddImage(destination, renderedImage, metadata as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    let fileSize = Int64((try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    if fileSize > 0 {
                        return (fileURL: outputURL, outputBytes: fileSize)
                    }
                }
            }
            try? FileManager.default.removeItem(at: outputURL)
        }

        throw ShrinkrollServiceError.encodeFailed("Could not encode compressed image.")
    }

    public func computeFeaturePrint(imageData: Data) -> [Float]? {
        guard !imageData.isEmpty else { return nil }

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
        guard !imageData.isEmpty,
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
        preserveGPS: Bool,
        resetOrientation: Bool
    ) -> [CFString: Any] {
        var result = sourceProperties
        result.removeValue(forKey: kCGImagePropertyPixelWidth)
        result.removeValue(forKey: kCGImagePropertyPixelHeight)

        if !preserveGPS {
            result.removeValue(forKey: kCGImagePropertyGPSDictionary)
        }

        if resetOrientation {
            result[kCGImagePropertyOrientation] = 1
            if var tiff = result[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                result[kCGImagePropertyTIFFDictionary] = tiff
            }
        }

        return result
    }
}
