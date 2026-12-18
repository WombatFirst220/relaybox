import Foundation

/// An IPv4 or IPv6 address as bytes (4 or 16) – parsed and written in Swift alone (no system call), so the check
/// against `ERLAUBTE_NETZE` is a pure function. An IPv4 address mapped into IPv6 (`::ffff:192.0.2.1`, what a socket
/// listening on `::` reports for an IPv4 sender) counts as the IPv4 address.
public struct IPAddress: Equatable, Hashable, Sendable, CustomStringConvertible {
    public let bytes: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count == 4 || bytes.count == 16 else { return nil }
        if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
            self.bytes = Array(bytes[12..<16])
        } else {
            self.bytes = bytes
        }
    }

    public var isIPv4: Bool { bytes.count == 4 }

    /// `127.0.0.0/8` or `::1`.
    public var isLoopback: Bool {
        isIPv4 ? bytes[0] == 127 : bytes == [UInt8](repeating: 0, count: 15) + [1]
    }

    /// `0.0.0.0` or `::`.
    public var isUnspecified: Bool { bytes.allSatisfy { $0 == 0 } }

    /// `192.0.2.1`, `fd7a:115c:a1e0::1` (RFC 5952: lower case, the longest run of zero groups as `::`), a zone
    /// (`%eth0`) is not part of it.
    public var description: String {
        if isIPv4 { return bytes.map(String.init).joined(separator: ".") }
        var groups: [UInt16] = []
        for i in stride(from: 0, to: 16, by: 2) { groups.append(UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])) }
        // the longest run of at least two zero groups
        var bestStart = -1, bestLength = 0, start = -1
        for (i, group) in groups.enumerated() {
            if group == 0 {
                if start < 0 { start = i }
                if i - start + 1 > bestLength { bestStart = start; bestLength = i - start + 1 }
            } else {
                start = -1
            }
        }
        let text = groups.map { String($0, radix: 16) }
        guard bestLength >= 2 else { return text.joined(separator: ":") }
        let head = text[0..<bestStart].joined(separator: ":")
        let tail = text[(bestStart + bestLength)...].joined(separator: ":")
        return head + "::" + tail
    }

    /// `192.0.2.1`, `::1`, `fd7a:115c:a1e0::1`, `::ffff:192.0.2.1`, `[::1]`; a zone (`fe80::1%eth0`) is dropped.
    public init?(_ text: String) {
        var raw = text.trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("["), raw.hasSuffix("]") { raw = String(raw.dropFirst().dropLast()) }
        if let percent = raw.firstIndex(of: "%") { raw = String(raw[..<percent]) }
        if let v4 = Self.parseIPv4(raw) {
            self.init(bytes: v4)
        } else if let v6 = Self.parseIPv6(raw) {
            self.init(bytes: v6)
        } else {
            return nil
        }
    }

    /// Four decimal parts 0–255, no leading zeros (`010` could be read as octal elsewhere).
    static func parseIPv4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        for part in parts {
            guard (1...3).contains(part.count), part.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
                  part.count == 1 || part.first != "0", let number = Int(part), number <= 255 else { return nil }
            out.append(UInt8(number))
        }
        return out
    }

    static func parseIPv6(_ text: String) -> [UInt8]? {
        guard text.contains(":"), text.count <= 45 else { return nil }
        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        func groups(_ part: String, allowIPv4: Bool) -> [UInt16]? {
            if part.isEmpty { return [] }
            var out: [UInt16] = []
            let pieces = part.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            for (index, piece) in pieces.enumerated() {
                if allowIPv4, index == pieces.count - 1, piece.contains(".") {
                    guard let v4 = parseIPv4(piece) else { return nil }
                    out.append(UInt16(v4[0]) << 8 | UInt16(v4[1]))
                    out.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
                    continue
                }
                guard (1...4).contains(piece.count), let value = UInt16(piece, radix: 16) else { return nil }
                out.append(value)
            }
            return out
        }
        var all: [UInt16]
        if halves.count == 2 {
            guard let head = groups(halves[0], allowIPv4: false), let tail = groups(halves[1], allowIPv4: true),
                  head.count + tail.count <= 7 else { return nil }
            all = head + [UInt16](repeating: 0, count: 8 - head.count - tail.count) + tail
        } else {
            guard let only = groups(halves[0], allowIPv4: true), only.count == 8 else { return nil }
            all = only
        }
        return all.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }
}

/// A network of `ERLAUBTE_NETZE`: `100.64.0.0/10`, `fd7a:115c:a1e0::/48`, or a single address (`::1` = `/128`).
public struct IPNetwork: Equatable, Sendable, CustomStringConvertible {
    public let address: IPAddress
    public let prefix: Int

    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let address = IPAddress(String(parts[0])) else { return nil }
        let bits = address.bytes.count * 8
        var prefix = bits
        if parts.count == 2 {
            guard (1...3).contains(parts[1].count), parts[1].unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
                  let number = Int(parts[1]), number <= bits else { return nil }
            prefix = number
        }
        self.address = address
        self.prefix = prefix
    }

    public var description: String { "\(address)/\(prefix)" }

    /// True when `other` lies in this network (an IPv4 address never lies in an IPv6 network and the other way round –
    /// mapped IPv4 addresses are IPv4 already).
    public func contains(_ other: IPAddress) -> Bool {
        guard other.bytes.count == address.bytes.count else { return false }
        var left = prefix
        for i in 0..<address.bytes.count {
            guard left > 0 else { return true }
            let mask: UInt8 = left >= 8 ? 0xff : (0xff as UInt8) << (8 - left)
            if address.bytes[i] & mask != other.bytes[i] & mask { return false }
            left -= 8
        }
        return true
    }

    /// The networks of `entries` that can be read, and the entries that can't.
    public static func parseList(_ entries: [String]) -> (networks: [IPNetwork], invalid: [String]) {
        var networks: [IPNetwork] = []
        var invalid: [String] = []
        for entry in entries {
            if let network = IPNetwork(entry) { networks.append(network) } else { invalid.append(entry) }
        }
        return (networks, invalid)
    }
}
