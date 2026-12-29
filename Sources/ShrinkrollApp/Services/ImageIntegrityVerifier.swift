import CoreGraphics
import Foundation
import ImageIO

/// Verifies single-frame image completeness by combining container structure verification
/// (JPEG markers/EOI, PNG chunks/IEND, HEIC/ISO-BMFF boxes + `meta`/`iloc` extents)
/// with full ImageIO pixel decoding before reading any properties.
public enum ImageIntegrityVerifier: Sendable {
    /// Decodes a single-frame still image and verifies both container structure and full decode status.
    /// Callers may safely read `CGImageSourceCopyPropertiesAtIndex` only AFTER this method succeeds.
    public static func decodeAndVerifySingleFrame(data: Data) throws -> (source: CGImageSource, image: CGImage) {
        guard !data.isEmpty else {
            throw ShrinkrollServiceError.invalidMedia("Source image data is empty.")
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ShrinkrollServiceError.invalidMedia("Could not decode source image.")
        }

        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else {
            throw ShrinkrollServiceError.invalidMedia("Source image contains no frames.")
        }
        guard frameCount == 1 else {
            throw ShrinkrollServiceError.invalidMedia("Animated or multi-frame images are not supported.")
        }

        guard verifyContainerIntegrity(data: data) else {
            throw ShrinkrollServiceError.invalidMedia("Source image container is incomplete or truncated.")
        }

        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw ShrinkrollServiceError.invalidMedia("Source image is incomplete or truncated.")
        }

        // Decode full pixel buffer BEFORE any CGImageSourceCopyPropertiesAtIndex call.
        guard let image = CGImageSourceCreateImageAtIndex(
            source,
            0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        ),
            image.width > 0,
            image.height > 0
        else {
            throw ShrinkrollServiceError.invalidMedia("Could not decode image pixels.")
        }

        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw ShrinkrollServiceError.invalidMedia("Source image is incomplete or truncated.")
        }

        return (source, image)
    }

    /// Returns `true` only when the data represents a complete, intact single-frame still image.
    public static func verifySingleFrameComplete(data: Data) -> Bool {
        do {
            _ = try decodeAndVerifySingleFrame(data: data)
            return true
        } catch {
            return false
        }
    }

    /// Performs format-specific container structure validation on raw image bytes.
    /// Returns `true` for formats without a custom container walker (e.g. TIFF), relying on full decode.
    public static func verifyContainerIntegrity(data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        return data.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return false }
            let bytes = UnsafeBufferPointer(start: base, count: rawBuffer.count)

            if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8 {
                return verifyJPEG(bytes)
            }
            if bytes.count >= 8
                && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
                && bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A
            {
                return verifyPNG(bytes)
            }
            if bytes.count >= 12
                && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70
            {
                return verifyISOBMFF(bytes)
            }
            // Fallback for TIFF and other still formats: rely on decode-first ImageIO validation.
            return true
        }
    }

    // MARK: - JPEG

    private static func verifyJPEG(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        guard count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return false }

        var pos = 2
        var sawSOS = false

        while pos < count {
            guard bytes[pos] == 0xFF else { return false }
            while pos < count && bytes[pos] == 0xFF {
                pos += 1
            }
            guard pos < count else { return false }

            let marker = bytes[pos]
            pos += 1

            if marker == 0x00 || marker == 0xFF {
                return false
            }

            if marker == 0xD9 {
                // EOI found (trailing bytes after EOI are allowed).
                return sawSOS
            }

            // Standalone markers without payload length.
            if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) {
                continue
            }

            // Variable-length segment: 2-byte big-endian length includes the length field itself.
            guard pos + 2 <= count else { return false }
            let segLen = (Int(bytes[pos]) << 8) | Int(bytes[pos + 1])
            guard segLen >= 2 else { return false }
            let (segEnd, overflow) = pos.addingReportingOverflow(segLen)
            guard !overflow, segEnd <= count else { return false }
            pos = segEnd

            if marker == 0xDA {
                sawSOS = true
                // Scan entropy-coded segment until an unstuffed non-RST marker.
                var foundNextMarker = false
                while pos < count {
                    if bytes[pos] != 0xFF {
                        pos += 1
                        continue
                    }
                    var next = pos + 1
                    while next < count && bytes[next] == 0xFF {
                        next += 1
                    }
                    guard next < count else { return false }

                    let scanMarker = bytes[next]
                    if scanMarker == 0x00 || (0xD0...0xD7).contains(scanMarker) {
                        // Stuffed 0xFF 0x00 or restart marker RST0..RST7.
                        pos = next + 1
                        continue
                    }
                    if scanMarker == 0xD9 {
                        // Unstuffed EOI after SOS; trailing bytes after EOI are harmless.
                        return true
                    }
                    // Another marker (e.g., DHT/SOS in progressive JPEG) begins right before `scanMarker`.
                    pos = next - 1
                    foundNextMarker = true
                    break
                }
                if !foundNextMarker {
                    return false
                }
            }
        }

        return false
    }

    // MARK: - PNG

    private static func verifyPNG(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        guard count >= 8 else { return false }

        var pos = 8
        var sawIHDR = false
        var sawIDAT = false
        var sawIEND = false

        let typeIHDR: UInt32 = 0x49484452
        let typeIDAT: UInt32 = 0x49444154
        let typeIEND: UInt32 = 0x49454E44

        while pos < count {
            guard count - pos >= 12 else { return false }
            let chunkLen = UInt64(readUInt32BE(bytes, at: pos))
            let chunkType = readUInt32BE(bytes, at: pos + 4)

            // Total chunk size = 4 (len) + 4 (type) + chunkLen + 4 (CRC)
            let totalChunkBytes = chunkLen &+ 12
            guard totalChunkBytes >= 12,
                  UInt64(count - pos) >= totalChunkBytes
            else {
                return false
            }

            if chunkType == typeIHDR {
                sawIHDR = true
            } else if chunkType == typeIDAT {
                sawIDAT = true
            } else if chunkType == typeIEND {
                guard chunkLen == 0 else { return false }
                sawIEND = true
                return sawIHDR && sawIDAT && sawIEND
            }

            pos += Int(totalChunkBytes)
        }

        return false
    }

    // MARK: - HEIC / HEIF (ISO-BMFF)

    private struct BoxHeader {
        let type: UInt32
        let payloadStart: Int
        let boxEnd: Int
    }

    private static func verifyISOBMFF(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        guard count >= 12 else { return false }

        let typeFtyp: UInt32 = 0x66747970
        let typeMeta: UInt32 = 0x6D657461
        let typeMdat: UInt32 = 0x6D646174

        var pos = 0
        var sawFtyp = false
        var sawMeta = false
        var sawMdat = false
        var sawIdat = false
        var sawValidIloc = false

        while pos < count {
            guard let box = readBoxHeader(bytes, offset: pos, containerEnd: count) else {
                return false
            }

            if box.type == typeFtyp {
                sawFtyp = true
            } else if box.type == typeMdat {
                sawMdat = true
            } else if box.type == typeMeta {
                sawMeta = true
                let metaCheck = verifyMetaBox(bytes, payloadStart: box.payloadStart, boxEnd: box.boxEnd, fileSize: count)
                guard metaCheck.valid else { return false }
                if metaCheck.hasIdat { sawIdat = true }
                if metaCheck.hasIloc { sawValidIloc = true }
            }

            guard box.boxEnd > pos else { return false }
            pos = box.boxEnd
        }

        return sawFtyp && sawMeta && sawValidIloc && (sawMdat || sawIdat)
    }

    private static func verifyMetaBox(
        _ bytes: UnsafeBufferPointer<UInt8>,
        payloadStart: Int,
        boxEnd: Int,
        fileSize: Int
    ) -> (valid: Bool, hasIloc: Bool, hasIdat: Bool) {
        // `meta` is a FullBox: 4 bytes (version + flags) before child boxes.
        guard boxEnd - payloadStart >= 4 else { return (false, false, false) }
        var pos = payloadStart + 4

        let typeIloc: UInt32 = 0x696C6F63
        let typeIdat: UInt32 = 0x69646174

        var ilocRange: Range<Int>?
        var idatRange: Range<Int>?

        while pos < boxEnd {
            guard let child = readBoxHeader(bytes, offset: pos, containerEnd: boxEnd) else {
                return (false, false, false)
            }
            if child.type == typeIloc {
                ilocRange = child.payloadStart..<child.boxEnd
            } else if child.type == typeIdat {
                idatRange = child.payloadStart..<child.boxEnd
            }
            guard child.boxEnd > pos else { return (false, false, false) }
            pos = child.boxEnd
        }

        guard let ilocRange else {
            return (false, false, idatRange != nil)
        }

        let ilocOK = verifyIlocBox(bytes, range: ilocRange, idatRange: idatRange, fileSize: fileSize)
        return (ilocOK, ilocOK, idatRange != nil)
    }

    private static func verifyIlocBox(
        _ bytes: UnsafeBufferPointer<UInt8>,
        range: Range<Int>,
        idatRange: Range<Int>?,
        fileSize: Int
    ) -> Bool {
        var pos = range.lowerBound
        let end = range.upperBound

        // FullBox header (4) + size nibbles (2)
        guard end - pos >= 6 else { return false }
        let version = bytes[pos]
        guard version <= 2 else { return false }
        pos += 4

        let offsetSize = Int(bytes[pos] >> 4)
        let lengthSize = Int(bytes[pos] & 0x0F)
        let baseOffsetSize = Int(bytes[pos + 1] >> 4)
        let indexSize = (version == 1 || version == 2) ? Int(bytes[pos + 1] & 0x0F) : 0
        pos += 2

        let validSizes: Set<Int> = [0, 4, 8]
        guard validSizes.contains(offsetSize),
              validSizes.contains(lengthSize),
              validSizes.contains(baseOffsetSize),
              validSizes.contains(indexSize)
        else {
            return false
        }

        let itemCount: Int
        if version < 2 {
            guard end - pos >= 2 else { return false }
            itemCount = Int(readUInt16BE(bytes, at: pos))
            pos += 2
        } else {
            guard end - pos >= 4 else { return false }
            let rawCount = readUInt32BE(bytes, at: pos)
            guard rawCount <= 1_000_000 else { return false }
            itemCount = Int(rawCount)
            pos += 4
        }

        var verifiedExtents = 0

        for _ in 0..<itemCount {
            // item_ID
            let idSize = version < 2 ? 2 : 4
            guard end - pos >= idSize else { return false }
            pos += idSize

            // construction_method (v1/v2)
            let constructionMethod: UInt8
            if version == 1 || version == 2 {
                guard end - pos >= 2 else { return false }
                constructionMethod = bytes[pos + 1] & 0x0F
                pos += 2
            } else {
                constructionMethod = 0
            }

            // data_reference_index
            guard end - pos >= 2 else { return false }
            let dataRefIndex = readUInt16BE(bytes, at: pos)
            pos += 2

            // base_offset
            guard let baseOffset = readVarUIntBE(bytes, at: &pos, end: end, byteCount: baseOffsetSize) else {
                return false
            }

            // extent_count
            guard end - pos >= 2 else { return false }
            let extentCount = Int(readUInt16BE(bytes, at: pos))
            pos += 2

            for _ in 0..<extentCount {
                if (version == 1 || version == 2) && indexSize > 0 {
                    guard readVarUIntBE(bytes, at: &pos, end: end, byteCount: indexSize) != nil else {
                        return false
                    }
                }
                guard let extentOffset = readVarUIntBE(bytes, at: &pos, end: end, byteCount: offsetSize),
                      let extentLength = readVarUIntBE(bytes, at: &pos, end: end, byteCount: lengthSize)
                else {
                    return false
                }

                // Validate bounds for local extents (`data_reference_index == 0`).
                if dataRefIndex == 0 {
                    switch constructionMethod {
                    case 0:
                        let (start, ov1) = baseOffset.addingReportingOverflow(extentOffset)
                        let (finish, ov2) = start.addingReportingOverflow(extentLength)
                        guard !ov1, !ov2, finish <= UInt64(fileSize) else { return false }
                        verifiedExtents += 1
                    case 1:
                        guard let idatRange else { return false }
                        let (start, ov1) = baseOffset.addingReportingOverflow(extentOffset)
                        let (finish, ov2) = start.addingReportingOverflow(extentLength)
                        guard !ov1, !ov2, finish <= UInt64(idatRange.count) else { return false }
                        verifiedExtents += 1
                    case 2:
                        // Item-offset construction references another item's extents.
                        verifiedExtents += 1
                    default:
                        return false
                    }
                }
            }
        }

        return pos <= end && verifiedExtents > 0
    }

    private static func readBoxHeader(
        _ bytes: UnsafeBufferPointer<UInt8>,
        offset: Int,
        containerEnd: Int
    ) -> BoxHeader? {
        guard containerEnd - offset >= 8 else { return nil }
        let size32 = readUInt32BE(bytes, at: offset)
        let type = readUInt32BE(bytes, at: offset + 4)

        var headerSize = 8
        let boxEnd: Int

        if size32 == 1 {
            guard containerEnd - offset >= 16 else { return nil }
            let size64 = readUInt64BE(bytes, at: offset + 8)
            guard size64 >= 16, size64 <= UInt64(containerEnd - offset) else { return nil }
            headerSize = 16
            boxEnd = offset + Int(size64)
        } else if size32 == 0 {
            boxEnd = containerEnd
        } else {
            guard size32 >= 8, UInt64(size32) <= UInt64(containerEnd - offset) else { return nil }
            boxEnd = offset + Int(size32)
        }

        // Extended UUID box type carries 16-byte usertype after header.
        let typeUUID: UInt32 = 0x75756964
        if type == typeUUID {
            guard boxEnd - offset >= headerSize + 16 else { return nil }
            headerSize += 16
        }

        let payloadStart = offset + headerSize
        guard payloadStart <= boxEnd else { return nil }
        return BoxHeader(type: type, payloadStart: payloadStart, boxEnd: boxEnd)
    }

    // MARK: - Big-Endian Integer Helpers

    private static func readUInt16BE(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private static func readUInt32BE(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func readUInt64BE(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt64 {
        (UInt64(readUInt32BE(bytes, at: offset)) << 32)
            | UInt64(readUInt32BE(bytes, at: offset + 4))
    }

    private static func readVarUIntBE(
        _ bytes: UnsafeBufferPointer<UInt8>,
        at pos: inout Int,
        end: Int,
        byteCount: Int
    ) -> UInt64? {
        switch byteCount {
        case 0:
            return 0
        case 4:
            guard end - pos >= 4 else { return nil }
            let val = UInt64(readUInt32BE(bytes, at: pos))
            pos += 4
            return val
        case 8:
            guard end - pos >= 8 else { return nil }
            let val = readUInt64BE(bytes, at: pos)
            pos += 8
            return val
        default:
            return nil
        }
    }
}
