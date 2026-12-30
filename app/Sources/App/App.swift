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
            .commands { Commands(browser: delegate.browser) }
        Settings { SettingsView(browser: delegate.browser) }
    }
}

struct Commands: SwiftUI.Commands {
    @Bindable var browser: Browser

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
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!browser.canEditFolder)
            Button("Send over Wi-Fi…") { browser.wireless.chooseAndSend() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Add Files…") { browser.addFiles() }
                .keyboardShortcut("o").disabled(!browser.canWrite)
            Divider()
            Button("Back Up New Photos") { browser.backUp() }
                .keyboardShortcut("b").disabled(browser.place == nil || browser.backingUp || browser.backup.fresh.isEmpty)
            Divider()
            Button(browser.current?.wantsPause == true ? "Resume Copying" : "Pause Copying") { if let t = browser.current { t.pause(!t.wantsPause) } }
                .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(browser.current?.canPause != true)
            Divider()
            Button("Save to Downloads") { browser.saveToDownloads() }
                .keyboardShortcut("s").disabled(browser.selection.isEmpty)
            Button("Save To…") { browser.saveToFolder() }
                .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(browser.selection.isEmpty)
            Button("Move to Mac…") { browser.moveToFolder() }.disabled(browser.selection.isEmpty || !browser.canWrite)
            Divider()
            Button("Delete…") { browser.confirmingDelete = browser.selected }
                .keyboardShortcut(.delete).disabled(browser.selection.isEmpty || !browser.canWrite)
        }
        CommandGroup(replacing: .textEditing) {
            Button("Find on Phone") { browser.startSearch() }.keyboardShortcut("f").disabled(browser.place == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Paste Files to Phone") { browser.paste() }
                .keyboardShortcut("v", modifiers: [.command, .option]).disabled(!browser.canWrite)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Hidden Files", isOn: $browser.showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Refresh") { browser.refresh(); browser.gather() }
                .keyboardShortcut("r").disabled(browser.place == nil)
            Divider()
        }
        CommandMenu("Go") {
            Button("Home") { browser.show(.home) }.keyboardShortcut("0").disabled(!browser.canGoBack)
            Button("Photos") { browser.show(.photos) }.keyboardShortcut("1").disabled(browser.place == nil)
            Button("Videos") { browser.show(.videos) }.keyboardShortcut("2").disabled(browser.place == nil)
            Button("All Files") { browser.show(.files) }.keyboardShortcut("3").disabled(browser.place == nil)
            Divider()
            Button("Back") { browser.back() }.keyboardShortcut("[").disabled(!browser.canGoBack)
            Button("Forward") { browser.goForward() }.keyboardShortcut("]").disabled(browser.forward.isEmpty)
            Button("Enclosing Folder") { browser.back() }
                .keyboardShortcut(.upArrow).disabled(!browser.canGoBack)
            Button("Open") { if let item = browser.selected.first { browser.open(item) } }
                .keyboardShortcut(.downArrow).disabled(browser.selection.count != 1)
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    let browser = Browser()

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
