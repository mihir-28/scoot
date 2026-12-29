import AppKit
import XPC

/// Opens Scoot when a phone is plugged in. macOS itself watches the USB ports and starts this
/// program for a moment, so nothing of Scoot runs in the background.
enum Arrival {
    static let flag = "--phone-arrived"
    static let label = "local.scoot.arrival"
    private static let stream = "com.apple.iokit.matching"
    private static let quitKey = "lastQuit"

    static var plist: URL { .libraryDirectory.appending(path: "LaunchAgents/\(label).plist") }
    static var isOn: Bool { FileManager.default.fileExists(atPath: plist.path) }
    /// Only offered from Applications: anywhere else the app is likely to be moved, which would break this.
    static var canOffer: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }

    static var job: [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [Bundle.main.executablePath ?? "", flag],
            "AssociatedBundleIdentifiers": Bundle.main.bundleIdentifier ?? "",
            "LimitLoadToSessionType": "Aqua",
            "LaunchEvents": [stream: ["phone": [
                // The way every Android phone announces that it is sharing files.
                "IOProviderClass": "IOUSBHostInterface",
                "bInterfaceClass": 6, "bInterfaceSubClass": 1, "bInterfaceProtocol": 1,
                "IOMatchLaunchStream": true,
            ] as [String: Any]]],
        ]
    }

    static func turnOn() throws {
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist)
        guard launchctl("bootstrap", "gui/\(getuid())", plist.path) else {
            try? FileManager.default.removeItem(at: plist)
            throw EngineError(message: "macOS didn’t accept the setting.")
        }
    }

    static func turnOff() {
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try? FileManager.default.removeItem(at: plist)
    }

    @discardableResult private static func launchctl(_ arguments: String...) -> Bool {
        let tool = Process()
        tool.executableURL = URL(filePath: "/bin/launchctl")
        tool.arguments = arguments
        tool.standardError = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return false }
        tool.waitUntilExit()
        return tool.terminationStatus == 0
    }

    static func noteQuit() { UserDefaults.standard.set(Date(), forKey: quitKey) }

    /// The brief run macOS starts. It has to collect the event, or it would be started again.
    static func handle() -> Never {
        xpc_set_event_stream_handler(stream, .main) { _ in
            MainActor.assumeIsolated {
                let id = Bundle.main.bundleIdentifier ?? ""
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { $0.processIdentifier != getpid() }
                // Phones can reconnect by themselves just after Scoot lets go of them. Don't bounce back open.
                let justQuit = (UserDefaults.standard.object(forKey: quitKey) as? Date).map { Date().timeIntervalSince($0) < 20 } ?? false
                guard !running, !justQuit else { exit(0) }
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init()) { _, _ in exit(0) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(0) }
        dispatchMain()
    }
}
