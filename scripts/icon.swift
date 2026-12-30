// Draws AppIcon.icns, the plain light icon for anything that can't show the layered one in AppIcon.icon.
// Usage: icon <output.iconset> [preview.png]
import AppKit
import SwiftUI

private func hex(_ h: UInt) -> Color {
    Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
}
private func round(_ r: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: r, style: .continuous) }

private struct Photo: View {
    let top: UInt, bottom: UInt, w: CGFloat, h: CGFloat
    var r: CGFloat = 22
    var body: some View {
        round(r).fill(LinearGradient(colors: [hex(top), hex(bottom)], startPoint: .top, endPoint: .bottom)).frame(width: w, height: h)
    }
}

struct Icon: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [hex(0xFFFFFF), hex(0xDFE0F2)], startPoint: .top, endPoint: .bottom)
            ZStack {
                round(104).fill(hex(0x17182A)).frame(width: 424, height: 680)
                    .shadow(color: hex(0x2B2A5A).opacity(0.28), radius: 26, y: 20)
                wall.frame(width: 372, height: 628).clipShape(round(80))
                Circle().fill(hex(0x17182A)).frame(width: 40).offset(y: -258)
                // The photo on its way out, from the gap it left behind.
                Photo(top: 0x5CCBFF, bottom: 0x1F7BF2, w: 232, h: 232, r: 50)
                    .overlay(round(50).strokeBorder(.white, lineWidth: 14))
                    .shadow(color: hex(0x17182A).opacity(0.32), radius: 18, y: 12)
                    .offset(x: 212, y: 26)
            }
            .offset(x: -52)
        }
        .frame(width: 824, height: 824)
        .clipShape(round(186))
        .overlay(round(186).strokeBorder(.black.opacity(0.08), lineWidth: 3))
        .frame(width: 1024, height: 1024)
    }

    private var wall: some View {
        let gap: CGFloat = 12
        return VStack(spacing: gap) {
            Photo(top: 0xFF7F9F, bottom: 0xF03E74, w: 372, h: 214)
            HStack(spacing: gap) {
                Photo(top: 0xA98BFF, bottom: 0x6B45F2, w: (372 - gap) / 2, h: 232)
                Color.clear.frame(width: (372 - gap) / 2, height: 232)
            }
            HStack(spacing: gap) {
                Photo(top: 0xFFD873, bottom: 0xFFA62B, w: 214, h: 158)
                Photo(top: 0x62E3B4, bottom: 0x10B184, w: 146, h: 158)
            }
        }
    }
}

private struct Preview: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach([0xF2F2F5, 0x1C1C1E] as [UInt], id: \.self) { back in
                HStack(spacing: 22) {
                    ForEach([400.0, 128, 64, 32, 16], id: \.self) { s in
                        Icon().scaleEffect(s / 1024).frame(width: s, height: s)
                    }
                }
                .padding(16).background(hex(back))
            }
        }
    }
}

@main struct Draw {
    static func png(_ view: some View, scale: CGFloat, to path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let data = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try! data.write(to: URL(filePath: path))
    }

    static func main() {
        let out = CommandLine.arguments[1]
        try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        for size in [32, 128, 256, 512] {
            // Anything drawn at 32 pixels or less makes macOS put a dark frame around it. Let it shrink a bigger one.
            for scale in [1, 2] where size * scale > 32 {
                let px = CGFloat(size * scale)
                png(Icon(), scale: px / 1024, to: "\(out)/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png")
            }
        }
        if CommandLine.arguments.count > 2 { png(Preview(), scale: 1, to: CommandLine.arguments[2]) }
    }
}
