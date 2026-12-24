import Foundation

/// Minimal in-memory reader for ustar / GNU / pax tar archives (as written by Joplin's JEX export).
///
/// Only regular files are returned. Nothing is written to disk, so path traversal in entry names
/// cannot escape anywhere; callers still decide which names they accept.
enum TarReader {
    static let maxEntries = 500_000
    private static let block = 512

    static func entries(_ data: Data) throws -> [(name: String, data: Data)] {
        var result: [(String, Data)] = []
        var offset = 0
        var pendingName: String?
        let bytes = [UInt8](data)
        while offset + block <= bytes.count {
            let header = Array(bytes[offset..<(offset + block)])
            if header.allSatisfy({ $0 == 0 }) { break }
            guard checksumMatches(header) else { throw VaultError.invalidImport("nem tar fájl") }
            let size = try octal(header[124..<136])
            let start = offset + block
            guard size <= bytes.count - start else { throw VaultError.invalidImport("csonka tar fájl") }
            let content = Data(bytes[start..<(start + size)])
            offset = start + ((size + block - 1) / block) * block

            switch header[156] {
            case UInt8(ascii: "L"):
                pendingName = cString(Array(content))
            case UInt8(ascii: "x"):
                if let path = paxPath(content) { pendingName = path }
            case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
                result.append((pendingName ?? headerName(header), content))
                pendingName = nil
                guard result.count <= maxEntries else { throw VaultError.invalidImport("túl sok elem") }
            default:
                pendingName = nil
            }
        }
        return result
    }

    private static func headerName(_ header: [UInt8]) -> String {
        let name = cString(Array(header[0..<100]))
        let isUstar = header[257..<262].elementsEqual("ustar".utf8)
        let prefix = isUstar ? cString(Array(header[345..<500])) : ""
        return prefix.isEmpty ? name : prefix + "/" + name
    }

    private static func cString(_ bytes: [UInt8]) -> String {
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    private static func octal(_ field: ArraySlice<UInt8>) throws -> Int {
        // Base-256 sizes (high bit set) are only needed above 8 GB; refuse them.
        guard let first = field.first, first & 0x80 == 0 else { throw VaultError.invalidImport("túl nagy elem") }
        var value = 0
        for byte in field {
            if byte == 0 || byte == UInt8(ascii: " ") { if value > 0 { break } else { continue } }
            guard (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(byte) else { throw VaultError.invalidImport("nem tar fájl") }
            value = value * 8 + Int(byte - UInt8(ascii: "0"))
            guard value < Int(UInt32.max) * 16 else { throw VaultError.invalidImport("túl nagy elem") }
        }
        return value
    }

    private static func checksumMatches(_ header: [UInt8]) -> Bool {
        guard let stored = try? octal(header[148..<156]) else { return false }
        let sum = header.enumerated().reduce(0) { total, item in
            total + ((148..<156).contains(item.offset) ? 32 : Int(item.element))
        }
        return sum == stored
    }

    /// Reads the `path` record of a pax extended header ("<len> path=<value>\n").
    private static func paxPath(_ content: Data) -> String? {
        let text = String(decoding: content, as: UTF8.self)
        for record in text.split(separator: "\n") {
            guard let space = record.firstIndex(of: " ") else { continue }
            let pair = record[record.index(after: space)...]
            if pair.hasPrefix("path=") { return String(pair.dropFirst(5)) }
        }
        return nil
    }
}
