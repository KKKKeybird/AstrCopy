import CryptoKit
import Foundation

/// A manifest contains standard whole-file digests, not concatenated block
/// digests. For one-block files the existing SHA-256 is already sufficient.
struct FileChecksum {
    private var hash = SHA256()
    private var single: Data?
    private let multiple: Bool

    init(size: Int64) {
        multiple = size > Int64(CopyWorker.blockSize)
    }

    mutating func accept(_ data: Data, digest: Data) {
        if multiple { hash.update(data: data) } else { single = digest }
    }

    mutating func finish() -> String {
        Self.hex(single ?? Data(hash.finalize()))
    }

    static func hex(_ bytes: Data) -> String {
        let hex = Array("0123456789abcdef".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(64)
        for byte in bytes {
            output.append(hex[Int(byte >> 4)])
            output.append(hex[Int(byte & 15)])
        }
        return String(decoding: output, as: UTF8.self)
    }
}
