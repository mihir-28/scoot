// Sends files to a phone with Quick Share. Phones stay hidden from Macs, so the phone scans a code first.
import CryptoKit
import Foundation
import Network
import UniformTypeIdentifiers

/// The code a phone scans. It carries a key that only this Mac can sign with, so the phone knows
/// it is talking to the Mac whose screen it saw.
nonisolated struct Ticket: Sendable {
    let key = P256.Signing.PrivateKey()
    var data: Data { Data([0, 0]) + key.publicKey.compressedRepresentation }
    var link: String { "https://quickshare.google/qrcode#key=" + data.base64URL }

    private func derive(_ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: data), salt: Data(), info: Data(info.utf8), outputByteCount: 16)
    }
    var token: Data { derive("advertisingContext").withUnsafeBytes { Data($0) } }
    var nameKey: SymmetricKey { derive("encryptionKey") }

    /// Whether a phone's announcement answers this code, and its name.
    func matches(_ phone: Phone) -> String? {
        guard let mark = phone.mark else { return nil }
        if mark == token { return phone.name ?? "Your phone" }
        guard mark.count > 28, let box = try? AES.GCM.SealedBox(combined: mark),
              let name = try? AES.GCM.open(box, using: nameKey, authenticating: token) else { return nil }
        return String(decoding: name, as: UTF8.self)
    }
}

/// What a phone announces on the network.
nonisolated struct Phone: Sendable {
    var name: String?, mark: Data?
    init?(_ record: String) {
        var text = record.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let bytes = Data(base64Encoded: text).map([UInt8].init), bytes.count >= 17 else { return nil }
        var at = 17
        if bytes[0] & 0x10 == 0 {
            guard bytes.count > 17, bytes.count >= 18 + Int(bytes[17]) else { return nil }
            name = String(decoding: bytes[18..<18 + Int(bytes[17])], as: UTF8.self)
            at = 18 + Int(bytes[17])
        }
        while at + 2 <= bytes.count {
            let count = Int(bytes[at + 1])
            guard at + 2 + count <= bytes.count else { break }
            if bytes[at] == 1 { mark = Data(bytes[at + 2..<at + 2 + count]) }
            at += 2 + count
        }
    }
}

/// Watches the network for phones.
nonisolated final class Finder: @unchecked Sendable {
    private var browser: NWBrowser?
    var changed: ([(NWEndpoint, Phone)]) -> Void = { _ in }
    func start(_ queue: DispatchQueue) {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_FC9F5ED42C8A._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.changed(results.compactMap { result in
                guard case .bonjour(let record) = result.metadata, let n = record["n"], let phone = Phone(n) else { return nil }
                return (result.endpoint, phone)
            })
        }
        browser.start(queue: queue)
        self.browser = browser
    }
    func stop() { browser?.cancel(); browser = nil }
}

nonisolated final class Sender: @unchecked Sendable {
    struct Outgoing { let url: URL, name: String, size: Int64, id = Int64.random(in: 1...(.max)) }
    enum Step { case serverInit, response, sealed }
    let queue = DispatchQueue(label: "sender")
    var progress: (Int64, Int64) -> Void = { _, _ in }
    /// The phone is asking its owner. The number should match the one it shows.
    var waiting: (String) -> Void = { _ in }
    var accepted: () -> Void = {}
    var finished: (Error?) -> Void = { _ in }

    private let link: NWConnection, ticket: Ticket?, me: String
    private let files: [Outgoing], total: Int64
    private var step = Step.serverInit
    private let key = P256.KeyAgreement.PrivateKey()
    private var hello = Data(), finish = Data()
    private var channel: Channel?
    private var buffers: [Int64: Data] = [:]
    private var sent: Int64 = 0, introduced = false, allSent = false, over = false
    private var heard = Date()

    /// Files as they are, and the files inside any folders. Quick Share sends files, not folders.
    static func files(in urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return [url] }
            let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            return (all?.allObjects as? [URL] ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.sorted { $0.path < $1.path }
        }
    }

    init(to endpoint: NWEndpoint, files urls: [URL], name: String, ticket: Ticket?) throws {
        link = NWConnection(to: endpoint, using: .tcp)
        me = name
        self.ticket = ticket
        files = try urls.map { url in
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let size = values.fileSize else { throw ShareError.bad("only files can be sent, not folders") }
            return Outgoing(url: url, name: url.lastPathComponent, size: Int64(size))
        }
        total = files.reduce(0) { $0 + $1.size }
    }

    func start() {
        link.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: greet()
            case .failed(let error): end(error)
            default: break
            }
        }
        link.start(queue: queue)
        tick()
    }
    func cancel() {
        queue.async { [self] in
            if step == .sealed { try? say(pack([(1, .int(1)), (2, .message([(1, .int(6))]))])) }
            end(ShareError.cancelled)
        }
    }

    private func tick() {
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !over else { return }
            if Date().timeIntervalSince(heard) > (introduced ? 75 : 25) { return end(ShareError.bad("the phone stopped responding")) }
            if step == .sealed { try? writeSealed(offline(5, 6, [(1, .int(0))])) }
            tick()
        }
    }

    private func write(_ data: Data, then: @escaping (NWError?) -> Void = { _ in }) {
        let count = UInt32(data.count)
        link.send(content: Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: count >> $0) }) + data, completion: .contentProcessed { then($0) })
    }
    private func writeSealed(_ frame: Data, then: @escaping (NWError?) -> Void = { _ in }) throws {
        guard let sealed = try channel?.seal(frame) else { return }
        write(sealed, then: then)
    }
    private func say(_ message: Data) throws {
        let id = Int64.random(in: 1...(.max)), size = Int64(message.count)
        try writeSealed(chunk(id: id, file: false, total: size, offset: 0, last: false, message))
        try writeSealed(chunk(id: id, file: false, total: size, offset: size, last: true, Data()))
    }

    private func greet() {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        write(offline(1, 2, [(1, .text(String((0..<4).map { _ in letters.randomElement()! }))), (2, .text(me)), (5, .int(5)), (6, .data(endpointInfo(me, type: 3)))]))
        finish = pack([(1, .int(4)), (2, .message([(1, .data(packKey(key.publicKey)))]))])
        hello = pack([(1, .int(2)), (2, .message([(1, .int(1)), (2, .data(randomData(32))),
                                                (3, .message([(1, .int(100)), (2, .data(Data(SHA512.hash(data: finish))))])),
                                                (4, .text("AES_256_CBC-HMAC_SHA256"))]))])
        write(hello)
        next()
    }

    private func next() {
        link.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, error in
            guard let self, !over else { return }
            guard let head, head.count == 4 else { return closed(error) }
            let count = head.reduce(0) { $0 << 8 | Int($1) }
            guard count > 0, count <= 5 << 20 else { return end(ShareError.bad("a message of \(count) bytes")) }
            link.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] body, _, _, error in
                guard let self, !over else { return }
                guard let body, body.count == count else { return closed(error) }
                heard = Date()
                do { try take(body) } catch { return end(error) }
                if !over { next() }
            }
        }
    }
    /// Phones may simply hang up once they have everything.
    private func closed(_ error: Error?) { end(allSent ? nil : error ?? ShareError.bad("the phone disconnected")) }

    private func take(_ data: Data) throws {
        switch step {
        case .serverInit:
            let message = try Fields(data)
            guard message.int(1) == 3, let reply = try message.message(2), reply.int(1) == 1, reply.int(3) == 100, let theirs = reply.data(4) else {
                throw ShareError.bad("the phone answered the key exchange with \(message.int(1) ?? -1)")
            }
            write(finish)
            channel = Channel(shared: try key.sharedSecretFromKeyAgreement(with: unpackKey(theirs)), clientInit: hello, serverInit: data, isServer: false)
            write(offline(2, 3, [(1, .int(0)), (3, .int(1)), (4, .message([(1, .int(4))]))]))
            step = .response
        case .response:
            guard let v1 = try Fields(data).message(2), v1.int(1) == 2 else { return }
            guard try v1.message(3)?.int(3) == 1 else { throw ShareError.bad("the phone refused the connection") }
            step = .sealed
            var pairing: [(Int, Value)] = [(1, .data(randomData(72))), (2, .data(randomData(6)))]
            if let ticket, let auth = channel?.auth { pairing.append((4, .data(try ticket.key.signature(for: auth).rawRepresentation))) }
            try say(sharing(3, 4, pairing))
        case .sealed:
            guard let frame = try channel?.open(data), let v1 = try Fields(frame).message(2) else { return }
            switch v1.int(1) {
            case 3: if let transfer = try v1.message(4) { try heardPayload(transfer) }
            case 5: if try v1.message(6)?.int(1) != 1 { try writeSealed(offline(5, 6, [(1, .int(1))])) }
            case 6: end(allSent ? nil : ShareError.bad("the phone ended the connection"))
            default: break
            }
        }
    }

    private func heardPayload(_ transfer: Fields) throws {
        guard transfer.int(1) == 1, let header = try transfer.message(2), let piece = try transfer.message(3), let id = header.int(1), header.int(2) == 1 else { return }
        buffers[id, default: Data()].append(piece.data(3) ?? Data())
        guard buffers[id]!.count <= 1 << 20 else { throw ShareError.bad("a message that is too long") }
        guard (piece.int(1) ?? 0) & 1 == 1, let whole = buffers.removeValue(forKey: id), let v1 = try Fields(whole).message(2) else { return }
        switch v1.int(1) {
        case 3: try say(sharing(4, 5, [(1, .int(3))]))
        case 4: try introduce()
        case 2: try answered(v1.message(3)?.int(1))
        case 6: end(ShareError.cancelled)
        default: break
        }
    }

    private func introduce() throws {
        guard !introduced else { return }
        introduced = true
        let list = files.map { file -> (Int, Value) in
            let type = UTType(filenameExtension: file.url.pathExtension), mime = type?.preferredMIMEType ?? "application/octet-stream"
            let kind: Int64 = mime.hasPrefix("image/") ? 1 : mime.hasPrefix("video/") ? 2 : mime.hasPrefix("audio/") ? 4 : file.url.pathExtension.lowercased() == "apk" ? 3 : 5
            return (1, .message([(1, .text(file.name)), (2, .int(kind)), (3, .int(file.id)), (4, .int(file.size)), (5, .text(mime))]))
        }
        try say(sharing(1, 2, list))
        waiting(channel?.pin ?? "")
    }

    private func answered(_ status: Int64?) throws {
        switch status {
        case 1:
            accepted()
            send(0, nil, 0)
        case 3: end(ShareError.bad("the phone doesn’t have enough space"))
        case 4: end(ShareError.bad("the phone can’t take this kind of file"))
        case 5: end(ShareError.bad("nobody answered on the phone"))
        default: end(ShareError.bad("declined on the phone"))
        }
    }

    /// One piece at a time, each after the last has left, so big files don't pile up in memory.
    private func send(_ index: Int, _ open: FileHandle?, _ offset: Int64) {
        guard !over else { return }
        guard index < files.count else {
            allSent = true
            // Give the phone a moment to finish writing and hang up by itself.
            return queue.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, !over else { return }
                try? writeSealed(offline(6, 7, [])) { [weak self] _ in self?.queue.async { self?.end(nil) } }
            }
        }
        let file = files[index]
        do {
            let handle = try open ?? FileHandle(forReadingFrom: file.url)
            let left = file.size - offset, body = left > 0 ? try handle.read(upToCount: Int(min(512 << 10, left))) ?? Data() : Data()
            guard left == 0 || !body.isEmpty else { throw ShareError.bad("“\(file.name)” changed while it was being sent") }
            try writeSealed(chunk(id: file.id, file: true, total: file.size, offset: offset, last: left == 0, body)) { [weak self] error in
                guard let self, !over else { return }
                if let error { return end(error) }
                sent += Int64(body.count)
                progress(sent, total)
                if left == 0 { try? handle.close(); send(index + 1, nil, 0) } else { send(index, handle, offset + Int64(body.count)) }
            }
        } catch { end(error) }
    }

    private func end(_ error: Error?) {
        guard !over else { return }
        over = true
        queue.asyncAfter(deadline: .now() + 0.2) { [link] in link.cancel() }
        finished(error)
    }
}
