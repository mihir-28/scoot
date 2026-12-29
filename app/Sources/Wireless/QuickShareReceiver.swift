import CoreServices
import CryptoKit
import Foundation
import Network

/// What a phone would like to send.
nonisolated struct Offer: Sendable {
    struct File: Sendable { let id: Int64, name: String, size: Int64 }
    let from: String, pin: String, files: [File]
    /// A line describing shared text or a link, if that's what this is.
    let text: String?
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
}

nonisolated struct Arrived: Sendable { var files: [URL] = [], text: String? }

/// Shows up in Quick Share and takes files, once someone at the Mac says yes.
nonisolated final class Receiver: @unchecked Sendable {
    static let service = "_FC9F5ED42C8A._tcp"
    let queue = DispatchQueue(label: "quickshare")
    let folder: URL
    var visible: (Bool) -> Void = { _ in }
    var problem: (NWError) -> Void = { _ in }
    var ask: (Offer, @escaping (Bool) -> Void) -> Void = { _, answer in answer(false) }
    var progress: (Int64, Int64) -> Void = { _, _ in }
    var finished: (Result<Arrived, Error>) -> Void = { _ in }
    /// A sender whose code was scanned signs the connection. Given the signature and what was signed.
    var proof: (Data, Data) -> Void = { _, _ in }
    private(set) var port: UInt16 = 0
    private(set) var serviceName = ""
    private var listener: NWListener?
    private var current: Incoming?

    init(folder: URL) { self.folder = folder }

    func start(name: String, announcing info: Data? = nil, ready: @escaping () -> Void = {}) throws {
        let listener = try NWListener(using: .tcp)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8)
        let id = Data((0..<4).map { _ in letters.randomElement()! })
        serviceName = (Data([0x23]) + id + Data([0xFC, 0x9F, 0x5E, 0, 0])).base64URL
        listener.service = .init(name: serviceName, type: Self.service, txtRecord: NWTXTRecord(["n": (info ?? endpointInfo(name, type: 3)).base64URL]))
        listener.serviceRegistrationUpdateHandler = { [weak self] change in
            if case .add = change { self?.visible(true) } else { self?.visible(false) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.port = self?.listener?.port?.rawValue ?? 0
                ready()
            case .failed(let error), .waiting(let error): self?.problem(error)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            guard current == nil else { return connection.cancel() }
            current = Incoming(connection, self)
            current?.start()
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    /// Waits until everything is closed, so quitting leaves nothing unfinished behind.
    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            current?.cancel()
        }
    }
    func cancel() { queue.async { self.current?.cancel() } }

    fileprivate func ended(_ result: Result<Arrived, Error>) {
        current = nil
        finished(result)
    }
}

private nonisolated final class Incoming: @unchecked Sendable {
    enum Step { case request, clientInit, clientFinish, response, sealed }
    private let connection: NWConnection
    private unowned let owner: Receiver
    private var step = Step.request
    private var name = "A phone"
    private let key = P256.KeyAgreement.PrivateKey()
    private var clientInit = Data(), serverInit = Data(), commitment = Data()
    private var channel: Channel?
    private var buffers: [Int64: Data] = [:]
    private var texts: Set<Int64> = []
    private final class Landing {
        let file: Offer.File, partial: URL, handle: FileHandle
        var got: Int64 = 0
        init(_ file: Offer.File, _ partial: URL) throws {
            self.file = file
            self.partial = partial
            FileManager.default.createFile(atPath: partial.path, contents: nil)
            handle = try FileHandle(forWritingTo: partial)
        }
    }
    private var landings: [Int64: Landing] = [:]
    private var saved: [URL] = [], total: Int64 = 0, received: Int64 = 0
    private var accepted = false, over = false
    private let began = Date()
    private var heard = Date(), offeredAt: Date?
    private var text: String?

    private var arrived: Arrived { Arrived(files: saved, text: text) }

    init(_ connection: NWConnection, _ owner: Receiver) {
        self.connection = connection
        self.owner = owner
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed(let e) = state { self?.end(.failure(e)) }
        }
        connection.start(queue: owner.queue)
        next()
        watch()
    }

    /// One sender at a time, so one that connects and then goes quiet mustn't block everyone else.
    private func watch() {
        owner.queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !over else { return }
            let quiet = Date().timeIntervalSince(heard)
            if quiet > (offeredAt == nil ? 15 : accepted ? 40 : 120) || (offeredAt == nil && Date().timeIntervalSince(began) > 30) {
                return end(.failure(ShareError.bad("the phone stopped responding")))
            }
            // Its "still here" messages must not keep an unanswered request open for ever.
            if let offeredAt, !accepted, Date().timeIntervalSince(offeredAt) > 120 { return cancel() }
            watch()
        }
    }

    func cancel() {
        guard !over else { return }
        if step == .sealed { try? say(pack([(1, .int(1)), (2, .message([(1, .int(6))]))])) }
        end(.failure(ShareError.cancelled))
    }

    private func next() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, error in
            guard let self, !over else { return }
            guard let head, head.count == 4 else { return end(.failure(error ?? ShareError.bad("the phone disconnected"))) }
            let count = head.reduce(0) { $0 << 8 | Int($1) }
            guard count > 0, count <= 5 << 20 else { return end(.failure(ShareError.bad("a message of \(count) bytes"))) }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] body, _, _, error in
                guard let self, !over else { return }
                guard let body, body.count == count else { return end(.failure(error ?? ShareError.bad("the phone disconnected"))) }
                heard = Date()
                do { try take(body) } catch { return end(.failure(error)) }
                if !over { next() }
            }
        }
    }

    private func write(_ data: Data, then: @escaping () -> Void = {}) {
        let count = UInt32(data.count)
        connection.send(content: Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: count >> $0) }) + data, completion: .contentProcessed { _ in then() })
    }
    private func writeSealed(_ frame: Data, then: @escaping () -> Void = {}) throws {
        guard let sealed = try channel?.seal(frame) else { return }
        write(sealed, then: then)
    }
    /// Android sends the message, then an empty "that was the last bit". Do the same.
    private func say(_ message: Data) throws {
        let id = Int64.random(in: 1...(.max)), size = Int64(message.count)
        try writeSealed(chunk(id: id, file: false, total: size, offset: 0, last: false, message))
        try writeSealed(chunk(id: id, file: false, total: size, offset: size, last: true, Data()))
    }

    private func take(_ data: Data) throws {
        switch step {
        case .request:
            guard let v1 = try Fields(data).message(2), v1.int(1) == 1, let info = try v1.message(2)?.data(6).map([UInt8].init), info.count > 17 else {
                throw ShareError.bad("not a connection request")
            }
            // A hidden phone leaves its name out.
            if info[0] & 0x10 == 0, info.count >= 18 + Int(info[17]) { name = String(decoding: info[18..<18 + Int(info[17])], as: UTF8.self) }
            step = .clientInit
        case .clientInit:
            let message = try Fields(data)
            guard message.int(1) == 2, let hello = try message.message(2), hello.int(1) == 1, hello.data(2)?.count == 32,
                  let choice = try hello.messages(3).first(where: { $0.int(1) == 100 })?.data(2) else { throw ShareError.bad("unexpected key exchange") }
            clientInit = data
            commitment = choice
            serverInit = pack([(1, .int(3)), (2, .message([(1, .int(1)), (2, .data(randomData(32))), (3, .int(100)), (4, .data(packKey(key.publicKey)))]))])
            write(serverInit)
            step = .clientFinish
        case .clientFinish:
            let message = try Fields(data)
            guard message.int(1) == 4, Data(SHA512.hash(data: data)) == commitment, let theirs = try message.message(2)?.data(1) else {
                throw ShareError.bad("the key exchange didn't match")
            }
            let shared = try key.sharedSecretFromKeyAgreement(with: unpackKey(theirs))
            channel = Channel(shared: shared, clientInit: clientInit, serverInit: serverInit, isServer: true)
            step = .response
        case .response:
            guard let v1 = try Fields(data).message(2), v1.int(1) == 2 else { return }
            write(offline(2, 3, [(1, .int(0)), (3, .int(1)), (4, .message([(1, .int(4))]))]))
            step = .sealed
            try say(sharing(3, 4, [(1, .data(randomData(72))), (2, .data(randomData(6)))]))
        case .sealed:
            guard let frame = try channel?.open(data), let v1 = try Fields(frame).message(2) else { return }
            switch v1.int(1) {
            case 3: if let transfer = try v1.message(4) { try payload(transfer) }
            case 5: try writeSealed(offline(5, 6, [(1, .int(1))]))
            case 6: end(landings.isEmpty && accepted ? .success(arrived) : .failure(ShareError.bad("the phone ended the connection")))
            default: break
            }
        }
    }

    private func payload(_ transfer: Fields) throws {
        guard transfer.int(1) == 1, let header = try transfer.message(2), let piece = try transfer.message(3), let id = header.int(1) else { return }
        let body = piece.data(3) ?? Data(), last = (piece.int(1) ?? 0) & 1 == 1, offset = piece.int(2) ?? 0
        if header.int(2) == 2 {
            guard accepted, let landing = landings[id] else { throw ShareError.bad("a file nobody agreed to") }
            guard offset == landing.got, landing.got + Int64(body.count) <= landing.file.size else { throw ShareError.bad("a file bigger than promised") }
            try landing.handle.write(contentsOf: body)
            landing.got += Int64(body.count)
            received += Int64(body.count)
            owner.progress(received, total)
            if last { try land(id, landing) }
            return
        }
        buffers[id, default: Data()].append(body)
        guard buffers[id]!.count <= 1 << 20 else { throw ShareError.bad("a message that is too long") }
        guard last, let whole = buffers.removeValue(forKey: id) else { return }
        if texts.remove(id) != nil {
            text = [text, String(decoding: whole, as: UTF8.self)].compactMap(\.self).joined(separator: "\n")
            return try finishIfDone()
        }
        guard let v1 = try Fields(whole).message(2) else { return }
        switch v1.int(1) {
        case 3:
            if let signature = try v1.message(4)?.data(4), let channel { owner.proof(signature, channel.auth) }
            try say(sharing(4, 5, [(1, .int(3))]))
        case 1: if let offer = try v1.message(2) { try offered(offer) }
        case 6: end(.failure(ShareError.cancelled))
        default: break
        }
    }

    private func offered(_ message: Fields) throws {
        guard offeredAt == nil, let pin = channel?.pin else { return }
        let files = try message.messages(1).compactMap { file -> Offer.File? in
            guard let id = file.int(3), let size = file.int(4), size >= 0 else { return nil }
            return .init(id: id, name: file.text(1) ?? "File", size: size)
        }
        let notes = try message.messages(2), textIDs = notes.compactMap { $0.int(4) }
        guard !files.isEmpty || !textIDs.isEmpty, Set(files.map(\.id)).count == files.count else {
            try say(sharing(2, 3, [(1, .int(4))]))
            return finish(ShareError.bad("Scoot can’t receive this kind of item"))
        }
        // Promised sizes come from the sender, so add them up carefully.
        var sum: Int64 = 0
        for file in files {
            let (next, tooMuch) = sum.addingReportingOverflow(file.size)
            guard !tooMuch else { throw ShareError.bad("an impossible size") }
            sum = next
        }
        total = sum
        let space = (try? owner.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init) ?? .max
        guard total < space - 500_000_000 else {
            try say(sharing(2, 3, [(1, .int(3))]))
            return finish(ShareError.bad("the Mac doesn’t have enough free space"))
        }
        offeredAt = Date()
        let note = notes.first.map { $0.text(2) ?? "Text" }
        owner.ask(Offer(from: name, pin: pin, files: files, text: note)) { [weak self] yes in
            self?.owner.queue.async { [weak self] in
                guard let self, !over else { return }
                do {
                    guard yes else {
                        try say(sharing(2, 3, [(1, .int(2))]))
                        return finish(ShareError.cancelled)
                    }
                    try FileManager.default.createDirectory(at: owner.folder, withIntermediateDirectories: true)
                    for file in files { landings[file.id] = try Landing(file, owner.folder.appending(path: ".scoot-\(UUID().uuidString).partial")) }
                    texts = Set(textIDs)
                    accepted = true
                    try say(sharing(2, 3, [(1, .int(1))]))
                } catch { end(.failure(error)) }
            }
        }
    }

    /// End once the last message has had time to reach the phone.
    private func finish(_ error: Error) {
        owner.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.end(.failure(error)) }
    }

    /// The phone picks this name, so it must not be able to point anywhere else.
    private func free(_ name: String) -> URL {
        var clean = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\0", with: "")
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "File" }
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var url = owner.folder.appending(path: clean), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = owner.folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }

    private func land(_ id: Int64, _ landing: Landing) throws {
        try landing.handle.close()
        guard landing.got == landing.file.size else { throw ShareError.bad("a file arrived incomplete") }
        var url = free(landing.file.name)
        // Treat it like a download, so macOS checks apps and scripts before they can run.
        var marks = URLResourceValues()
        marks.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Scoot", kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherAttachment as String]
        try FileManager.default.moveItem(at: landing.partial, to: url)
        try? url.setResourceValues(marks)
        landings[id] = nil
        saved.append(url)
        try finishIfDone()
    }

    private func finishIfDone() throws {
        guard landings.isEmpty, texts.isEmpty else { return }
        try writeSealed(offline(6, 7, [])) { [weak self] in self.map { $0.end(.success($0.arrived)) } }
    }

    private func end(_ result: Result<Arrived, Error>) {
        guard !over else { return }
        over = true
        for landing in landings.values {
            try? landing.handle.close()
            try? FileManager.default.removeItem(at: landing.partial)
        }
        connection.cancel()
        owner.ended(result)
    }
}
