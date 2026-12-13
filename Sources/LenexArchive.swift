import Foundation
import zlib

struct EntryError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum LenexArchive {
    static let maxXML = 24 * 1024 * 1024
    static let maxFile = 32 * 1024 * 1024
    private static let broken = EntryError("Архив повреждён или использует неподдерживаемый формат ZIP.")

    static func xml(from file: Data) throws -> Data {
        guard file.count <= maxFile else { throw EntryError("Файл превышает 32 МБ.") }
        guard file.starts(with: [0x50, 0x4b]) else {
            guard file.count <= maxXML else { throw EntryError("Документ LENEX превышает 24 МБ.") }
            return file
        }

        guard file.count >= 22 else { throw broken }
        func u16(_ i: Int) -> Int { Int(file[i]) | (Int(file[i + 1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }

        let end = stride(from: file.count - 22, through: max(0, file.count - 65_557), by: -1).first {
            u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == file.count
        }
        guard let endIndex = end, u16(endIndex + 4) == 0, u16(endIndex + 6) == 0,
              u16(endIndex + 8) == u16(endIndex + 10), u16(endIndex + 10) <= 2048 else { throw broken }
        let start = u32(endIndex + 16)
        let centralEnd = start + u32(endIndex + 12)
        guard centralEnd <= endIndex else { throw broken }

        var cursor = start
        var members: [Data] = []
        for _ in 0..<u16(endIndex + 10) {
            guard cursor + 46 <= centralEnd, u32(cursor) == 0x02014b50 else { throw broken }
            let nameStart = cursor + 46
            let nameEnd = nameStart + u16(cursor + 28)
            let next = nameEnd + u16(cursor + 30) + u16(cursor + 32)
            guard next <= centralEnd else { throw broken }
            defer { cursor = next }

            let name = String(decoding: file[nameStart..<nameEnd], as: UTF8.self).lowercased()
            guard !name.hasPrefix("__macosx/"),
                  name.hasSuffix(".lef") || name.hasSuffix(".xml") else { continue }
            guard members.isEmpty else { throw EntryError("В архиве несколько документов LENEX. Откройте нужный LEF отдельно.") }

            let flags = u16(cursor + 8)
            let method = u16(cursor + 10)
            let size = u32(cursor + 24)
            let compressed = u32(cursor + 20)
            let local = u32(cursor + 42)
            guard flags & 1 == 0, size > 0, size <= maxXML, local + 30 <= start,
                  u32(local) == 0x04034b50, u16(local + 8) == method else { throw broken }
            let payload = local + 30 + u16(local + 26) + u16(local + 28)
            guard payload + compressed <= start else { throw broken }
            let packed = file.subdata(in: payload..<(payload + compressed))
            let raw: Data
            switch method {
            case 0:
                guard compressed == size else { throw broken }
                raw = packed
            case 8:
                raw = try inflateRaw(packed, size: size)
            default:
                throw broken
            }
            guard checksum(raw) == UInt32(u32(cursor + 16)) else { throw broken }
            members.append(raw)
        }
        guard cursor == centralEnd else { throw broken }
        guard let raw = members.first else { throw EntryError("В архиве нет файла LEF или XML.") }
        return raw
    }

    private static func inflateRaw(_ packed: Data, size: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw broken }
        defer { inflateEnd(&stream) }
        var result = Data(count: size)
        let status = packed.withUnsafeBytes { input in
            result.withUnsafeMutableBytes { output in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(packed.count)
                stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(size)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size, stream.total_in == packed.count else { throw broken }
        return result
    }

    static func lxf(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= maxXML else { throw EntryError("Документ LENEX превышает 24 МБ.") }
        let name = Data("entry.lef".utf8)
        let size = UInt32(data.count)
        let crc = checksum(data)
        var file = Data()
        file.put(UInt32(0x04034b50))
        for value in [20, 0, 0, 0, 33] as [UInt16] { file.put(value) }
        for value in [crc, size, size] { file.put(value) }
        file.put(UInt16(name.count))
        file.put(UInt16(0))
        file.append(name)
        file.append(data)

        let central = UInt32(file.count)
        file.put(UInt32(0x02014b50))
        for value in [20, 20, 0, 0, 0, 33] as [UInt16] { file.put(value) }
        for value in [crc, size, size] { file.put(value) }
        for value in [UInt16(name.count), 0, 0, 0, 0] { file.put(value) }
        file.put(UInt32(0))
        file.put(UInt32(0))
        file.append(name)
        let length = UInt32(file.count) - central

        file.put(UInt32(0x06054b50))
        for value in [0, 0, 1, 1] as [UInt16] { file.put(value) }
        file.put(length)
        file.put(central)
        file.put(UInt16(0))
        return file
    }

    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(data.count)))
        }
    }
}

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ number: T) {
        var value = number.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
