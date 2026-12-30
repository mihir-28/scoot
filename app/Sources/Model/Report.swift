import AppKit
import ScreenCaptureKit

/// A problem or an idea someone wants to tell us about. It goes to the relay, which makes it an issue on GitHub.
@Observable final class Report {
    enum Stage: Equatable { case writing, sending, sent(Int, URL), failed(String) }
    struct About: Encodable, Equatable { var scoot = "", macos = "", phone = "" }

    enum Kind: String, CaseIterable, Encodable {
        case problem, idea
        var name: String { self == .problem ? "Problem" : "Idea" }
        var question: String { self == .problem ? "What went wrong?" : "What would make Scoot better?" }
        var example: String { self == .problem ? "The backup stops halfway" : "Show how old each backup is" }
        var details: String { self == .problem ? "What happened, and what did you expect?" : "What would it do, and when would you use it?" }
    }

    /// What a problem is about. The relay turns it into a label.
    enum Area: String, CaseIterable, Encodable {
        case connecting = "Connecting a phone", copying = "Copying files", backup = "Backing up", wifi = "Sharing over Wi-Fi"
        case search = "Photos, files and search", updates = "Installing and updating", other = "Something else"
        func encode(to encoder: any Encoder) throws { var one = encoder.singleValueContainer(); try one.encode("\(self)") }
    }

    private(set) var isOpen = false
    var kind = Kind.problem
    /// Has to be chosen for a problem. An idea doesn't need one.
    var area: Area?
    private(set) var stage = Stage.writing
    var title = ""
    var what = ""
    /// Off until asked for, because reports are public.
    var addsShot = false
    /// Scoot's window as it was when the report was started, with whatever was covered blacked out for good.
    private(set) var shot: Data?
    @ObservationIgnored private var original: Data?
    /// The parts to hide, as fractions of the picture, from its top left.
    var covers: [CGRect] = [] { didSet { shot = original.flatMap { covers.isEmpty ? $0 : Self.black(out: covers, of: $0) } } }
    /// For an answer. Never part of the public issue.
    var email = ""
    private(set) var about = About()

    /// Where reports go. Tests send them elsewhere.
    @ObservationIgnored var relay = (Bundle.main.object(forInfoDictionaryKey: "ReportRelay") as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    @ObservationIgnored private var id = UUID()
    @ObservationIgnored private var sent: Data?

    nonisolated static let longestTitle = 120, longestText = 5000

    /// What was typed before is still there, unless it has been sent.
    func open(_ shot: Data?, phone: String?) {
        if case .sent = stage { clear() }
        // A picture already chosen stays, along with what was hidden in it.
        if !addsShot { original = shot; covers = [] }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        about = About(scoot: Updater.current, macos: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", phone: phone ?? "")
        isOpen = true
    }

    func close() { isOpen = false }

    private func clear() {
        (kind, area, title, what, email, addsShot, stage, sent, id) = (.problem, nil, "", "", "", false, .writing, nil, UUID())
    }

    /// Good enough to catch a slip. Only sending something to it would prove more.
    var emailWorks: Bool { address.isEmpty || address.wholeMatch(of: #/[^\s@]+@[^\s@]+\.[^\s@.]{2,}/#) != nil && address.count <= 254 }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canSend: Bool {
        guard stage != .sending, emailWorks, kind == .idea || area != nil else { return false }
        return ![title, what].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func send() async {
        guard canSend else { return }
        guard let relay else { return stage = .failed("Reports can’t be sent from this copy of Scoot.") }
        struct Content: Encodable { let id: String, kind: Kind, area: Area?, title: String, what: String, email: String?, about: About }
        let picture = addsShot ? shot : nil
        // The same report sent again must not become a second issue. A changed one is new.
        let now = Data("\(kind) \(area?.rawValue ?? "")\n\(title)\n\(what)\n\(address)\n\(picture?.hashValue ?? 0)".utf8)
        if let sent, sent != now { id = UUID() }
        sent = now
        stage = .sending
        do {
            let content = Content(id: id.uuidString, kind: kind, area: kind == .problem ? area : nil, title: String(title.prefix(Self.longestTitle)), what: String(what.prefix(Self.longestText)), email: address.isEmpty ? nil : address, about: about)
            let (type, body) = Self.pack(try JSONEncoder().encode(content), picture)
            var request = URLRequest(url: relay, timeoutInterval: 40)
            request.httpMethod = "POST"
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            let (data, reply) = try await URLSession.shared.upload(for: request, from: body)
            struct Answer: Decodable { var number: Int?, url: URL?, message: String? }
            let answer = try? JSONDecoder().decode(Answer.self, from: data)
            guard (reply as? HTTPURLResponse)?.statusCode == 201, let number = answer?.number, let url = answer?.url, url.scheme == "https", url.host() == "github.com" else {
                return stage = .failed(answer?.message ?? "The report couldn’t be sent. Try again later.")
            }
            stage = .sent(number, url)
        } catch { stage = .failed(error.localizedDescription) }
    }

    /// A form, as a web page would send it, with the picture as a plain file.
    nonisolated static func pack(_ report: Data, _ picture: Data?) -> (type: String, body: Data) {
        let edge = "scoot-\(UUID().uuidString)"
        var body = Data("--\(edge)\r\nContent-Disposition: form-data; name=\"report\"\r\n\r\n".utf8) + report
        if let picture {
            body += Data("\r\n--\(edge)\r\nContent-Disposition: form-data; name=\"screenshot\"; filename=\"scoot.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8) + picture
        }
        return ("multipart/form-data; boundary=\(edge)", body + Data("\r\n--\(edge)--\r\n".utf8))
    }

    /// A picture of one of Scoot's own windows and nothing else, which needs no permission to record the screen.
    static func picture(of window: NSWindow) async -> Data? {
        guard let content = try? await SCShareableContent.currentProcess,
              let found = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return nil }
        // As sharp as the screen it's on. Asking for more only adds blank space.
        let filter = SCContentFilter(desktopIndependentWindow: found), setup = SCStreamConfiguration()
        let scale = min(CGFloat(filter.pointPixelScale), 1800 / max(found.frame.width, 1))
        setup.scalesToFit = true
        setup.width = Int(found.frame.width * scale)
        setup.height = Int(found.frame.height * scale)
        setup.showsCursor = false
        setup.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup) else { return nil }
        // A JPEG can't be see-through, so give the window's round corners its own colour.
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        window.effectiveAppearance.performAsCurrentDrawingAppearance { canvas.setFillColor(NSColor.windowBackgroundColor.cgColor) }
        canvas.fill(all)
        canvas.draw(image, in: all)
        return canvas.makeImage().flatMap { jpeg(NSBitmapImageRep(cgImage: $0)) }
    }

    /// The relay takes up to 1.5 MB.
    private static func jpeg(_ bitmap: NSBitmapImageRep) -> Data? {
        for quality in [0.8, 0.6, 0.4, 0.2] {
            if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]), data.count < 1_400_000 { return data }
        }
        return nil
    }

    /// What a drag covers, as fractions of the picture. Nil when it's too small to be meant.
    nonisolated static func part(from a: CGPoint, to b: CGPoint, in size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let x = [a.x, b.x].map { min(1, max(0, $0 / size.width)) }.sorted(), y = [a.y, b.y].map { min(1, max(0, $0 / size.height)) }.sorted()
        let part = CGRect(x: x[0], y: y[0], width: x[1] - x[0], height: y[1] - y[0])
        return part.width * size.width >= 3 && part.height * size.height >= 3 ? part : nil
    }

    /// Paints over the picture itself. What was there is gone, unlike with a blur or a box laid on top.
    static func black(out parts: [CGRect], of picture: Data) -> Data? {
        guard let old = NSBitmapImageRep(data: picture)?.cgImage,
              let canvas = CGContext(data: nil, width: old.width, height: old.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(old.width), h = CGFloat(old.height)
        canvas.draw(old, in: CGRect(x: 0, y: 0, width: w, height: h))
        canvas.setFillColor(.black)
        // The outline is for seeing it on a dark window.
        canvas.setStrokeColor(CGColor(gray: 0.55, alpha: 1))
        for part in parts {
            let box = CGRect(x: part.minX * w, y: (1 - part.maxY) * h, width: part.width * w, height: part.height * h).integral
            canvas.fill(box)
            canvas.stroke(box.insetBy(dx: 0.5, dy: 0.5))
        }
        return canvas.makeImage().flatMap { jpeg(NSBitmapImageRep(cgImage: $0)) }
    }
}

extension Browser {
    /// From any page. The picture is taken first, while that page is still showing.
    func giveFeedback(from window: NSWindow?) async {
        if report.isOpen { return report.close() }
        var shot: Data?
        if let window { shot = await Report.picture(of: window) }
        guide.close()
        updater.showingNotes = false
        report.open(shot, phone: device?.name)
    }
}
