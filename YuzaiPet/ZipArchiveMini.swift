import Compression
import Foundation

/// Pure-Swift minimal ZIP reader (Store + Deflate) & writer (Store)
/// 100% compatible with Android `MemoryBookStore` ZIP backups (`memory_book_v1.json` + `images/*.webp`).
enum ZipArchiveMini {
    struct Entry {
        let name: String
        let data: Data
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data {
            let idx = Int((crc ^ UInt32(b)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    /// Creates a standard forward-slash ZIP (Store method 0) readable by Android ZipInputStream & macOS/Windows.
    static func createZip(entries: [Entry]) -> Data {
        var out = Data()
        var centralDir = Data()

        for entry in entries {
            let nameData = Data(entry.name.replacingOccurrences(of: "\\", with: "/").utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localOffset = UInt32(out.count)

            // Local file header (30 bytes + name)
            appendUInt32(&out, 0x04034B50)
            appendUInt16(&out, 20)        // version needed
            appendUInt16(&out, 0x0800)    // UTF-8 filename flag
            appendUInt16(&out, 0)         // method: store
            appendUInt16(&out, 0)         // mod time
            appendUInt16(&out, 0)         // mod date
            appendUInt32(&out, crc)
            appendUInt32(&out, size)
            appendUInt32(&out, size)
            appendUInt16(&out, UInt16(nameData.count))
            appendUInt16(&out, 0)         // extra len
            out.append(nameData)
            out.append(entry.data)

            // Central directory header (46 bytes + name)
            appendUInt32(&centralDir, 0x02014B50)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 0x0800)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, crc)
            appendUInt32(&centralDir, size)
            appendUInt32(&centralDir, size)
            appendUInt16(&centralDir, UInt16(nameData.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(out.count)
        let cdSize = UInt32(centralDir.count)
        out.append(centralDir)

        // End of central directory record (22 bytes)
        appendUInt32(&out, 0x06054B50)
        appendUInt16(&out, 0)
        appendUInt16(&out, 0)
        appendUInt16(&out, UInt16(entries.count))
        appendUInt16(&out, UInt16(entries.count))
        appendUInt32(&out, cdSize)
        appendUInt32(&out, cdOffset)
        appendUInt16(&out, 0)

        return out
    }

    /// Reads entries from a ZIP archive (supports Store=0 and Deflate=8, including Android ZipOutputStream output).
    static func readZip(data: Data) -> [Entry] {
        guard data.count >= 22 else { return [] }
        // Locate End of Central Directory (EOCD) scanning backwards
        let minStart = max(0, data.count - 65557)
        var eocdOffset = -1
        var i = data.count - 22
        while i >= minStart {
            if readUInt32(data, i) == 0x06054B50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard eocdOffset >= 0 else { return [] }

        let totalEntries = Int(readUInt16(data, eocdOffset + 10))
        let cdOffset = Int(readUInt32(data, eocdOffset + 16))
        var cursor = cdOffset
        var result: [Entry] = []

        for _ in 0..<totalEntries {
            guard cursor + 46 <= data.count, readUInt32(data, cursor) == 0x02014B50 else { break }
            let method = readUInt16(data, cursor + 10)
            let compSize = Int(readUInt32(data, cursor + 20))
            let uncompSize = Int(readUInt32(data, cursor + 24))
            let nameLen = Int(readUInt16(data, cursor + 28))
            let extraLen = Int(readUInt16(data, cursor + 30))
            let commentLen = Int(readUInt16(data, cursor + 32))
            let localOffset = Int(readUInt32(data, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= data.count else { break }
            let name = String(data: data.subdata(in: nameStart..<(nameStart + nameLen)), encoding: .utf8) ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            if name.hasSuffix("/") || localOffset + 30 > data.count { continue }
            guard readUInt32(data, localOffset) == 0x04034B50 else { continue }
            let localNameLen = Int(readUInt16(data, localOffset + 26))
            let localExtraLen = Int(readUInt16(data, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compSize <= data.count else { continue }

            let compressed = data.subdata(in: dataStart..<(dataStart + compSize))
            if method == 0 {
                result.append(Entry(name: name, data: compressed))
            } else if method == 8 {
                if let inflated = inflateRawDeflate(compressed, expectedSize: uncompSize) {
                    result.append(Entry(name: name, data: inflated))
                }
            }
        }
        return result
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        let cap = max(expectedSize + 64, compressed.count * 4, 4096)
        var dst = Data(count: cap)
        let decodedCount = dst.withUnsafeMutableBytes { dstPtr -> Int in
            compressed.withUnsafeBytes { srcPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase, cap,
                    srcBase, compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0 else { return nil }
        dst.count = decodedCount
        return dst
    }

    private static func appendUInt16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func readUInt16(_ d: Data, _ offset: Int) -> UInt16 {
        UInt16(d[offset]) | (UInt16(d[offset + 1]) << 8)
    }

    private static func readUInt32(_ d: Data, _ offset: Int) -> UInt32 {
        UInt32(d[offset])
            | (UInt32(d[offset + 1]) << 8)
            | (UInt32(d[offset + 2]) << 16)
            | (UInt32(d[offset + 3]) << 24)
    }
}
