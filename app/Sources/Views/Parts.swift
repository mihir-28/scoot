import SwiftUI

/// An icon, a short title and a line or two about it.
struct Tip: View {
    let symbol: String, title: String, text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 19)).frame(width: 30, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ConnectionHelp: View {
    let wireless: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Tip(symbol: "hand.tap", title: "Choose File Transfer", text: "Unlock the phone, swipe down, tap the USB notification, then pick File Transfer.")
            Tip(symbol: "cable.connector", title: "Try another cable", text: "Many cables only charge and can’t carry files.")
            Tip(symbol: "laptopcomputer", title: "Skip the hub", text: "Plug straight into the Mac. Some hubs and docks don’t pass phones through.")
            if wireless {
                Divider()
                Tip(symbol: "wifi", title: "Using Wi-Fi?", text: "Put both on the same network, turn on Bluetooth on the phone, and switch off any VPN.")
            }
        }
        .padding(22)
        .frame(width: 370)
    }
}

struct PhotosOnlyNote: View {
    var body: some View {
        Label("The phone is sharing photos only. To see everything, choose File Transfer in its USB settings.",
              systemImage: "photo")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
    }
}

extension View {
    /// Glass, backed solidly enough to read over any photo passing underneath.
    func floating(in shape: some Shape) -> some View {
        background(Color(nsColor: .windowBackgroundColor).opacity(0.78), in: shape).glassEffect(.regular, in: shape)
    }
}

/// The main button of a bar or screen. It keeps its colour when another window is in front, because
/// people drag and click between Scoot and Finder.
struct MainAction: ButtonStyle {
    var wide = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 40 : 32)
            .background(.tint, in: .capsule)
            .overlay { Capsule().fill(.black.opacity(configuration.isPressed ? 0.18 : 0)) }
            .opacity(enabled ? 1 : 0.5)
            .contentShape(.capsule)
    }
}
