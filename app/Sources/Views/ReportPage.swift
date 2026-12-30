import SwiftUI

/// Tell us what went wrong or could be better, without leaving Scoot or needing an account anywhere.
struct ReportPage: View {
    @Bindable var report: Report
    @FocusState private var typing: Bool

    @State private var hiding = false

    var body: some View {
        Group {
            if case .sent(let number, let url) = report.stage { thanks(number, url) } else {
                ScrollView { page(form).padding(.vertical, 24) }
                    // Always in view, however long the form gets.
                    .safeAreaInset(edge: .bottom, spacing: 0) { page(footer).padding(.vertical, 14).background(.bar).overlay(alignment: .top) { Divider() } }
            }
        }
        .background { Button("Close") { report.close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .sheet(isPresented: $hiding) { HidingSheet(report: report) { hiding = false } }
    }

    private func page(_ content: some View) -> some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 28).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var form: some View {
        HStack {
            Picker("What is it?", selection: $report.kind) { ForEach(Report.Kind.allCases, id: \.self) { Text($0.name).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            if report.kind == .problem {
                Picker("What it’s about", selection: $report.area) {
                    if report.area == nil { Text("Choose what it’s about").tag(Report.Area?.none) }
                    ForEach(Report.Area.allCases, id: \.self) { Text($0.rawValue).tag(Report.Area?.some($0)) }
                }
                .labelsHidden().fixedSize()
            }
        }
        .controlSize(.large)
        Text(report.kind.question).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
        field("In a few words") {
            TextField("In a few words", text: $report.title, prompt: Text(report.kind.example))
                .textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 34).background(box).focused($typing)
                .onChange(of: report.title) { _, new in if new.count > Report.longestTitle { report.title = String(new.prefix(Report.longestTitle)) } }
        }
        field(report.kind.details) {
            TextEditor(text: $report.what)
                .font(.body).scrollContentBackground(.hidden).padding(.horizontal, 5).padding(.vertical, 8).frame(height: 118).background(box)
                .accessibilityLabel(report.kind.details)
                .onChange(of: report.what) { _, new in if new.count > Report.longestText { report.what = String(new.prefix(Report.longestText)) } }
        }
        screenshot
        field("Your email, if you’d like an answer") {
            TextField("Your email", text: $report.email, prompt: Text("Optional"))
                .textFieldStyle(.plain).textContentType(.emailAddress).padding(.horizontal, 10).frame(height: 34).background(box)
            Text(report.emailWorks ? "Only the maker of Scoot sees it. It isn’t part of the public report." : "That doesn’t look like an email address.")
                .font(.callout).foregroundStyle(report.emailWorks ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
        .onAppear { if report.title.isEmpty { typing = true } }
    }

    @ViewBuilder private var footer: some View {
        if case .failed(let why) = report.stage {
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label(warning, systemImage: "eye").fixedSize(horizontal: false, vertical: true)
                Text("Also sent: \(details)").foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer(minLength: 0)
            if report.stage == .sending { ProgressView().controlSize(.small) }
            Button(retrying ? "Try Again" : "Send") { Task { await report.send() } }
                .buttonStyle(MainAction()).keyboardShortcut(.return).disabled(!report.canSend).fixedSize()
                .help("Send it (⌘Return)")
        }
    }

    private var warning: String {
        report.addsShot && report.shot != nil ? "Anyone can read this and see the picture. Hide what’s private." : "Anyone can read this, so leave out anything private."
    }

    private var retrying: Bool { if case .failed = report.stage { true } else { false } }

    @ViewBuilder private var screenshot: some View {
        if let shot = report.shot, let image = NSImage(data: shot) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Add a picture of Scoot’s window", isOn: $report.addsShot)
                if report.addsShot {
                    HStack(alignment: .bottom, spacing: 14) {
                        Image(nsImage: image).resizable().frame(width: 132 * image.size.width / max(image.size.height, 1), height: 132)
                            .clipShape(.rect(cornerRadius: 10, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator) }
                            .onTapGesture { hiding = true }
                            .accessibilityLabel("The picture that will be sent")
                        Button("Hide Parts…", systemImage: "rectangle.dashed") { hiding = true }.help("Black out names, photos or files")
                    }
                }
            }
        }
    }

    private func thanks(_ number: Int, _ url: URL) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.tint).padding(.bottom, 6)
            Text("Thank you").font(.title.bold())
            Text("Your \(report.kind == .problem ? "report" : "idea") is number \(String(number)). Answers appear on GitHub.").foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("See It on GitHub") { NSWorkspace.shared.open(url) }.buttonStyle(.glass).controlSize(.extraLarge)
                Button("Done") { report.close() }.buttonStyle(MainAction()).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }

    private func field(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.medium).accessibilityHidden(true)
            content()
        }
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.quaternary.opacity(0.5))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.separator) }
    }

    private var details: String {
        ["Scoot \(report.about.scoot)", "macOS \(report.about.macos)", report.about.phone].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Drag over whatever shouldn't be seen.
private struct HidingSheet: View {
    @Bindable var report: Report
    let close: () -> Void
    @State private var drawing: CGRect?

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Hide parts of the picture").font(.title2.bold())
                Text("Drag over anything private. It’s blacked out before the picture is sent.").foregroundStyle(.secondary)
            }
            if let shot = report.shot, let image = NSImage(data: shot) {
                Image(nsImage: image).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { box in
                            if let drawing { Rectangle().fill(.black).frame(width: drawing.width * box.size.width, height: drawing.height * box.size.height).offset(x: drawing.minX * box.size.width, y: drawing.minY * box.size.height) }
                            Color.clear.contentShape(.rect).gesture(drag(in: box.size))
                        }
                    }
                    .overlay { Rectangle().strokeBorder(.separator) }
                    .frame(maxWidth: 700, maxHeight: 440)
                    .accessibilityLabel("The picture, with \(report.covers.count) parts hidden")
            }
            HStack(spacing: 10) {
                Button("Undo") { report.covers.removeLast() }.keyboardShortcut("z").disabled(report.covers.isEmpty)
                Button("Show Everything") { report.covers = [] }.disabled(report.covers.isEmpty)
                Spacer()
                Button("Done", action: close).buttonStyle(MainAction()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 748)
        .background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { drawing = part($0, size) }
            .onEnded { if let part = part($0, size) { report.covers.append(part) }; drawing = nil }
    }

    private func part(_ drag: DragGesture.Value, _ size: CGSize) -> CGRect? {
        Report.part(from: drag.startLocation, to: drag.location, in: size)
    }
}
