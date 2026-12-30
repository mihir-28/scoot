import SwiftUI

@main enum Main {
    static func main() {
        if CommandLine.arguments.contains(Arrival.flag) { Arrival.handle() }
        Scoot.main()
    }
}

struct Scoot: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        SwiftUI.Window("Scoot", id: "main") { Window(browser: delegate.browser) }
            .defaultSize(width: 880, height: 660)
            .commands { Commands(browser: delegate.browser, guide: delegate.guide) }
        SwiftUI.Window("Scoot Help", id: Help.window) { Help(guide: delegate.guide) }
            .defaultSize(width: 960, height: 710)
            // Its place is in the Help menu, and it shouldn't open by itself.
            .commandsRemoved()
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
        Settings { SettingsView(browser: delegate.browser) }
    }
}

struct Commands: SwiftUI.Commands {
    @Bindable var browser: Browser
    let guide: Guide
    @Environment(\.openWindow) private var openWindow

    var body: some SwiftUI.Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { browser.updater.checkNow() }.disabled(browser.updater.stage == .checking)
            Button("What’s New in Scoot") { browser.updater.showingNotes = true }
            Button("Open Source Licenses") {
                if let list = Bundle.main.url(forResource: "Licenses", withExtension: "txt") { NSWorkspace.shared.open(list) }
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Folder") { browser.newFolder() }
                .keys(.newFolder).disabled(!browser.canEditFolder)
            Button("Send over Wi-Fi…") { browser.wireless.chooseAndSend() }
                .keys(.send)
            Button("Add Files…") { browser.addFiles() }
                .keys(.add).disabled(!browser.canWrite)
            Divider()
            Button("Back Up New Photos") { browser.backUp() }
                .keys(.backUp).disabled(browser.place == nil || browser.backingUp || browser.backup.fresh.isEmpty)
            Divider()
            Button(browser.current?.wantsPause == true ? "Resume Copying" : "Pause Copying") { if let t = browser.current { t.pause(!t.wantsPause) } }
                .keys(.pause).disabled(browser.current?.canPause != true)
            Divider()
            Button("Save to Downloads") { browser.saveToDownloads() }
                .keys(.save).disabled(browser.selection.isEmpty)
            Button("Save To…") { browser.saveToFolder() }
                .keys(.saveTo).disabled(browser.selection.isEmpty)
            Button("Move to Mac…") { browser.moveToFolder() }.disabled(browser.selection.isEmpty || !browser.canWrite)
            Divider()
            Button("Delete…") { browser.confirmingDelete = browser.selected }
                .keys(.delete).disabled(browser.selection.isEmpty || !browser.canWrite)
        }
        CommandGroup(replacing: .textEditing) {
            Button("Find on Phone") { browser.startSearch() }.keys(.find).disabled(browser.place == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Paste Files to Phone") { browser.paste() }
                .keys(.paste).disabled(!browser.canWrite)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Hidden Files", isOn: $browser.showHidden)
                .keys(.hidden)
            Button("Refresh") { browser.refresh(); browser.gather() }
                .keys(.refresh).disabled(browser.place == nil)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Scoot Help") { if guide.topic == .shortcuts { guide.topic = .connect }; openWindow(id: Help.window) }.keys(.help)
            Button("Keyboard Shortcuts") { guide.topic = .shortcuts; openWindow(id: Help.window) }.keys(.shortcuts)
        }
        CommandMenu("Go") {
            Button("Home") { browser.show(.home) }.keys(.home).disabled(!browser.canGoBack)
            Button("Photos") { browser.show(.photos) }.keys(.photos).disabled(browser.place == nil)
            Button("Videos") { browser.show(.videos) }.keys(.videos).disabled(browser.place == nil)
            Button("All Files") { browser.show(.files) }.keys(.allFiles).disabled(browser.place == nil)
            Divider()
            Button("Back") { browser.back() }.keys(.back).disabled(!browser.canGoBack)
            Button("Forward") { browser.goForward() }.keys(.forward).disabled(browser.forward.isEmpty)
            Button("Enclosing Folder") { browser.back() }
                .keys(.up).disabled(!browser.canGoBack)
            Button("Open") { if let item = browser.selected.first { browser.open(item) } }
                .keys(.open).disabled(browser.selection.count != 1)
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    let browser = Browser()
    let guide = Guide()

    func applicationDidFinishLaunching(_ note: Notification) { browser.wireless.start(); browser.updater.look() }

    func applicationDidBecomeActive(_ note: Notification) { browser.updater.look() }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !browser.active.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop copying and quit?"
        alert.informativeText = "Files that have finished copying are kept. The one in progress is not."
        alert.addButton(withTitle: "Keep Copying")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ note: Notification) {
        browser.wireless.shutDown()
        Arrival.noteQuit()
        try? FileManager.default.removeItem(at: browser.scratch)
    }
}
