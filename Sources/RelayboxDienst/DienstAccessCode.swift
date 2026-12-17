import Foundation
import RelayboxCore

/// The access code of the dienst's web page (file `zugangscode` next to `dienst.conf`, rights 0600). Generated, never
/// chosen: 20 characters from 32 easily told apart (5 bit each – 100 bit), drawn with `SystemRandomNumberGenerator`.
/// Shown once when it is made; never in the pool, the repository or a log.
public enum DienstAccessCode {
    /// Digits and lower-case letters without i, l, o and u (Crockford's Base32) – nothing that is easily mixed up.
    public static let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz".unicodeScalars)
    public static let length = 20

    /// A new code.
    public static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    static func generate<G: RandomNumberGenerator>(using generator: inout G) -> String {
        var out = String.UnicodeScalarView()
        for _ in 0..<length { out.append(alphabet[Int.random(in: 0..<alphabet.count, using: &generator)]) }
        return String(out)
    }

    /// Writes a new code into `url` (rights 0600; the folder is created with 0700 when missing) and returns it.
    @discardableResult
    public static func renew(at url: URL) throws -> String {
        try PrivateFiles.makeFolder(url.deletingLastPathComponent())
        let code = generate()
        try PrivateFiles.create(url, with: Data((code + "\n").utf8))
        return code
    }

    /// The code in `url` (without blanks around it); nil when there is no file or it is empty.
    public static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? nil : code
    }
}

/// What tells a changed file from the one read before – time of change, length and a checksum (FNV-1a over the
/// content): the running dienst re-reads its daily limit when `dienst.conf` changed, and drops every session of the
/// web page when `zugangscode` changed. Two files with the same identity are taken as unchanged.
public struct DienstFileIdentity: Equatable, Sendable {
    public var modified: Date?
    public var length: Int
    public var checksum: UInt64

    /// The identity of `url`; nil when it can't be read.
    public static func of(_ url: URL) -> DienstFileIdentity? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return DienstFileIdentity(modified: modified, length: data.count, checksum: fnv1a(data))
    }

    static func fnv1a(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}
