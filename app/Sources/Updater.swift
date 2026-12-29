import AppKit
import CryptoKit
import Security
import SwiftUI

/// Keeps Scoot up to date from its releases on GitHub. It asks before changing anything.
@Observable final class Updater {
    nonisolated struct Release: Equatable, Sendable {
        let version: String, page: URL, zip: URL, size: Int, digest: String
    }
    enum Stage: Equatable { case idle, checking, available(Release), installing(Release) }

    nonisolated static let latest = URL(string: "https://api.github.com/repos/mihir-28/scoot/releases/latest")!
    private(set) var stage = Stage.idle
    var automatic = UserDefaults.standard.object(forKey: "checksForUpdates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "checksForUpdates"); if automatic { start() } }
    }
    @ObservationIgnored private var timer: Task<Void, Never>?

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Once a day, for as long as Scoot is open.
    func start() {
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled, automatic {
                let last = UserDefaults.standard.object(forKey: "checkedForUpdates") as? Date ?? .distantPast
                if abs(last.timeIntervalSinceNow) > 24 * 3600 { _ = try? await check() }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// The newer version, if there is one.
    func check() async throws -> Release? {
        guard stage == .idle else { if case .available(let release) = stage { return release }; return nil }
        stage = .checking
        defer { if stage == .checking { stage = .idle } }
        var request = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, reply) = try await URLSession.shared.data(for: request)
        guard (reply as? HTTPURLResponse)?.statusCode == 200, let release = Self.read(data) else {
            throw UpdateError("GitHub didn’t give a clear answer. Try again later.")
        }
        UserDefaults.standard.set(Date(), forKey: "checkedForUpdates")
        guard Self.isNewer(release.version, than: Self.current) else { return nil }
        stage = .available(release)
        return release
    }

    func dismiss() { stage = .idle }

    /// From the menu, where people expect an answer either way.
    func checkNow() {
        Task {
            let alert = NSAlert()
            do {
                if try await check() != nil {
                    alert.messageText = "A new version of Scoot is ready"
                    alert.informativeText = "You have \(Self.current). Updating takes a few seconds and opens Scoot again."
                    alert.addButton(withTitle: "Update")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { install() }
                    return
                }
                alert.messageText = "Scoot is up to date"
                alert.informativeText = "\(Self.current) is the latest version."
            } catch {
                alert.messageText = "Couldn’t check for updates"
                alert.informativeText = error.localizedDescription
            }
            alert.runModal()
        }
    }

    /// Set by the app: whether files are being copied, which an update mustn't cut off.
    @ObservationIgnored var isBusy: () -> Bool = { false }

    func install() {
        guard case .available(let release) = stage, !isBusy() else { return }
        let app = Bundle.main.bundleURL
        // Opened from a disk or folder Scoot can't write to, so leave it to the person.
        guard Self.canReplace(app) else { NSWorkspace.shared.open(release.page); return dismiss() }
        stage = .installing(release)
        Task {
            do {
                let (zip, reply) = try await URLSession.shared.download(from: release.zip)
                defer { try? FileManager.default.removeItem(at: zip) }
                guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download didn’t work.") }
                try await Task.detached { try Self.replace(app, with: zip, release) }.value
                // A copy may have started meanwhile. The new version is in place for next time.
                guard !isBusy() else { return dismiss() }
                try Self.reopen(app)
                NSApp.terminate(nil)
            } catch {
                stage = .available(release)
                let alert = NSAlert()
                alert.messageText = "Scoot couldn’t update itself"
                alert.informativeText = "\(error.localizedDescription) This version still works, and you can download the new one yourself."
                alert.addButton(withTitle: "Open Download Page")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.page) }
            }
        }
    }

    // MARK: The careful parts

    nonisolated static func read(_ data: Data) -> Release? {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, size: Int, digest: String?, browser_download_url: URL }
            let tag_name: String, html_url: URL, draft: Bool, prerelease: Bool, assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), !answer.draft, !answer.prerelease,
              let zip = answer.assets.first(where: { $0.name == "Scoot.zip" }),
              let digest = zip.digest, digest.hasPrefix("sha256:"),
              [zip.browser_download_url, answer.html_url].allSatisfy({ $0.scheme == "https" && $0.host() == "github.com" }) else { return nil }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        return Release(version: version, page: answer.html_url, zip: zip.browser_download_url, size: zip.size,
                       digest: String(digest.dropFirst(7)).lowercased())
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = { (v: String) in v.split(separator: ".").map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let (m, n) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if m != n { return m > n }
        }
        return false
    }

    nonisolated static func canReplace(_ app: URL) -> Bool {
        app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: app.path)
    }

    /// Checks the download, then swaps it with the app in one step. If anything is off, nothing changes.
    nonisolated static func replace(_ app: URL, with zip: URL, _ release: Release) throws {
        let files = FileManager.default
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        guard data.count == release.size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == release.digest else {
            throw UpdateError("The download was damaged.")
        }
        let room = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: room) }
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, room.path]
        try unzip.run()
        unzip.waitUntilExit()
        let new = room.appending(path: "Scoot.app", directoryHint: .isDirectory)
        let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
        guard unzip.terminationStatus == 0, let info, info["CFBundleIdentifier"] as? String == "local.scoot.app",
              info["CFBundleShortVersionString"] as? String == release.version, isIntact(new) else {
            throw UpdateError("The download isn’t a proper copy of Scoot.")
        }
        if let needs = info["LSMinimumSystemVersion"] as? String {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard !isNewer(needs, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") else {
                throw UpdateError("The new version needs macOS \(needs).")
            }
        }
        guard renamex_np(new.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateError("macOS didn’t let Scoot change the app (\(String(cString: strerror(errno)))).")
        }
    }

    nonisolated static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// Opens the new version once this one has gone.
    private static func reopen(_ app: URL) throws {
        let wait = Process()
        wait.executableURL = URL(filePath: "/bin/sh")
        wait.arguments = ["-c", "for i in $(seq 150); do kill -0 $0 2>/dev/null || break; sleep 0.2; done; open \"$1\"",
                          "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try wait.run()
    }
}

nonisolated struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// A quiet offer in the corner of the home screen.
struct UpdateOffer: View {
    let updater: Updater, busy: Bool

    var body: some View {
        HStack(spacing: 10) {
            switch updater.stage {
            case .available(let release):
                Text("Scoot \(release.version) is ready")
                Button("What’s New") { NSWorkspace.shared.open(release.page) }.buttonStyle(.link)
                Button("Update") { updater.install() }.disabled(busy)
                    .help(busy ? "You can update once the copy has finished" : "Update and open Scoot again")
                Button("Not now", systemImage: "xmark") { updater.dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 22, height: 22).contentShape(.rect)
                    .help("Ask again later")
            case .installing(let release):
                ProgressView().controlSize(.small)
                Text("Updating to \(release.version)…")
            default: EmptyView()
            }
        }
        .font(.callout)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 38)
        .floating(in: .capsule)
        .fixedSize()
    }
}
