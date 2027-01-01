import Foundation
import Observation

@Observable final class Transfer: Identifiable {
    enum State: Equatable { case active, finished, failed(String) }
    let id = UUID()
    let toMac: Bool
    let label: String
    let isBackup: Bool
    /// The originals are deleted from the phone as they arrive.
    let isMove: Bool
    /// The folder being kept up to date, if that's what this is.
    let synced: SyncedFolder?
    var state = State.active
    var bytes = 0
    var total = 0
    var file = ""
    var index = 0
    var files = 0
    var outcome = Outcome()
    var secondsLeft: Double?
    @ObservationIgnored var task: Task<Void, Never>?
    /// Says something other than the usual "Copied …".
    var headline: String?
    /// For copies that don't run in `task`.
    @ObservationIgnored var stop: (() -> Void)?
    func cancel() { if let stop { stop() } else { task?.cancel() } }
    /// Set for copies that can be paused, which are the ones over the cable.
    @ObservationIgnored var hold: ((Bool) -> Void)?
    /// Lets it go before the others that wait. Set for the same copies.
    @ObservationIgnored var next: (() -> Void)?
    var waiting: Bool { state == .active && next != nil && !started && !wantsPause }
    /// What the person asked for. The phone finishes the bit it's on first.
    private(set) var wantsPause = false
    var held = false
    /// The phone went away. The copy goes on once it's back.
    private(set) var away = false
    var canPause: Bool { state == .active && hold != nil }
    var paused: Bool { wantsPause && (held || !started) }
    func pause(_ on: Bool) {
        guard canPause, on != wantsPause else { return }
        wantsPause = on
        secondsLeft = nil
        hold?(on)
    }
    @ObservationIgnored private var rate: Double?
    @ObservationIgnored private var sample: (time: Date, bytes: Int)?
    @ObservationIgnored private var began: Date?

    init(toMac: Bool, label: String, isBackup: Bool = false, isMove: Bool = false, synced: SyncedFolder? = nil) {
        self.toMac = toMac
        self.label = label
        self.isBackup = isBackup
        self.isMove = isMove
        self.synced = synced
    }

    var fraction: Double? { total > 0 ? min(1, Double(bytes) / Double(total)) : nil }
    var started: Bool { files > 0 }

    func update(_ m: Message) {
        if ["paused", "resumed", "waiting", "back"].contains(m.type) {
            if m.type == "waiting" || m.type == "back" { away = m.type == "waiting" } else { held = m.type == "paused" }
            // The time spent waiting says nothing about the speed.
            (rate, sample, began, secondsLeft) = (nil, nil, nil, nil)
            return
        }
        file = m.file ?? file
        index = m.index ?? index
        files = m.files ?? files
        moved(m.bytes ?? bytes, of: m.total ?? total)
    }

    func moved(_ now: Int, of all: Int) {
        bytes = now
        total = all
        measure()
    }

    private func measure() {
        let now = Date()
        began = began ?? now
        guard let last = sample else { return sample = (now, bytes) }
        let time = now.timeIntervalSince(last.time)
        guard time >= 0.5 else { return }
        let speed = Double(bytes - last.bytes) / time
        rate = rate.map { $0 * 0.8 + speed * 0.2 } ?? speed
        sample = (now, bytes)
        // An early guess would be wrong, so wait until the speed has settled.
        if let rate, rate > 0, now.timeIntervalSince(began!) > 3 {
            secondsLeft = Double(total - bytes) / rate
        }
    }
}
