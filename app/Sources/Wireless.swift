import AppKit
import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

/// Files to and from phones on the same Wi-Fi with Quick Share, while Scoot is open.
@Observable final class Wireless {
    struct Request: Identifiable {
        let id = UUID()
        let offer: Offer
        let answer: (Bool) -> Void
    }
    /// Files on their way to a phone that hasn't said yes yet.
    struct Outbox: Identifiable {
        enum Stage: Equatable { case scan, connecting(String), asking(String, pin: String), failed(String) }
        let id = UUID()
        let files: [URL], size: Int
        var stage = Stage.scan
        var code: NSImage?
        /// Phones that can be seen without a code.
        var nearby: [(name: String, endpoint: NWEndpoint)] = []
    }
    static let usualName = "Scoot"
    static var clipboard = NSPasteboard.general

    var request: Request?
    var outbox: Outbox?
    private(set) var visible = false
    private(set) var problem: String?
    private(set) var isOn = UserDefaults.standard.object(forKey: "wireless") as? Bool ?? true
    private(set) var name = UserDefaults.standard.string(forKey: "wirelessName") ?? Wireless.usualName
    @ObservationIgnored let receiver: Receiver
    @ObservationIgnored private unowned let browser: Browser
    @ObservationIgnored private var transfer: Transfer?
    /// What the code on screen says.
    @ObservationIgnored private(set) var link: String?
    @ObservationIgnored private var finder: Finder?
    @ObservationIgnored private var sender: Sender?
    @ObservationIgnored private var awake: (any NSObjectProtocol)?

    init(_ browser: Browser, folder: URL = .downloadsDirectory) {
        self.browser = browser
        receiver = Receiver(folder: folder)
        receiver.visible = { on in DispatchQueue.main.async { self.visible = on; if on { self.problem = nil } } }
        receiver.problem = { error in DispatchQueue.main.async { self.failed(error) } }
        receiver.ask = { offer, answer in DispatchQueue.main.async { self.asked(offer, answer) } }
        receiver.progress = { got, total in DispatchQueue.main.async { self.transfer?.moved(Int(got), of: Int(total)) } }
        receiver.finished = { result in DispatchQueue.main.async { self.ended(result) } }
    }

    // MARK: On and off

    func start() {
        guard isOn else { return }
        problem = nil
        do { try receiver.start(name: name) } catch { problem = error.localizedDescription }
    }

    func stop() {
        receiver.stop()
        visible = false
    }

    /// Everything, as when quitting.
    func shutDown() {
        stop()
        closeOutbox()
        sender?.cancel()
    }

    func turn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "wireless")
        if on { start() } else { stop() }
    }

    func rename(_ new: String) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean != name else { return }
        name = clean.isEmpty ? Self.usualName : clean
        UserDefaults.standard.set(name, forKey: "wirelessName")
        if isOn { stop(); start() }
    }

    private func failed(_ error: NWError) {
        visible = false
        // -65570 is macOS saying that local network access was refused.
        if case .dns(let code) = error, code == -65570 {
            problem = "Allow Scoot in System Settings > Privacy & Security > Local Network."
            return
        }
        problem = "Wi-Fi sharing isn’t available right now."
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, isOn, !visible, problem != nil else { return }
            stop()
            start()
        }
    }

    // MARK: Receiving

    private func asked(_ offer: Offer, _ answer: @escaping (Bool) -> Void) {
        request = Request(offer: offer, answer: answer)
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
        NSApp.activate()
    }

    func reply(_ yes: Bool) {
        guard let request else { return }
        self.request = nil
        if yes {
            let transfer = Transfer(toMac: true, label: Self.describe(request.offer))
            transfer.files = max(1, request.offer.files.count)
            transfer.total = Int(request.offer.size)
            transfer.stop = { [receiver] in receiver.cancel() }
            self.transfer = transfer
            browser.show(transfer)
            stayAwake(true)
        }
        request.answer(yes)
    }

    private func ended(_ result: Result<Arrived, Error>) {
        // The phone gave up while the question was still open.
        request = nil
        guard let transfer else { return }
        self.transfer = nil
        stayAwake(false)
        switch result {
        case .success(let arrived):
            transfer.outcome.paths = arrived.files.map(\.path)
            if let text = arrived.text {
                Self.clipboard.clearContents()
                Self.clipboard.setString(text, forType: .string)
                transfer.headline = "Copied to the clipboard, ready to paste"
            }
            transfer.state = .finished
            browser.dismissSoon(transfer)
        case .failure(ShareError.cancelled): browser.dismiss(transfer)
        case .failure(let error): transfer.state = .failed(error.localizedDescription)
        }
    }

    private func stayAwake(_ on: Bool) {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = on ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying files") : nil
    }

    // MARK: Sending

    func chooseAndSend() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Send"
        panel.message = "Choose files to send to a phone over Wi-Fi."
        if panel.runModal() == .OK { send(panel.urls) }
    }

    /// Show a code for the phone to scan, and wait for it to answer.
    func send(_ urls: [URL]) {
        guard sender == nil else { return browser.alert = "Scoot is already sending something. Wait for it to finish first." }
        let files = Sender.files(in: urls)
        guard !files.isEmpty else { return browser.alert = "There are no files in there to send." }
        let ticket = Ticket()
        link = ticket.link
        let size = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        outbox = Outbox(files: files, size: size, code: Self.draw(ticket.link))
        let finder = Finder()
        finder.changed = { list in DispatchQueue.main.async { self.found(list, ticket) } }
        finder.start(.main)
        self.finder?.stop()
        self.finder = finder
    }

    private func found(_ list: [(NWEndpoint, Phone)], _ ticket: Ticket) {
        guard outbox?.stage == .scan else { return }
        for (endpoint, phone) in list { if let name = ticket.matches(phone) { return connect(name, endpoint, ticket) } }
        outbox?.nearby = list.compactMap { endpoint, phone in
            if case .service(let name, _, _, _) = endpoint, name == receiver.serviceName { return nil }
            return phone.name.map { ($0, endpoint) }
        }
    }

    func connect(_ name: String, _ endpoint: NWEndpoint, _ ticket: Ticket? = nil) {
        guard let files = outbox?.files, sender == nil else { return }
        finder?.stop()
        finder = nil
        outbox?.stage = .connecting(name)
        do {
            let sender = try Sender(to: endpoint, files: files, name: self.name, ticket: ticket)
            var transfer: Transfer?
            sender.waiting = { pin in DispatchQueue.main.async { if self.outbox != nil { self.outbox?.stage = .asking(name, pin: pin) } } }
            sender.accepted = { DispatchQueue.main.async {
                let new = Transfer(toMac: false, label: files.count == 1 ? "“\(files[0].lastPathComponent)”" : "\(files.count.formatted()) items")
                new.files = files.count
                new.total = self.outbox?.size ?? 0
                new.stop = { self.sender?.cancel() }
                transfer = new
                self.outbox = nil
                self.browser.show(new)
                self.stayAwake(true)
            } }
            sender.progress = { sent, total in DispatchQueue.main.async { transfer?.moved(Int(sent), of: Int(total)) } }
            sender.finished = { error in DispatchQueue.main.async {
                self.sender = nil
                self.stayAwake(false)
                guard let transfer else {
                    if case ShareError.cancelled? = error { self.outbox = nil } else if let error { self.outbox?.stage = .failed(error.localizedDescription) }
                    return
                }
                switch error {
                case nil:
                    transfer.headline = "Sent \(transfer.label) to \(name)"
                    transfer.state = .finished
                    self.browser.dismissSoon(transfer)
                case ShareError.cancelled?: self.browser.dismiss(transfer)
                case let error?: transfer.state = .failed(error.localizedDescription)
                }
            } }
            self.sender = sender
            sender.start()
        } catch { outbox?.stage = .failed(error.localizedDescription) }
    }

    func retry() {
        guard let files = outbox?.files else { return }
        outbox = nil
        send(files)
    }

    func closeOutbox() {
        finder?.stop()
        finder = nil
        if outbox != nil { sender?.cancel() }
        outbox = nil
    }

    /// The code with Scoot's icon in the middle. The icon hides some of it, so the code is made with
    /// as much repair information as the format allows, several times what the icon covers.
    static func draw(_ link: String, icon: NSImage = NSApp.applicationIconImage) -> NSImage? {
        let maker = CIFilter.qrCodeGenerator()
        maker.message = Data(link.utf8)
        maker.correctionLevel = "H"
        guard let code = maker.outputImage, let small = CIContext().createCGImage(code, from: code.extent) else { return nil }
        let dot = 16, side = small.width * dot
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(small, in: CGRect(x: 0, y: 0, width: side, height: side))
        // Clear whole dots only, evenly around the centre, so none is left cut in half.
        var dots = Int(Double(small.width) * 0.27)
        if dots % 2 != small.width % 2 { dots -= 1 }
        let gap = CGFloat(dots * dot), at = (CGFloat(side) - gap) / 2, hole = CGRect(x: at, y: at, width: gap, height: gap)
        context.setFillColor(.white)
        context.fill(hole)
        context.interpolationQuality = .high
        // The icon has a little margin of its own, and this leaves a dot or more of white around it.
        if let picture = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) { context.draw(picture, in: hole.insetBy(dx: gap * 0.03, dy: gap * 0.03)) }
        // Five points to a dot keeps the edges sharp on any screen.
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: small.width * 5, height: small.width * 5)) }
    }

    static func describe(_ offer: Offer) -> String {
        if offer.files.isEmpty { return "“\(offer.text ?? "Text")”" }
        return offer.files.count == 1 ? "“\(offer.files[0].name)”" : "\(offer.files.count) items"
    }
}

/// Asks before anything is saved.
struct ReceiveSheet: View {
    let offer: Offer
    let reply: (Bool) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: offer.files.isEmpty ? "link" : offer.files.count == 1 ? "doc" : "doc.on.doc")
                .font(.system(size: 30, weight: .light)).foregroundStyle(.tint)
                .padding(.bottom, 6)
            Text("\(offer.from) wants to send").foregroundStyle(.secondary).lineLimit(1)
            Text(Wireless.describe(offer)).font(.title2.bold()).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
            if !offer.files.isEmpty { Text(offer.size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                ForEach(Array(offer.pin.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit)).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                        .frame(width: 38, height: 46)
                        .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 10, style: .continuous))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PIN \(offer.pin.map(String.init).joined(separator: " "))")
            .padding(.top, 14)
            Text("Accept only if the phone shows the same number.").font(.callout).foregroundStyle(.secondary)
                .padding(.top, 2)
            HStack(spacing: 10) {
                Button("Decline") { reply(false) }.keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.extraLarge)
                Button("Accept") { reply(true) }.keyboardShortcut(.defaultAction).buttonStyle(MainAction())
            }
            .padding(.top, 16)
        }
        .padding(28)
        .frame(width: 380)
    }
}

/// Shows the code to scan, then follows along until the phone says yes.
struct SendSheet: View {
    let outbox: Wireless.Outbox
    let wireless: Wireless

    var body: some View {
        VStack(spacing: 8) {
            switch outbox.stage {
            case .scan:
                Text("Scan with your phone’s camera").font(.title2.bold())
                Text("Then tap the Quick Share link. Both need to be on the same Wi-Fi.").foregroundStyle(.secondary)
                if let code = outbox.code {
                    Image(nsImage: code)
                        .padding(10).background(.white, in: .rect(cornerRadius: 22, style: .continuous))
                        .padding(.vertical, 10)
                        .accessibilityLabel("Code for the phone to scan")
                }
                Text(what).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                ForEach(outbox.nearby, id: \.endpoint) { phone in
                    Button("Send to \(phone.name)", systemImage: "smartphone") { wireless.connect(phone.name, phone.endpoint) }.buttonStyle(.glass)
                }
            case .connecting(let name):
                ProgressView().controlSize(.small).padding(.bottom, 6)
                Text("Connecting to \(name)").font(.title2.bold())
            case .asking(let name, let pin):
                ProgressView().controlSize(.small).padding(.bottom, 6)
                Text("Waiting for \(name)").font(.title2.bold())
                Text("If the phone asks, check that it shows \(pin), then accept.").foregroundStyle(.secondary)
            case .failed(let why):
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30, weight: .light)).foregroundStyle(.orange).padding(.bottom, 6)
                Text("That didn’t go through").font(.title2.bold())
                Text(why).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("Cancel") { wireless.closeOutbox() }.keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.extraLarge)
                if case .failed = outbox.stage { Button("Try Again") { wireless.retry() }.keyboardShortcut(.defaultAction).buttonStyle(MainAction()) }
            }
            .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(28)
        .frame(width: 400)
    }

    private var what: String {
        let size = outbox.size.formatted(.byteCount(style: .file))
        return outbox.files.count == 1 ? "\(outbox.files[0].lastPathComponent), \(size)" : "\(outbox.files.count.formatted()) files, \(size)"
    }
}
