import SwiftUI
import AppKit

/// The real Spotify app icon (from the installed client), used for
/// attribution next to Spotify content.
struct SpotifyMark: View {
    var size: CGFloat = 16
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Circle().fill(Theme.spotify).frame(width: size, height: size)
                .overlay(Image(systemName: "waveform").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.black))
        }
    }
}

// SwiftUI TextField drops focus in some macOS window setups; this wraps NSTextField.
class FocusableTextField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        super.mouseDown(with: event)
        window?.makeFirstResponder(self)
    }
    override var acceptsFirstResponder: Bool { true }
}

struct NativeTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    func makeNSView(context: Context) -> FocusableTextField {
        let f = FocusableTextField()
        f.placeholderString = placeholder
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.textColor = NSColor(Theme.text)
        f.delegate = context.coordinator
        f.cell?.lineBreakMode = .byTruncatingTail
        return f
    }
    func updateNSView(_ v: FocusableTextField, context: Context) {
        if v.stringValue != text { v.stringValue = text }
        context.coordinator.parent = self
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeTextField
        init(_ p: NativeTextField) { parent = p }
        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.text = f.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(); return true }
            return false
        }
    }
}

struct InputBox: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var body: some View {
        NativeTextField(placeholder: placeholder, text: $text, onSubmit: onSubmit)
            .frame(height: 20)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.surfaceBg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
    }
}

final class FocusableSecureField: NSSecureTextField {
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        super.mouseDown(with: event)
        window?.makeFirstResponder(self)
    }
    override var acceptsFirstResponder: Bool { true }
}

struct SecureInputBox: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String

    func makeNSView(context: Context) -> FocusableSecureField {
        let f = FocusableSecureField()
        f.placeholderString = placeholder
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.textColor = NSColor(Theme.text)
        f.delegate = context.coordinator
        return f
    }
    func updateNSView(_ v: FocusableSecureField, context: Context) {
        if v.stringValue != text { v.stringValue = text }
        context.coordinator.text = $text
    }
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            text.wrappedValue = f.stringValue
        }
    }
}
