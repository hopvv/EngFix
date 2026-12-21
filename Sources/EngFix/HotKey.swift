import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The global shortcut. It can be changed in Settings and is stored in UserDefaults.
@MainActor
enum HotKey {
    struct Combo: Equatable {
        var code: Int
        var modifiers: Int   // Carbon flags
        var label: String
        static let standard = Combo(code: kVK_ANSI_E, modifiers: optionKey, label: "⌥E")
    }

    static var onPress: () -> Void = {}
    private static var ref: EventHotKeyRef?
    private static var handlerInstalled = false

    static var combo: Combo {
        let d = UserDefaults.standard
        guard let label = d.string(forKey: "hotKeyLabel") else { return .standard }
        return Combo(code: d.integer(forKey: "hotKeyCode"), modifiers: d.integer(forKey: "hotKeyModifiers"), label: label)
    }

    /// Returns false, keeping the previous shortcut, if macOS refuses this one.
    static func change(to new: Combo) -> Bool {
        guard register(new) else {
            register(combo)
            return false
        }
        let d = UserDefaults.standard
        d.set(new.code, forKey: "hotKeyCode")
        d.set(new.modifiers, forKey: "hotKeyModifiers")
        d.set(new.label, forKey: "hotKeyLabel")
        return true
    }

    @discardableResult
    static func register(_ combo: Combo) -> Bool {
        if !handlerInstalled {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.onPress() }
                return noErr
            }, 1, &type, nil, nil)
            handlerInstalled = true
        }
        unregister()
        let id = EventHotKeyID(signature: OSType(0x454E4746), id: 1)
        return RegisterEventHotKey(UInt32(combo.code), UInt32(combo.modifiers), id,
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }

    static func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    /// nil unless the event has ⌘, ⌥ or ⌃, or is a function key: anything else would block normal typing.
    static func combo(from event: NSEvent) -> Combo? {
        let functionKeys = [
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let special = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        ]
        let code = Int(event.keyCode)
        let flags = event.modifierFlags
        guard functionKeys[code] != nil || !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        var modifiers = 0, label = ""
        for (flag, carbon, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                       (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
            modifiers |= carbon
            label += symbol
        }
        let key = functionKeys[code] ?? special[code] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        return Combo(code: code, modifiers: modifiers, label: label + key)
    }
}

struct HotKeyRecorder: View {
    @State private var combo = HotKey.combo
    @State private var monitor: Any?
    @State private var message = ""

    var body: some View {
        LabeledContent("Phím tắt hiện icon") {
            HStack {
                if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.orange) }
                Button(monitor == nil ? combo.label : "Bấm phím mới… (Esc để huỷ)") {
                    if monitor == nil { start() } else { stop(); HotKey.register(combo) }
                }
                if combo != .standard, monitor == nil {
                    Button("Mặc định") { apply(.standard) }
                }
            }
        }
        .onDisappear { if monitor != nil { stop(); HotKey.register(combo) } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if monitor != nil { stop(); HotKey.register(combo) }
        }
    }

    private func start() {
        message = ""
        HotKey.unregister()   // so the current shortcut can be pressed again
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stop()
                HotKey.register(combo)
            } else if let new = HotKey.combo(from: event) {
                stop()
                apply(new)
            } else {
                message = "Cần kèm ⌘, ⌥ hoặc ⌃"
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func apply(_ new: HotKey.Combo) {
        let ok = HotKey.change(to: new)
        message = ok ? "" : "macOS không cho dùng \(new.label)"
        combo = HotKey.combo
    }
}
