import Foundation

/// Whether Help covers the page, and which topic it's on.
@Observable final class Guide {
    var topic: Topic? = .connect
    private(set) var isOpen = false

    /// From the menus, where choosing the same thing again puts it away.
    func toggle(_ new: Topic) {
        if isOpen, topic == new { return close() }
        topic = new
        isOpen = true
    }
    func close() { isOpen = false }
}

/// The pages of Help, and what they say.
enum Topic: String, CaseIterable {
    case connect = "Connect a Phone", copy = "Copy Files", backUp = "Back Up", wifi = "Share over Wi-Fi", search = "Search"
    case shortcuts = "Keyboard Shortcuts", trouble = "If Something’s Wrong"

    var symbol: String {
        switch self {
        case .connect: "cable.connector"
        case .copy: "arrow.left.arrow.right"
        case .backUp: "arrow.down.to.line"
        case .wifi: "wifi"
        case .search: "magnifyingglass"
        case .shortcuts: "keyboard"
        case .trouble: "lifepreserver"
        }
    }

    /// Written like release notes, one paragraph or item to a line.
    var text: String {
        switch self {
        case .connect: """
            There’s nothing to install on the phone.
            ## With a cable
            1. Plug the phone into the Mac and unlock it.
            2. Swipe down on the phone and tap the USB notification.
            3. Choose **File Transfer**.
            The phone then appears in Scoot by itself.
            ## Over Wi-Fi
            Put the phone and the Mac on the same Wi-Fi and leave Scoot open. You can send files both ways, but browsing and backing up need the cable.
            ## Two phones, or a memory card
            Scoot shows one at a time. Choose which with the phone button in the toolbar.
            """
        case .copy: """
            ## To the Mac
            - Select files and click **Save to Downloads**, or **Save To…** to choose a folder.
            - Or drag them out to Finder.
            - **Move to Mac…**, in the right-click menu, deletes each file from the phone once it’s safely on the Mac.
            ## To the phone
            - Drop files on the window. On the home screen they go to the phone’s Download folder. In **All Files** they go to the folder you’re in.
            ## Keep a Mac folder on the phone
            Choose **File > Synced Folders…** and add one, such as your music. Each time you click **Sync**, Scoot sends what’s new. Nothing on the phone is deleted or replaced, and nothing is copied back.
            ## Rename many files
            Select them and click **Rename**. Number them, replace part of their names or add to them. You see every new name before anything changes.
            ## While it copies
            - Keep browsing, or pause from the note at the top right. Point at it to see the buttons.
            - Files take turns. If several are waiting, the list button shows them all, and you can choose what goes next.
            - If the cable comes out, connect the phone again within 10 minutes and the copy carries on.
            ## If something is there already
            Scoot asks whether to skip it or keep both. It never replaces a file.
            """
        case .backUp: """
            Click **Back Up** on the home screen and choose a folder. From then on, one click copies only the photos and videos you haven’t saved yet, sorted by month.
            - Stop whenever you like. The next backup carries on from there.
            - You can move photos out of the backup folder. They aren’t copied again.
            - Nothing is ever deleted from the phone.
            ## Include more
            It backs up photos and videos only. To add another folder, right-click it in **All Files** and choose **Include in Backup**. The **⋯** button next to the backup button lists the folders you added.
            ## Start again
            Scoot keeps a list of what it has saved in the backup folder, in a hidden file called `.scoot-backup`. Delete that file and everything counts as new.
            """
        case .wifi: """
            Put both on the same Wi-Fi, and turn on Bluetooth on the phone.
            ## From the phone
            1. On the phone, tap **Share**, then **Quick Share**.
            2. Choose the Mac. It’s called Scoot, unless you changed the name in Settings.
            3. Check that both show the same number, then click **Accept**.
            Files arrive in your Downloads folder. Links and text are copied, ready to paste.
            ## To the phone
            1. Choose **File > Send over Wi-Fi…**, or drop files on Scoot when no phone is connected by cable.
            2. Scan the code with the phone’s camera and tap the Quick Share link.
            """
        case .search: """
            Press **⌘F** and type. Scoot searches the whole phone, or only the folder you’re in, and shows where each file is.
            - Capitals and accents don’t matter.
            - Words can match the folder too: `goa mp4` finds the videos in a folder called Goa 2024.
            - Choose a kind, size or date to narrow it down. These work without typing, so **Over 1 GB** lists the biggest files on the phone.
            - Right-click a result and choose **Show in Its Folder** to go there.
            ## What takes up the space
            Click the storage bar on the home screen, or choose **Go > Storage Map** (⌘4). The bigger something is, the more space it takes. Draw it as blocks, bubbles, rings or bars, whichever you like best. Click a folder to look inside. Right-click anything to move it to the Mac or delete it.
            ## When something’s missing
            Scoot reads the whole phone in the background after you connect it. Until then, some results and folder sizes are missing.
            """
        case .shortcuts: ""
        case .trouble: """
            ## The phone doesn’t show up
            1. Unlock it, tap the USB notification and choose **File Transfer**.
            2. Try another cable. Many only charge.
            3. Plug straight into the Mac, not a hub.
            ## The Mac doesn’t show up in Quick Share
            - Both need to be on the same Wi-Fi, with Bluetooth on and any VPN off. Guest and office networks often keep devices apart.
            - In **System Settings > Privacy & Security > Local Network**, check that Scoot is allowed.
            ## The phone stopped answering
            Scoot notices and connects again, which takes up to a minute. If it doesn’t, unplug the phone and plug it back in.
            ## Something in Android/data is missing
            Android hides most of that folder from every app that connects over USB.
            ## Still stuck?
            Choose **Help > Send Feedback…** (⇧⌘I) from any page. You don’t need an account.
            """
        }
    }
}
