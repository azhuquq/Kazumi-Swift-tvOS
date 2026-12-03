import Foundation
import CryptoKit
import CommonCrypto
import zlib

/// Standard data transforms for provider adapters. No filesystem or process access.
enum TVJavaScriptDataCodec {
    static func unpackWasm(_ packed: String) throws -> Data {
        let alphabet = Array(packed.utf8.prefix(64))
        guard alphabet.count == 64, Set(alphabet).count == 64, packed.utf8.count <= 2 * 1024 * 1024 else { throw TVJavaScriptError.invalidResult }
        let standard = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
        let table = Dictionary(uniqueKeysWithValues: zip(alphabet, standard))
        var encoded: [UInt8] = []
        for byte in packed.utf8.dropFirst(64) {
            guard let mapped = table[byte] else { throw TVJavaScriptError.invalidResult }
            encoded.append(mapped)
        }
        encoded += Array(repeating: 61, count: (4 - encoded.count % 4) % 4)
        guard let compressed = Data(base64Encoded: Data(encoded)) else { throw TVJavaScriptError.invalidResult }
        let data = try gunzip(compressed)
        guard data.prefix(8) == Data([0,97,115,109,1,0,0,0]) else { throw TVJavaScriptError.invalidResult }
        return data
    }

    static func gunzip(_ input: Data, limit: Int = 8 * 1024 * 1024) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw TVJavaScriptError.invalidResult }
        defer { inflateEnd(&stream) }
        return try input.withUnsafeBytes { bytes in
            stream.next_in = UnsafeMutablePointer(mutating: bytes.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            var result = Data(), buffer = [UInt8](repeating: 0, count: 32768)
            while true {
                let status = buffer.withUnsafeMutableBytes { output in
                    stream.next_out = output.bindMemory(to: UInt8.self).baseAddress; stream.avail_out = UInt32(output.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let count = buffer.count - Int(stream.avail_out)
                guard result.count + count <= limit else { throw TVJavaScriptError.limit("decompressed data") }
                result.append(contentsOf: buffer.prefix(count))
                if status == Z_STREAM_END { return result }
                guard status == Z_OK, count > 0 else { throw TVJavaScriptError.invalidResult }
            }
        }
    }

    static func decrypt(hex: String, material: String) throws -> String {
        guard material.utf8.count == 32, hex.utf8.count <= 2 * 1024 * 1024, hex.count % 2 == 0 else { throw TVJavaScriptError.invalidResult }
        let characters = Array(hex); var data = Data()
        for i in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(characters[i...i+1]), radix: 16) else { throw TVJavaScriptError.invalidResult }; data.append(byte)
        }
        let key = Data(material.utf8.prefix(16)), iv = Data(material.utf8.suffix(16))
        var output = Data(count: data.count + kCCBlockSizeAES128), written = 0
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in key.withUnsafeBytes { key in iv.withUnsafeBytes { iv in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        key.baseAddress, kCCKeySizeAES128, iv.baseAddress, input.baseAddress, data.count, out.baseAddress, out.count, &written)
            } } }
        }
        guard status == kCCSuccess, let value = String(data: output.prefix(written), encoding: .utf8) else { throw TVJavaScriptError.invalidResult }
        return value
    }
}
