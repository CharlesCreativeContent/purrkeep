import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

struct SHA256Hasher {
    private var state = SHA256()

    mutating func update(_ data: Data) { state.update(data: data) }
    func hex() -> String { Self.hex(state.finalize()) }

    static func hash(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }
}
