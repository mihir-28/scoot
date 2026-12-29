import Foundation

nonisolated struct Device: Decodable, Identifiable, Equatable, Sendable {
    enum State: String, Decodable, Sendable {
        case connecting, ready, busy, failed
        case needsFileTransfer = "needs_file_transfer"
        case needsUnlock = "needs_unlock"
    }
    struct Storage: Decodable, Identifiable, Equatable, Sendable {
        let id: Int, name: String, total: Int, free: Int, writable: Bool
    }
    let id: String, name: String, state: State, detail: String?
    let photosOnly: Bool
    let storages: [Storage]
}

nonisolated struct Item: Decodable, Identifiable, Equatable, Sendable {
    let id: Int
    var name: String
    let folder: Bool
    var size: Int
    let modified: Double?
    /// Where it is on the phone, such as DCIM/Camera. Known for photos, videos and search results.
    var path: String?
    /// The folder it's in. Known for search results.
    var parent: Int?

    /// What the engine needs to copy this without asking the phone about it again.
    var known: [String: Any]? {
        guard let path, !folder else { return nil }
        var details: [String: Any] = ["name": name, "size": size, "path": path]
        if let modified { details["modified"] = Int(modified) }
        return details
    }
}

nonisolated struct Outcome: Decodable, Sendable {
    struct Failure: Decodable, Hashable, Sendable { let name: String, why: String }
    var paths: [String]?, copied: Int?, skipped: Int?, failed: [Failure]?, item: Int?, name: String?, video: Bool?
    /// Part of the phone changed too much to be read properly.
    var missed: Bool?
    /// Files left out because they had been copied before.
    var there: Int?
}

nonisolated struct Message: Decodable, Sendable {
    let type: String
    var id: Int?, devices: [Device]?, items: [Item]?, result: Outcome?
    var message: String?, cancelled: Bool?
    var folder: String?, item: Int?, parent: Int?, missed: Bool?
    var bytes: Int?, total: Int?, file: String?, index: Int?, files: Int?
}

nonisolated struct EngineError: LocalizedError {
    let message: String
    var cancelled = false
    var errorDescription: String? { message }
}

/// Runs the USB helper as a separate process. If a phone locks it up or crashes it,
/// this window stays responsive and the helper is started again.
final class Engine {
    var onDevices: ([Device]) -> Void = { _ in }

    private struct Pending {
        let update: (Message) -> Void
        let finish: CheckedContinuation<Outcome, any Error>
    }
    private var pending: [Int: Pending] = [:]
    private var input: FileHandle?
    private var process: Process?
    private var lastID = 0
    /// The helper that last stopped unexpectedly, which may have left unfinished files.
    private(set) var crashed: Int32?

    func start() {
        signal(SIGPIPE, SIG_IGN)
        let helper = Process(), stdin = Pipe(), stdout = Pipe()
        helper.executableURL = Bundle.main.url(forAuxiliaryExecutable: "mtp-engine")
        helper.standardInput = stdin
        helper.standardOutput = stdout
        do { try helper.run() } catch {
            onDevices([])
            return
        }
        process = helper
        input = stdin.fileHandleForWriting
        let output = stdout.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            Self.read(output) { message in
                DispatchQueue.main.async { self?.receive(message) }
            }
            DispatchQueue.main.async { self?.stopped() }
        }
    }

    private nonisolated static func read(_ output: FileHandle, _ deliver: (Message) -> Void) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var buffer = Data()
        while case let data = output.availableData, !data.isEmpty {
            buffer.append(data)
            while let end = buffer.firstIndex(of: 0x0A) {
                if let message = try? decoder.decode(Message.self, from: buffer[buffer.startIndex..<end]) {
                    deliver(message)
                }
                buffer.removeSubrange(buffer.startIndex...end)
            }
        }
    }

    private func receive(_ message: Message) {
        if let devices = message.devices { return onDevices(devices) }
        guard let id = message.id, let request = pending[id] else { return }
        switch message.type {
        case "done":
            pending[id] = nil
            request.finish.resume(returning: message.result ?? Outcome())
        case "error":
            pending[id] = nil
            request.finish.resume(throwing: EngineError(
                message: message.message ?? "Something went wrong.", cancelled: message.cancelled ?? false))
        default:
            request.update(message)
        }
    }

    private func stopped() {
        input = nil
        crashed = process?.processIdentifier
        process = nil
        let lost = pending.values
        pending = [:]
        onDevices([])
        lost.forEach { $0.finish.resume(throwing: EngineError(message: "The connection to the phone was lost.")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.start() }
    }

    private func write(_ object: [String: Any]) {
        guard var line = try? JSONSerialization.data(withJSONObject: object) else { return }
        line.append(0x0A)
        try? input?.write(contentsOf: line)
    }

    /// Pause or resume a copy. The helper says when it has really stopped.
    func pause(_ id: Int, _ on: Bool) { write([on ? "pause" : "resume": id]) }

    /// Let a waiting copy go before the others.
    func front(_ id: Int) { write(["front": id]) }

    func run(_ command: String, device: String, storage: Int, _ fields: [String: Any] = [:],
             update: @escaping (Message) -> Void = { _ in }, started: (Int) -> Void = { _ in }) async throws -> Outcome {
        lastID += 1
        let id = lastID
        started(id)
        var request = fields
        request["cmd"] = command
        request["id"] = id
        request["device"] = device
        request["storage"] = storage
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { finish in
                guard input != nil else {
                    return finish.resume(throwing: EngineError(message: "The connection to the phone was lost."))
                }
                pending[id] = Pending(update: update, finish: finish)
                write(request)
                if Task.isCancelled { write(["cancel": id]) }
            }
        } onCancel: {
            DispatchQueue.main.async { self.write(["cancel": id]) }
        }
    }
}
