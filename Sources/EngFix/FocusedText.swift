import AppKit
import ApplicationServices
import Carbon.HIToolbox
import EngFixCore
import OSLog

/// Text to check, and where it came from. `element` is nil when it was read by copying.
struct Snapshot {
    let element: AXUIElement?
    let pid: pid_t
    let range: NSRange
    let text: String
    let anchor: CGRect?   // AppKit screen coordinates
    let canReplace: Bool
}

@MainActor
enum FocusedText {
    struct Field {
        let element: AXUIElement
        let pid: pid_t
        let role: String
        let value: String
    }

    private static let systemWide: AXUIElement = {
        let e = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(e, 0.3)
        return e
    }()
    private static var prepared = Set<pid_t>()

    // MARK: Reading

    static func field() -> Field? {
        guard !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return nil }
        let pid = app.processIdentifier
        prepare(app)
        let name = app.bundleIdentifier ?? "?"
        guard let element = focusedElement(pid: pid) else {
            diagnose("\(name) no focused element")
            return nil
        }
        let role: String = attr(element, kAXRoleAttribute) ?? "none"
        if UserDefaults.standard.bool(forKey: "debug") {
            let value: String? = attr(element, kAXValueAttribute)
            diagnose("\(name) role=\(role) chars=\(value?.utf16.count ?? -1) selection=\(range(element, kAXSelectedTextRangeAttribute) != nil)")
        }
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) else { return nil }
        let subrole: String? = attr(element, kAXSubroleAttribute)
        guard subrole != kAXSecureTextFieldSubrole, subrole != kAXSearchFieldSubrole else { return nil }
        if let count: Int = attr(element, kAXNumberOfCharactersAttribute), count > 50_000 { return nil }
        guard var value: String = attr(element, kAXValueAttribute) else { return nil }
        // Some web editors report their placeholder ("Type a message") as the value.
        if let placeholder: String = attr(element, kAXPlaceholderValueAttribute), value == placeholder { value = "" }
        return Field(element: element, pid: pid, role: role, value: value)
    }

    static func selection(in field: Field) -> NSRange {
        range(field.element, kAXSelectedTextRangeAttribute) ?? NSRange()
    }

    static func snapshot(of field: Field) -> Snapshot? {
        guard let selection = range(field.element, kAXSelectedTextRangeAttribute),
              let target = TextLogic.targetRange(in: field.value, selection: selection) else { return nil }
        return Snapshot(element: field.element, pid: field.pid, range: target,
                        text: (field.value as NSString).substring(with: target),
                        anchor: anchor(field.element, caret: NSMaxRange(selection)), canReplace: true)
    }

    /// For apps that expose no text through Accessibility: copy the selection.
    static func snapshotByCopying() async -> Snapshot? {
        guard !IsSecureEventInputEnabled(), let copied = await copySelection() else { return nil }
        return snapshot(ofCopied: copied)
    }

    /// For the Services menu, which hands over the selected text. Prefer the field it came from.
    static func snapshot(ofSelected selected: String) -> Snapshot? {
        if let s = field().flatMap(snapshot(of:)), TextLogic.sameIgnoringWhitespace(s.text, selected) { return s }
        return snapshot(ofCopied: selected)
    }

    private static func snapshot(ofCopied copied: String) -> Snapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let text = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= TextLogic.maxTargetLength else { return nil }
        // With nothing selected, some editors copy the whole line including its newline.
        // Pasting would then insert a duplicate, so only offer Copy when anything was trimmed.
        return Snapshot(element: nil, pid: app.processIdentifier, range: NSRange(), text: text,
                        anchor: nil, canReplace: text == copied)
    }

    /// Chromium and Electron build their accessibility tree only when asked.
    private static func prepare(_ app: NSRunningApplication) {
        enableAccessibility(app, chromium: chromiumApps.contains(app.bundleIdentifier ?? ""))
        // Teams draws its UI in a separate WebView2 process that can start later.
        if app.bundleIdentifier == teams { helpers(of: app).forEach { enableAccessibility($0, chromium: true) } }
    }

    private static let teams = "com.microsoft.teams2"
    private static let chromiumApps: Set = [
        teams, "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    private static func helpers(of app: NSRunningApplication) -> [NSRunningApplication] {
        guard let root = app.bundleURL?.path else { return [] }
        return NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != app.processIdentifier && $0.bundleURL?.path.hasPrefix(root + "/") == true
        }
    }

    private static func enableAccessibility(_ app: NSRunningApplication, chromium: Bool) {
        guard prepared.insert(app.processIdentifier).inserted else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        let manual = AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var enhanced: AXError?
        if chromium {
            enhanced = AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        diagnose("prepare \(app.bundleIdentifier ?? "?") manual=\(manual.rawValue) enhanced=\(enhanced?.rawValue ?? 1)")
    }

    private static let log = Logger(subsystem: "local.engfix.app", category: "focus")
    private static var lastDiagnosis = ""

    /// Off unless `defaults write local.engfix.app debug -bool true`. Never log the text itself.
    private static func diagnose(_ message: String) {
        guard UserDefaults.standard.bool(forKey: "debug"), message != lastDiagnosis else { return }
        lastDiagnosis = message
        log.notice("\(message, privacy: .public)")
    }

    private static func focusedElement(pid: pid_t) -> AXUIElement? {
        for root in [systemWide, AXUIElementCreateApplication(pid)] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { continue }
            let element = ref as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.3)
            return element
        }
        return nil
    }

    private static func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &ref) == .success else { return nil }
        return ref as? T
    }

    private static func axValue<T: BitwiseCopyable>(_ ref: CFTypeRef?, _ type: AXValueType, _ initial: T) -> T? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var out = initial
        return AXValueGetValue(ref as! AXValue, type, &out) ? out : nil
    }

    private static func range(_ e: AXUIElement, _ name: String) -> NSRange? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(e, name as CFString, &ref)
        return axValue(ref, .cfRange, CFRange()).map { NSRange(location: $0.location, length: $0.length) }
    }

    /// The caret if the app reports it, otherwise the field's bottom-right corner.
    private static func anchor(_ e: AXUIElement, caret: Int) -> CGRect? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &ref)
        let origin = axValue(ref, .cgPoint, CGPoint.zero)
        ref = nil
        AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &ref)
        let size = axValue(ref, .cgSize, CGSize.zero)
        let frame = origin.flatMap { o in size.map { CGRect(origin: o, size: $0) } }

        // Zero-length ranges are often unsupported, so measure the character before the caret.
        for r in [CFRange(location: caret, length: 0), CFRange(location: max(0, caret - 1), length: 1)] {
            var cfRange = r
            guard let param = AXValueCreate(.cfRange, &cfRange) else { continue }
            var out: CFTypeRef?
            AXUIElementCopyParameterizedAttributeValue(
                e, kAXBoundsForRangeParameterizedAttribute as CFString, param, &out)
            guard let rect = axValue(out, .cgRect, CGRect.zero), rect.height > 4, rect.height < 200 else { continue }
            if let frame, !frame.insetBy(dx: -20, dy: -20).intersects(rect.insetBy(dx: -1, dy: 0)) { continue }
            return flip(CGRect(x: rect.maxX, y: rect.minY, width: 1, height: rect.height))
        }
        return frame.map { flip(CGRect(x: $0.maxX - 34, y: $0.maxY - 24, width: 1, height: 20)) }
    }

    /// Accessibility uses a top-left origin; AppKit uses bottom-left of the primary screen.
    private static func flip(_ r: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
    }

    // MARK: Replacing

    /// Selects the original text, confirms the selection, then pastes, so the app's Undo works.
    /// Returns false, without touching the text, if the original can't be confirmed.
    static func replace(_ s: Snapshot, with new: String) async -> Bool {
        guard s.canReplace, isFrontmost(s.pid) else { return false }
        if let element = s.element {
            guard let current = field(), CFEqual(current.element, element),
                  let target = TextLogic.relocate(s.text, oldRange: s.range, in: current.value) else { return false }
            var cfRange = CFRange(location: target.location, length: target.length)
            guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
            AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
            var confirmed = false
            for _ in 0..<10 where !confirmed {
                try? await Task.sleep(for: .milliseconds(40))
                if let selected: String = attr(element, kAXSelectedTextAttribute) {
                    confirmed = TextLogic.sameIgnoringWhitespace(selected, s.text)
                }
            }
            guard confirmed else { return false }
        } else {
            guard await copySelection() == s.text else { return false }
        }
        guard isFrontmost(s.pid) else { return false }
        let pasteboard = NSPasteboard.general
        let saved = save(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(new, forType: .string)
        // Convention that asks clipboard managers not to record this.
        pasteboard.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        let count = pasteboard.changeCount
        press(kVK_ANSI_V)
        try? await Task.sleep(for: .milliseconds(700))
        if pasteboard.changeCount == count { restore(saved, to: pasteboard) }
        return true
    }

    private static func isFrontmost(_ pid: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private static func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = save(pasteboard)
        let before = pasteboard.changeCount
        press(kVK_ANSI_C)
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(40))
            if pasteboard.changeCount != before {
                try? await Task.sleep(for: .milliseconds(40))
                let text = pasteboard.string(forType: .string)
                restore(saved, to: pasteboard)
                return text
            }
        }
        return nil
    }

    private static func press(_ key: Int) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func save(_ p: NSPasteboard) -> [NSPasteboardItem] {
        (p.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func restore(_ items: [NSPasteboardItem], to p: NSPasteboard) {
        p.clearContents()
        if !items.isEmpty { p.writeObjects(items) }
    }
}
