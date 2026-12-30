import SwiftUI

struct SettingsView: View {
    @Bindable var browser: Browser
    @State private var opensOnArrival = Arrival.isOn
    @State private var name = ""
    private var wireless: Wireless { browser.wireless }

    var body: some View {
        Form {
            Section {
                Toggle("Receive over Wi-Fi with Quick Share", isOn: .init { wireless.isOn } set: { wireless.turn($0) })
                TextField("Name phones see", text: $name)
                    .onSubmit { wireless.rename(name); name = wireless.name }
                    .disabled(!wireless.isOn)
            } footer: {
                Text(wireless.problem ?? "Phones on the same Wi-Fi can find this Mac while Scoot is open. Scoot always asks before saving anything.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open Scoot when a phone is plugged in", isOn: $opensOnArrival)
                    .onChange(of: opensOnArrival) { _, on in
                        guard on != Arrival.isOn else { return }
                        if on {
                            do { try Arrival.turnOn() } catch { browser.alert = error.localizedDescription; opensOnArrival = false }
                        } else { Arrival.turnOff() }
                    }
                    .disabled(!Arrival.canOffer && !opensOnArrival)
            } footer: {
                Text(Arrival.canOffer ? "The phone needs to be set to File Transfer." : "Move Scoot into Applications to use this.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Backup folder") {
                    Text(browser.backup.folder?.lastPathComponent ?? "Not chosen yet")
                    Button("Change…") { _ = browser.chooseBackupFolder() }.disabled(browser.backingUp)
                }
                Toggle("Show hidden files", isOn: $browser.showHidden)
            }
            Section {
                Toggle("Look for updates when Scoot opens", isOn: .init { browser.updater.automatic } set: { browser.updater.automatic = $0 })
            } footer: {
                Text("Scoot asks GitHub for the latest version number and sends nothing about you or your phone.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
        .onAppear { name = wireless.name }
        .onDisappear { wireless.rename(name) }
    }
}
