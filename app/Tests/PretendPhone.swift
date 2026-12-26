import CryptoKit
import Foundation
import Network

/// Plays the phone's part, honestly or not, to test the receiver.
nonisolated final class PretendPhone: @unchecked Sendable {
    enum Trick { case none, tampered, tooBig, unasked, endless }
    private let link: NWConnection
    private var channel: Channel!
    private(set) var pin = ""

    init(_ endpoint: NWEndpoint) { link = NWConnection(to: endpoint, using: .tcp); link.start(queue: .global()) }

    private func write(_ d: Data) { var n = UInt32(d.count).bigEndian; link.send(content: Data(bytes: &n, count: 4) + d, completion: .idempotent) }
    private func read() async throws -> Data {
        func take(_ n: Int) async throws -> Data {
            try await withCheckedThrowingContinuation { c in
                link.receive(minimumIncompleteLength: n, maximumLength: n) { d, _, _, e in
                    if let d, d.count == n { c.resume(returning: d) } else { c.resume(throwing: e ?? ShareError.bad("closed")) }
                }
            }
        }
        return try await take(Int(take(4).reduce(0) { $0 << 8 | UInt32($1) }))
    }
    private func seal(_ f: Data) throws { write(try channel.seal(f)) }
    private func say(_ m: Data) throws {
        let id = Int64.random(in: .min...(.max))
        try seal(chunk(id: id, file: false, total: Int64(m.count), offset: 0, last: false, m))
        try seal(chunk(id: id, file: false, total: Int64(m.count), offset: Int64(m.count), last: true, Data()))
    }
    private func hear(_ type: Int64) async throws -> Fields {
        var buffer = Data()
        while true {
            guard let v1 = try Fields(channel.open(await read())).message(2), v1.int(1) == 3, let t = try v1.message(4), let p = try t.message(3) else { continue }
            buffer.append(p.data(3) ?? Data())
            guard (p.int(1) ?? 0) & 1 == 1 else { continue }
            let m = try Fields(buffer).message(2)!
            buffer = Data()
            if m.int(1) == type { return m }
        }
    }

    /// True when the receiver said yes and then finished cleanly.
    func send(_ files: [(String, Data)], text: String? = nil, trick: Trick = .none) async throws -> Bool {
        defer { link.cancel() }
        write(offline(1, 2, [(1, .text("ABCD")), (6, .data(endpointInfo("Test phone 📱", type: 1)))]))
        let key = P256.KeyAgreement.PrivateKey()
        let finish = pack([(1, .int(4)), (2, .message([(1, .data(packKey(key.publicKey)))]))])
        let hello = pack([(1, .int(2)), (2, .message([(1, .int(1)), (2, .data(randomData(32))), (3, .message([(1, .int(100)), (2, .data(Data(SHA512.hash(data: finish))))])), (4, .text("AES_256_CBC-HMAC_SHA256"))]))])
        write(hello)
        let reply = try await read()
        let shared = try key.sharedSecretFromKeyAgreement(with: unpackKey(Fields(reply).message(2)!.data(4)!))
        write(finish)
        channel = Channel(shared: shared, clientInit: hello, serverInit: reply, isServer: false)
        pin = channel.pin
        write(offline(2, 3, [(1, .int(0)), (3, .int(1)), (4, .message([(1, .int(1))]))]))
        _ = try await read()
        try say(sharing(3, 4, [(1, .data(randomData(72))), (2, .data(randomData(6)))]))
        _ = try await hear(3)
        if trick == .tampered {
            var bad = try channel.seal(offline(5, 6, []))
            bad[bad.count / 2] ^= 1
            write(bad)
            _ = try await hear(2)
        }
        try say(sharing(4, 5, [(1, .int(3))]))
        let ids = files.map { _ in Int64.random(in: .min...(.max)) }
        if trick == .unasked { try seal(chunk(id: ids[0], file: true, total: 3, offset: 0, last: true, Data("abc".utf8))); _ = try await hear(2) }
        try say(sharing(1, 2, zip(files, ids).map { file, id in
            (1, .message([(1, .text(file.0)), (2, .int(1)), (3, .int(id)), (4, .int(trick == .endless ? .max : trick == .tooBig ? 5 : Int64(file.1.count)))]))
        } + (text == nil ? [] : [(2, .message([(2, .text("example.com")), (3, .int(2)), (4, .int(77)), (5, .int(Int64(text!.utf8.count)))]))])))
        guard try await hear(2).message(3)?.int(1) == 1 else { return false }
        for ((_, data), id) in zip(files, ids) {
            var at = 0
            while at < data.count {
                let end = min(data.count, at + 512 << 10)
                try seal(chunk(id: id, file: true, total: Int64(data.count), offset: Int64(at), last: false, data[at..<end]))
                at = end
            }
            try seal(chunk(id: id, file: true, total: Int64(data.count), offset: Int64(at), last: true, Data()))
        }
        if let text {
            let body = Data(text.utf8)
            try seal(chunk(id: 77, file: false, total: Int64(body.count), offset: 0, last: false, body))
            try seal(chunk(id: 77, file: false, total: Int64(body.count), offset: Int64(body.count), last: true, Data()))
        }
        while true { if try Fields(channel.open(await read())).message(2)?.int(1) == 6 { return true } }
    }
}
