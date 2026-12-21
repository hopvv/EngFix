import AppKit
import Carbon.HIToolbox
import EngFixCore
import SwiftUI

/// Buttons must work on the first click, because these panels never take focus.
private final class ClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private func makePanel() -> NSPanel {
    let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    p.level = .popUpMenu
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.hidesOnDeactivate = false
    p.canHide = false  // keep the bubble working after ⌘H
    p.becomesKeyOnlyIfNeeded = true
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    return p
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private let bubble = makePanel()
    private let popup = makePanel()

    private var watched: AXUIElement?
    private var baseline = ""
    private var lastText = ""
    private var lastChange = Date.distantPast
    private var ignoreChangesUntil = Date.distantPast
    private var evaluated = false
    private var lastSelection = NSRange()
    private var lastSelectionChange = Date.distantPast
    private var selectionEvaluated = true
    private var bubbleIsForSelection = false

    private var snapshot: Snapshot?
    /// Text picked up by the hot key, waiting for a click on the bubble.
    private var pending: Snapshot?
    private var anchor = CGRect.zero
    private var task: Task<Void, Never>?
    private var lastOtherApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        NSApp.mainMenu = mainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "wand.and.sparkles", accessibilityDescription: "EngFix")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let view = ClickHostingView(rootView: BubbleView { [weak self] in self?.bubbleClicked() })
        bubble.contentView = view
        bubble.setContentSize(CGSize(width: 30, height: 30))

        HotKey.onPress = { [weak self] in self?.hotKeyPressed() }
        if !HotKey.register(HotKey.combo) { NSLog("EngFix: hot key unavailable") }
        NSApp.servicesProvider = self
        lastOtherApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0 }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app, app.processIdentifier != getpid() { self?.lastOtherApp = app }
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePopup(); self?.dropPending() }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) { Task { @MainActor in self?.closePopup(); self?.dropPending() } }
        }
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)

        if !AXIsProcessTrusted() {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            openSettings()
        }
    }

    /// Clicking the Dock icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Watching

    private func tick() {
        if popup.isVisible {
            if let s = snapshot, NSWorkspace.shared.frontmostApplication?.processIdentifier != s.pid { closePopup() }
            return
        }
        if let pending {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pending.pid { dropPending() }
            return
        }
        guard Settings.enabled, AXIsProcessTrusted(),
              !Settings.blocked.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""),
              let field = FocusedText.field() else {
            bubble.orderOut(nil)
            watched = nil
            return
        }
        let selection = FocusedText.selection(in: field)
        let justReplaced = Date() < ignoreChangesUntil
        if watched.map({ !CFEqual($0, field.element) }) ?? true || justReplaced {
            lastSelection = selection
            lastSelectionChange = Date()
            selectionEvaluated = selection.length == 0 || justReplaced
            watched = field.element
            baseline = field.value
            lastText = field.value
            evaluated = true
            bubble.orderOut(nil)
            return
        }
        if field.value != lastText {
            lastText = field.value
            lastChange = Date()
            evaluated = false
            bubble.orderOut(nil)
            return
        }
        if selection != lastSelection {
            lastSelection = selection
            lastSelectionChange = Date()
            selectionEvaluated = selection.length == 0
            // Moving the caret keeps a bubble that came from typing.
            if selection.length > 0 || bubbleIsForSelection { bubble.orderOut(nil) }
            return
        }
        if !selectionEvaluated {
            // Wait until the drag is finished.
            guard NSEvent.pressedMouseButtons == 0, Date().timeIntervalSince(lastSelectionChange) > 0.3 else { return }
            selectionEvaluated = true
            evaluated = true
            showBubble(for: field, minWords: field.role == kAXTextAreaRole ? 2 : 3, forSelection: true)
            return
        }
        // Only after the user has typed here and then paused.
        guard !evaluated, field.value != baseline, Date().timeIntervalSince(lastChange) > 0.6 else { return }
        evaluated = true
        showBubble(for: field, minWords: field.role == kAXTextAreaRole ? 3 : 5, forSelection: false)
    }

    private func showBubble(for field: FocusedText.Field, minWords: Int, forSelection: Bool) {
        guard let s = FocusedText.snapshot(of: field), let spot = s.anchor,
              TextLogic.looksEnglish(s.text, minWords: minWords) else { return }
        bubbleIsForSelection = forSelection
        place(bubble, size: CGSize(width: 30, height: 30), near: spot, gap: 4)
        bubble.orderFrontRegardless()
    }

    // MARK: Popup

    private func bubbleClicked() {
        let spot = bubble.frame
        bubble.orderOut(nil)
        let waiting = pending
        pending = nil
        guard let s = waiting ?? FocusedText.field().flatMap(FocusedText.snapshot(of:)) else { return }
        show(s, near: spot)
    }

    private func dropPending() {
        guard pending != nil else { return }
        pending = nil
        bubble.orderOut(nil)
    }

    /// Only brings up the bubble. Nothing is sent until it is clicked.

    private func hotKeyPressed() {
        guard AXIsProcessTrusted() else { return openSettings() }
        closePopup()
        dropPending()
        bubble.orderOut(nil)
        Task {
            var found = FocusedText.field().flatMap(FocusedText.snapshot(of:))
            if found == nil { found = await FocusedText.snapshotByCopying() }
            guard let s = found else { return NSSound.beep() }
            pending = s
            let spot = s.anchor ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
            place(bubble, size: CGSize(width: 30, height: 30), near: spot, gap: 4)
            bubble.orderFrontRegardless()
        }
    }

    /// macOS activates EngFix to run a service, but reading and replacing need the source app in front.
    private func returnFocus(to app: NSRunningApplication?) async {
        guard let app else { return }
        var settled = 0
        for _ in 0..<20 where settled < 4 {
            try? await Task.sleep(for: .milliseconds(50))
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                settled += 1
            } else {
                settled = 0
                NSApp.yieldActivation(to: app)
                app.activate()
            }
        }
    }

    /// The right-click Services item, declared as NSServices in Info.plist.
    @objc func checkText(_ pasteboard: NSPasteboard, userData: String,
                         error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let selected = pasteboard.string(forType: .string) else { return }
        let mouse = CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
        closePopup()
        dropPending()
        bubble.orderOut(nil)
        let source = lastOtherApp
        // Return at once: the calling app waits for this method.
        Task {
            await returnFocus(to: source)
            guard let s = FocusedText.snapshot(ofSelected: selected) else { return NSSound.beep() }
            show(s, near: mouse)
        }
    }

    private func show(_ s: Snapshot, near spot: CGRect) {
        snapshot = s
        anchor = spot
        let model = PopupModel()
        model.original = s.text
        model.canReplace = s.canReplace
        model.onClose = { [weak self] in self?.closePopup() }
        model.onSettings = { [weak self] in self?.closePopup(); self?.openSettings() }
        model.onRetry = { [weak self, weak model] in if let model { self?.run(s, model) } }
        model.onCopy = { [weak self] text in self?.copy(text); self?.closePopup() }
        model.onReplace = { [weak self, weak model] text in if let model { self?.replace(s, text, model) } }
        model.onResize = { [weak self] size in
            guard let self else { return }
            self.place(self.popup, size: size, near: self.anchor, gap: 6)
        }
        popup.contentView = ClickHostingView(rootView: PopupView(model: model))
        place(popup, size: CGSize(width: PopupView.width, height: 90), near: spot, gap: 6)
        popup.orderFrontRegardless()
        // The on-device engine sends nothing, so only the others need the question.
        if Settings.engine != .apple, SecretDetector.looksSecret(s.text) {
            model.state = .confirm
        } else {
            run(s, model)
        }
    }

    /// The only place text goes to an engine. Reached from a click on the bubble, on the
    /// right-click menu item, or on a button in the popup.
    private func run(_ s: Snapshot, _ model: PopupModel) {
        task?.cancel()
        model.state = .loading
        task = Task {
            do {
                let result = try await Engine.suggest(s.text)
                if !Task.isCancelled { model.state = .done(result.suggestion, result.engine) }
            } catch {
                if !Task.isCancelled { model.state = .failed(error.localizedDescription) }
            }
        }
    }

    private func replace(_ s: Snapshot, _ text: String, _ model: PopupModel) {
        model.busy = true
        Task {
            if await FocusedText.replace(s, with: text) {
                ignoreChangesUntil = Date().addingTimeInterval(1)
                closePopup()
            } else {
                copy(text)
                model.busy = false
                model.message = "Không thay trực tiếp được (văn bản đã đổi hoặc app không cho phép). Đã copy, bạn dán bằng ⌘V nhé."
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func closePopup() {
        guard popup.isVisible else { return }
        task?.cancel()
        popup.orderOut(nil)
        popup.contentView = nil
        snapshot = nil
    }

    /// Below the anchor, or above it when there is no room, and always on screen.
    private func place(_ panel: NSPanel, size: CGSize, near spot: CGRect, gap: CGFloat) {
        let center = CGPoint(x: spot.midX, y: spot.midY)
        let screen = (NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var y = spot.minY - gap - size.height
        if y < screen.minY { y = spot.maxY + gap }
        y = max(screen.minY, min(y, screen.maxY - size.height))
        let x = max(screen.minX, min(spot.minX, screen.maxX - size.width))
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        panel.invalidateShadow()
    }

    // MARK: Menu and settings

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, on: Bool = false) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            return item
        }
        _ = add("Hiện bong bóng khi gõ", #selector(toggleEnabled), on: Settings.enabled)
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           app.processIdentifier != getpid() {
            add("Tắt trong \(app.localizedName ?? id)", #selector(toggleApp(_:)),
                on: Settings.blocked.contains(id)).representedObject = id
        }
        menu.addItem(.separator())
        let hint = menu.addItem(withTitle: "Phím tắt: \(HotKey.combo.label)", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        _ = add("Cài đặt…", #selector(openSettings))
        menu.addItem(withTitle: "Thoát", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleEnabled() { Settings.enabled.toggle() }

    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if Settings.blocked.contains(id) { Settings.blocked.removeAll { $0 == id } } else { Settings.blocked.append(id) }
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "EngFix"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// ⌘V in the key fields needs an Edit menu.
    private func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let app = NSMenu(title: "EngFix")
        app.addItem(withTitle: "Cài đặt…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Ẩn EngFix", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Thoát EngFix", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Đóng", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        for menu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}
