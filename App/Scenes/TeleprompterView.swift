import AppKit
import SwiftUI

// Phase 37b/37c — the prompter UI shared by the floating window and the notch page. `compact` is the notch
// layout: scrolling text plus a play button; the full layout adds speed/size/mirror, editing and links.

private extension Color {
    init(teleprompterHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { self = .white; return }
        self = Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    var teleprompterHex: String {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
    }
}

/// Measurement and drawing share the same glyph layout, including fallback fonts and bidirectional text.
final class TeleprompterTextCanvas: NSView {
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    private var documentID: UUID?
    private var fontSize: Double = 0
    private var color = NSColor.white
    private var anchor = 0
    private var readingLine = 0.35
    var onScroll: ((Double) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func configure(document: TeleprompterDocument, fontSize: Double, width: Double, color: NSColor) {
        let changedDocument = documentID != document.id
        let changedTextStyle = self.fontSize != fontSize || self.color != color
        guard changedDocument || changedTextStyle || container.size.width != width else { return }
        container.size.width = width
        if changedDocument || changedTextStyle {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            storage.setAttributedString(NSAttributedString(string: document.text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .paragraphStyle: paragraph,
                .foregroundColor: color
            ]))
        }
        // Shaping during layout changes glyph indices in mixed-direction and fallback-font runs.
        layoutManager.ensureLayout(for: container)
        if changedDocument { setAccessibilityValue(document.text) }
        documentID = document.id
        self.fontSize = fontSize
        self.color = color
        needsDisplay = true
    }

    func setAnchor(_ utf16Offset: Int, readingLine: Double) {
        guard anchor != utf16Offset || self.readingLine != readingLine else { return }
        let previousCenter = line(forUTF16Offset: anchor)?.center
        let nextCenter = line(forUTF16Offset: utf16Offset)?.center
        if previousCenter != nextCenter || self.readingLine != readingLine { needsDisplay = true }
        anchor = utf16Offset
        self.readingLine = readingLine
    }

    func line(forUTF16Offset offset: Int) -> (center: Double, range: NSRange)? {
        guard storage.length > 0, layoutManager.numberOfGlyphs > 0 else { return nil }
        let index = min(max(offset, 0), storage.length - 1)
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        var glyphRange = NSRange()
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphRange)
        return (Double(rect.midY), layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let line = line(forUTF16Offset: anchor) else { return }
        let origin = NSPoint(x: (bounds.width - container.size.width) / 2,
                             y: bounds.height * readingLine - line.center)
        let visible = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(-event.scrollingDeltaY)
    }
}

private struct TeleprompterTextSurface: NSViewRepresentable {
    @ObservedObject var model: TeleprompterModel
    let presenter: UUID
    let width: Double

    func makeNSView(context: Context) -> TeleprompterTextCanvas { TeleprompterTextCanvas(frame: .zero) }

    func updateNSView(_ view: TeleprompterTextCanvas, context: Context) {
        view.configure(document: model.document, fontSize: model.fontSize, width: width,
                       color: NSColor(Color(teleprompterHex: model.textColorHex)))
        view.setAnchor(model.document.utf16Offset(at: model.cursor.character), readingLine: model.readingLine)
        view.onScroll = { [weak model] delta in model?.nudge(delta, from: presenter) }
    }
}

struct TeleprompterScrollArea: View {
    @ObservedObject var model: TeleprompterModel
    let presenter: UUID

    var body: some View {
        GeometryReader { geo in
            let textWidth = max(geo.size.width - 28, 10) * model.wrapWidth
            let eyeLine = geo.size.height * model.readingLine
            ZStack(alignment: .top) {
                if model.script.isEmpty {
                    Text("Add a script in the Teleprompter window.")
                        .font(.system(size: 13)).foregroundColor(.white.opacity(0.6)).padding(.top, geo.size.height * 0.3)
                } else {
                    TeleprompterTextSurface(model: model, presenter: presenter, width: textWidth)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // Eye-line marker: where the line being read should sit, just under the camera.
                HStack {
                    Image(systemName: "arrowtriangle.right.fill").foregroundColor(.orange)
                    Spacer()
                    Image(systemName: "arrowtriangle.left.fill").foregroundColor(.orange)
                }
                .font(.system(size: 9))
                .offset(y: eyeLine - 5)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
            .scaleEffect(x: model.mirrored ? -1 : 1, y: 1)
        }
    }
}

struct TeleprompterView: View {
    @ObservedObject var model = TeleprompterModel.shared
    let presenter: UUID
    var compact = false
    let onHide: () -> Void
    @State private var editing = false
    @StateObject private var reader = LinkReaderModel()

    var body: some View {
        VStack(spacing: 8) {
            if reader.isActive {
                LinkReaderPane(reader: reader, model: model)
            } else if editing && !compact {
                TextEditor(text: $model.script).font(.system(size: 13)).frame(minHeight: 120)
            } else {
                TeleprompterScrollArea(model: model, presenter: presenter)
                    .onAppear { model.setReaderVisible(true, from: presenter) }
                    .onDisappear { model.setReaderVisible(false, from: presenter) }
            }
            controls
            if !compact { readerSettings }
            if !compact { studioSettings }
            if !compact && !reader.isActive && !model.links.isEmpty { linkChips }
        }
        .padding(compact ? 0 : 12)
        .background(compact ? Color.clear : Color.black)
        .colorScheme(.dark)
    }

    private var playsHere: Bool { model.activePresenter == presenter && (model.isPlaying || model.isRequestingMicrophone) }

    private var canNudge: Bool {
        model.activePresenter == presenter && !model.script.isEmpty && !editing && !reader.isActive
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Toggle("Manual", isOn: $model.manual)
                .toggleStyle(.button)
                .disabled(editing || reader.isActive)
            if !model.manual {
                Toggle("Voice Pace", isOn: $model.voicePace)
                    .toggleStyle(.button)
                    .disabled(editing || reader.isActive)
                if model.activePresenter == presenter && model.isListening {
                    Image(systemName: "mic.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel(Text("Microphone"))
                }
                Button { model.togglePlay(from: presenter) } label: { Image(systemName: playsHere ? "pause.fill" : "play.fill") }
                    .disabled(editing || reader.isActive)
                    .keyboardShortcut(.space, modifiers: [])
                    .accessibilityLabel(playsHere ? Text("Pause") : Text("Play"))
            }
            Button { model.restart() } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel(Text("Restart"))
            if !compact || model.manual {
                Button { model.nudge(-30, from: presenter) } label: { Image(systemName: "chevron.up") }
                    .accessibilityLabel(Text("Back"))
                    .keyboardShortcut(.upArrow, modifiers: [])
                    .disabled(!canNudge)
                Button { model.nudge(30, from: presenter) } label: { Image(systemName: "chevron.down") }
                    .accessibilityLabel(Text("Forward"))
                    .keyboardShortcut(.downArrow, modifiers: [])
                    .disabled(!canNudge)
            }
            if !compact {
                Spacer(minLength: 0)
                Button(editing ? "Done" : "Edit") {
                    editing.toggle()
                    if playsHere { model.pause() }
                }
                Button(action: hide) {
                    Label("Hide Prompter", systemImage: "eye.slash")
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            } else {
                Spacer(minLength: 0)
                Button { TeleprompterWindowController.shared.show() } label: { Image(systemName: "rectangle.expand.vertical") }
                    .accessibilityLabel(Text("Open Teleprompter Window"))
                Button(action: hide) { Image(systemName: "eye.slash") }
                    .accessibilityLabel(Text("Hide Prompter"))
                    .help(Text("Hide Prompter"))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
    }

    private func hide() {
        model.hidePrompter(from: presenter)
        onHide()
    }

    private var readerSettings: some View {
        HStack(spacing: 10) {
            Image(systemName: "hare").accessibilityHidden(true)
            Slider(value: $model.wpm, in: TeleprompterSpeed.wpmRange) { Text("Words Per Minute") }
                .labelsHidden()
                .frame(width: 90)
                .disabled(model.manual)
            Text(verbatim: "\(Int(model.wpm))")
                .monospacedDigit()
                .frame(width: 28)
            Image(systemName: "textformat.size").accessibilityHidden(true)
            Slider(value: $model.fontSize, in: TeleprompterSpeed.fontRange) { Text("Font Size") }
                .labelsHidden()
                .frame(width: 80)
            Toggle(isOn: $model.mirrored) { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                .toggleStyle(.button).accessibilityLabel(Text("Mirror"))
            if model.voicePace && !model.manual {
                Image(systemName: "mic").accessibilityHidden(true)
                Slider(value: $model.voiceSensitivity, in: 0...1) { Text("Microphone Sensitivity") }
                    .labelsHidden()
                    .frame(width: 80)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
    }

    private var studioSettings: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reading Line").lineLimit(1).minimumScaleFactor(0.75).accessibilityHidden(true)
                Slider(value: $model.readingLine, in: 0.2...0.6) { Text("Reading Line") }
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Wrap Width").lineLimit(1).minimumScaleFactor(0.75).accessibilityHidden(true)
                Slider(value: $model.wrapWidth, in: 0.4...1) { Text("Wrap Width") }
                    .labelsHidden()
            }
            ColorPicker(selection: Binding(
                get: { Color(teleprompterHex: model.textColorHex) },
                set: { model.textColorHex = $0.teleprompterHex }
            ), supportsOpacity: false) { Image(systemName: "paintpalette") }
                .labelsHidden()
                .accessibilityLabel(Text("Text Color"))
                .help(Text("Text Color"))
            sectionMenu
        }
        .font(.system(size: 11))
    }

    private var sectionMenu: some View {
        let sections = model.document.sections
        return Menu {
            ForEach(sections, id: \.character) { section in
                Button(section.title) { model.jump(toCharacter: section.character) }
            }
        } label: {
            Label("Section Markers", systemImage: "list.bullet")
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel(Text("Section Markers"))
        .disabled(sections.isEmpty)
    }

    private var linkChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.links, id: \.self) { url in
                    Button {
                        if playsHere { model.pause() }
                        reader.open(url)
                    } label: {
                        Label(url.host ?? url.absoluteString, systemImage: "link")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
