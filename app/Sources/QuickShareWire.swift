// How Quick Share talks: its messages and its encryption. Everything here comes from the public notes at
// https://github.com/grishka/NearDrop/blob/master/PROTOCOL.md
import CommonCrypto
import CryptoKit
import Foundation

nonisolated enum ShareError: LocalizedError {
    case bad(String), cancelled
    var errorDescription: String? {
        switch self {
        case .bad(let why): why.prefix(1).uppercased() + why.dropFirst() + "."
        case .cancelled: "Cancelled."
        }
    }
}

/// Just enough of protocol buffers to read and write these messages.
nonisolated struct Fields {
    private(set) var ints: [Int: UInt64] = [:]
    private(set) var blobs: [Int: [Data]] = [:]

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        var i = 0
        func varint() throws -> UInt64 {
            var value: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard i < bytes.count, shift < 64 else { throw ShareError.bad("cut-off number") }
                let b = bytes[i]
                i += 1
                value |= UInt64(b & 0x7F) << shift
                if b < 0x80 { return value }
                shift += 7
            }
        }
        while i < bytes.count {
            let tag = try varint(), field = Int(truncatingIfNeeded: tag >> 3)
            switch tag & 7 {
            case 0: ints[field] = try varint()
            case 2:
                let count = try varint()
                guard count <= UInt64(bytes.count - i) else { throw ShareError.bad("cut-off field") }
                blobs[field, default: []].append(Data(bytes[i..<i + Int(count)]))
                i += Int(count)
            case 1, 5:
                i += tag & 7 == 1 ? 8 : 4
                guard i <= bytes.count else { throw ShareError.bad("cut-off field") }
            default: throw ShareError.bad("unknown field type")
            }
        }
    }

    func int(_ field: Int) -> Int64? { ints[field].map(Int64.init(bitPattern:)) }
    func data(_ field: Int) -> Data? { blobs[field]?.last }
    func text(_ field: Int) -> String? { data(field).flatMap { String(data: $0, encoding: .utf8) } }
    func message(_ field: Int) throws -> Fields? { try data(field).map(Fields.init) }
    func messages(_ field: Int) throws -> [Fields] { try (blobs[field] ?? []).map(Fields.init) }
}

/// Writes a message: `pack([(1, .int(1)), (2, .data(x))])`.
nonisolated enum Value { case int(Int64), data(Data), text(String), message([(Int, Value)]) }
nonisolated func pack(_ fields: [(Int, Value)]) -> Data {
    var out = Data()
    func varint(_ v: UInt64) {
        var v = v
        while v >= 0x80 { out.append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
        out.append(UInt8(v))
    }
    for (field, value) in fields {
        let blob: Data
        switch value {
        case .int(let n):
            varint(UInt64(field) << 3)
            varint(UInt64(bitPattern: n))
            continue
        case .data(let d): blob = d
        case .text(let s): blob = Data(s.utf8)
        case .message(let m): blob = pack(m)
        }
        varint(UInt64(field) << 3 | 2)
        varint(UInt64(blob.count))
        out.append(blob)
    }
    return out
}

nonisolated func randomData(_ count: Int) -> Data {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
}

nonisolated extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// The encryption both sides agree on, seen from one side.
nonisolated struct Channel {
    let pin: String
    /// Both sides derive the same value, so signing it proves who is at the other end.
    let auth: Data
    private let sendKey, sendSign, readKey, readSign: Data
    private var sent: Int64 = 0, read: Int64 = 0

    static let d2dSalt = Data(SHA256.hash(data: Data("D2D".utf8)))
    static let messageSalt = Data(SHA256.hash(data: Data("SecureMessage".utf8)))

    init(shared: SharedSecret, clientInit: Data, serverInit: Data, isServer: Bool) {
        func derive(_ key: Data, _ salt: Data, _ info: Data) -> Data {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: salt, info: info, outputByteCount: 32).withUnsafeBytes { Data($0) }
        }
        let secret = shared.withUnsafeBytes { Data(SHA256.hash(data: Data($0))) }
        let transcript = clientInit + serverInit
        let auth = derive(secret, Data("UKEY2 v1 auth".utf8), transcript)
        let next = derive(secret, Data("UKEY2 v1 next".utf8), transcript)
        let client = derive(next, Self.d2dSalt, Data("client".utf8)), server = derive(next, Self.d2dSalt, Data("server".utf8))
        let (mine, theirs) = isServer ? (server, client) : (client, server)
        sendKey = derive(mine, Self.messageSalt, Data("ENC:2".utf8))
        sendSign = derive(mine, Self.messageSalt, Data("SIG:1".utf8))
        readKey = derive(theirs, Self.messageSalt, Data("ENC:2".utf8))
        readSign = derive(theirs, Self.messageSalt, Data("SIG:1".utf8))
        self.auth = auth
        var hash = 0, multiplier = 1
        for byte in auth {
            hash = (hash + Int(Int8(bitPattern: byte)) * multiplier) % 9973
            multiplier = (multiplier * 31) % 9973
        }
        pin = String(format: "%04d", abs(hash))
    }

    mutating func seal(_ frame: Data) throws -> Data {
        sent += 1
        let iv = randomData(16)
        let body = try Self.aes(kCCEncrypt, sendKey, iv, pack([(1, .data(frame)), (2, .int(sent))]))
        let header: [(Int, Value)] = [(1, .int(1)), (2, .int(2)), (5, .data(iv)), (6, .message([(1, .int(13)), (2, .int(1))]))]
        let whole = pack([(1, .message(header)), (2, .data(body))])
        let mac = Data(HMAC<SHA256>.authenticationCode(for: whole, using: SymmetricKey(data: sendSign)))
        return pack([(1, .data(whole)), (2, .data(mac))])
    }

    mutating func open(_ data: Data) throws -> Data {
        let message = try Fields(data)
        guard let whole = message.data(1), let mac = message.data(2),
              HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: whole, using: SymmetricKey(data: readSign)) else {
            throw ShareError.bad("a message failed its check")
        }
        let parts = try Fields(whole)
        guard let iv = try parts.message(1)?.data(5), iv.count == 16, let body = parts.data(2) else { throw ShareError.bad("incomplete message") }
        let inner = try Fields(Self.aes(kCCDecrypt, readKey, iv, body))
        read += 1
        guard let frame = inner.data(1), inner.int(2) == read else { throw ShareError.bad("messages out of order") }
        return frame
    }

    private static func aes(_ operation: Int, _ key: Data, _ iv: Data, _ input: Data) throws -> Data {
        var out = [UInt8](repeating: 0, count: input.count + 16), used = 0
        let status = CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             [UInt8](key), key.count, [UInt8](iv), [UInt8](input), input.count, &out, out.count, &used)
        guard status == kCCSuccess else { throw ShareError.bad("encryption problem \(status)") }
        return Data(out[0..<used])
    }
}

/// How keys travel: a type, then the two halves as big numbers with a leading zero.
nonisolated func packKey(_ key: P256.KeyAgreement.PublicKey) -> Data {
    let raw = key.rawRepresentation
    return pack([(1, .int(1)), (2, .message([(1, .data(Data([0]) + raw.prefix(32))), (2, .data(Data([0]) + raw.suffix(32)))]))])
}
nonisolated func unpackKey(_ data: Data) throws -> P256.KeyAgreement.PublicKey {
    guard let point = try Fields(data).message(2), let x = point.data(1), let y = point.data(2) else { throw ShareError.bad("no key") }
    func half(_ d: Data) -> Data { d.count >= 32 ? Data(d.suffix(32)) : Data(count: 32 - d.count) + d }
    return try P256.KeyAgreement.PublicKey(rawRepresentation: half(x) + half(y))
}

/// Who a device says it is: a type, 16 bytes nobody here needs, and a name.
nonisolated func endpointInfo(_ name: String, type: UInt8) -> Data {
    let bytes = Data(name.utf8.prefix(60))
    return Data([type << 1]) + randomData(16) + Data([UInt8(bytes.count)]) + bytes
}

// The outer frames, and the sharing messages carried inside them.
nonisolated func offline(_ type: Int64, _ field: Int, _ body: [(Int, Value)]) -> Data {
    pack([(1, .int(1)), (2, .message([(1, .int(type)), (field, .message(body))]))])
}
nonisolated func sharing(_ type: Int64, _ field: Int, _ body: [(Int, Value)]) -> Data {
    pack([(1, .int(1)), (2, .message([(1, .int(type)), (field, .message(body))]))])
}
nonisolated func chunk(id: Int64, file: Bool, total: Int64, offset: Int64, last: Bool, _ body: Data) -> Data {
    offline(3, 4, [(1, .int(1)),
                   (2, .message([(1, .int(id)), (2, .int(file ? 2 : 1)), (3, .int(total)), (4, .int(0))])),
                   (3, .message([(1, .int(last ? 1 : 0)), (2, .int(offset)), (3, .data(body))]))])
}
