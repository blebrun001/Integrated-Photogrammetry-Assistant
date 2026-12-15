import Foundation
import CryptoKit

public enum FileHasher {
    public static func sha256(of url: URL) throws -> String { try digest(url, SHA256()) }
    public static func md5(of url: URL) throws -> String { try digest(url, Insecure.MD5()) }
    public static func sha1(of url: URL) throws -> String { try digest(url, Insecure.SHA1()) }

    private static func digest<H: HashFunction>(_ url: URL, _ initial: H) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = initial
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
