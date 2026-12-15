import Carbon.HIToolbox
import SwiftUI

final class CommandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelOperation(nil)
            return
        }
        super.keyDown(with: event)
    }
    var escape: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { escape() }
}

@MainActor
final class Marker {
    private var windows: [NSWindow] = []
    private var hide: Task<Void, Never>?

    func clear() {
        hide?.cancel()
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    func show(_ points: [CGPoint], timed: Bool) {
        clear()
        for (index, point) in points.enumerated() {
            let height = CGDisplayBounds(CGMainDisplayID()).height
            let rect = CGRect(x: point.x - 26, y: height - point.y - 26, width: 52, height: 52)
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = NSHostingView(
                rootView: ZStack {
                    Circle().strokeBorder(Color.black, lineWidth: 6)
                    Circle().inset(by: 1.5).stroke(Color.white, lineWidth: 2)
                    if points.count > 1 {
                        Text("\(index+1)").font(.headline).foregroundColor(.white)
                            .padding(4).background(.black, in: Circle()).offset(x: 16, y: -16)
                    }
                })
            w.orderFrontRegardless()
            windows.append(w)
        }
        if timed {
            hide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { self?.clear() }
            }
        }
    }

    func avoid(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first,
            windows.contains(where: { $0.frame.intersects(panel.frame) })
        else { return }
        let visible = screen.visibleFrame
        let target = panel.frame.midY > visible.midY ? visible.minY + 24 : visible.maxY - panel.frame.height - 24
        panel.setFrameOrigin(.init(x: panel.frame.minX, y: target))
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let pilot = Pilot()
    private let panel = CommandPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    private let tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var hotkey: EventHotKeyRef?
    private var escapeKey: EventHotKeyRef?
    private var didPosition = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.title = "openskydive"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.escape = { [weak self] in self?.escape() }
        let host = NSHostingView(rootView: Palette(pilot: pilot))
        host.sizingOptions = []
        panel.contentView = host
        pilot.panel = panel
        pilot.hide = { [weak self] in self?.dismiss() }
        pilot.resize = { [weak self] in self?.resize() }
        pilot.activeChanged = { [weak self] running in self?.trackEscape(running) }
        if let b = tray.button {
            let mark = Self.mark()
            mark.size = NSSize(width: 20, height: 20)
            mark.isTemplate = true
            b.image = mark
            b.target = self
            b.action = #selector(toggle)
            b.toolTip = "openskydive   ⌃⌥Space"
            b.setAccessibilityLabel("openskydive")
        }
        installHotkeys()
        present()
    }

    static func mark() -> NSImage {
        guard let url = Bundle.main.url(forResource: "Mark", withExtension: "svg"), let image = NSImage(contentsOf: url)
        else { return NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: nil)! }
        return image
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        present()
        return true
    }

    private func resize() {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let height: CGFloat = pilot.review != nil ? 130 : (pilot.message.isEmpty ? 50 : 92)
        let size = NSSize(
            width: min(pilot.settings ? 548 : 368, area.width - 24), height: pilot.settings ? 322 : height)
        let x = (didPosition ? panel.frame.midX : area.midX) - size.width / 2
        let y = didPosition ? panel.frame.maxY : area.maxY - 10
        let frame = NSRect(
            x: min(max(area.minX, x), area.maxX - size.width),
            y: min(max(area.minY, y - size.height), area.maxY - size.height),
            width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        didPosition = true
    }

    private func present() {
        resize()
        panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .focusCommand, object: nil)
    }

    private func dismiss() {
        pilot.stop(silent: true)
        pilot.settings = false
        pilot.input = ""
        panel.orderOut(nil)
    }

    private func escape() {
        if pilot.busy || pilot.listening {
            pilot.stop()
        } else if pilot.settings {
            pilot.toggleSettings()
        } else {
            dismiss()
        }
    }

    @objc private func toggle() {
        if pilot.busy || pilot.listening {
            pilot.stop()
        } else if panel.isVisible && panel.isKeyWindow {
            dismiss()
        } else {
            present()
        }
    }

    private func trackEscape(_ active: Bool) {
        if active && escapeKey == nil {
            RegisterEventHotKey(
                UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x4f53_4459, id: 2),
                GetApplicationEventTarget(), 0, &escapeKey)
        } else if !active, let key = escapeKey {
            UnregisterEventHotKey(key)
            escapeKey = nil
        }
    }

    private func installHotkeys() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ptr in
                guard let ptr, let event else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                let app = Unmanaged<App>.fromOpaque(ptr).takeUnretainedValue()
                MainActor.assumeIsolated { if key.id == 1 { app.toggle() } else { app.escape() } }
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), nil)
        let result = RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x4f53_4459, id: 1),
            GetApplicationEventTarget(), 0, &hotkey)
        if result != noErr { pilot.message = L("快捷键已被占用，请从菜单栏打开。", "Shortcut busy. Use the menu bar icon.") }
    }
}

extension Notification.Name {
    static let focusCommand = Notification.Name("openskydive.focus")
}

@main
struct Entry {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst() == ["--save-kaizo-key"] {
            guard isatty(STDIN_FILENO) == 0, let key = readLine(), !key.trimmed.isEmpty else { exit(2) }
            do {
                let config = Engine()
                try config.save(secret: key)
                guard try KeyStore.read(config.endpoint) == key.trimmed else { exit(1) }
            } catch { exit(1) }
            return
        }
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
