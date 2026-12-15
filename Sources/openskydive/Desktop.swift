import AppKit
import ApplicationServices

@MainActor
enum Desktop {
    static let eventTag: Int64 = 0x4F53_4459
    static let changed = CueError(L("窗口或目标已变动，已停止。", "Target changed. Stopped."))
    static var frontPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    static let accessError = CueError(
        L(
            "请在「系统设置 → 隐私与安全性 → 辅助功能」允许控制。",
            "Allow control in System Settings → Privacy & Security → Accessibility."))

    static func application(_ name: String) -> URL? {
        guard !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else { return nil }
        let aliases = [
            "访达": "Finder", "计算器": "Calculator", "计算器.app": "Calculator",
            "文本编辑": "TextEdit", "备忘录": "Notes", "日历": "Calendar", "邮件": "Mail",
            "预览": "Preview", "音乐": "Music", "地图": "Maps", "系统设置": "System Settings",
            "浏览器": "Safari", "谷歌浏览器": "Google Chrome", "微信": "WeChat",
        ]
        let target = aliases[name] ?? name
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0.localizedName?.caseInsensitiveCompare(target) == .orderedSame
        }) {
            return app.bundleURL
        }
        for folder in [
            "/System/Applications", "/Applications", "/System/Applications/Utilities",
            "/System/Library/CoreServices", NSHomeDirectory() + "/Applications",
        ] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(target).appendingPathExtension("app")
            if FileManager.default.fileExists(atPath: url.path), Bundle(url: url)?.executableURL != nil { return url }
        }
        return nil
    }

    private static func hasVisibleWindow(_ pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        guard let windows = list as? [[String: Any]] else { return false }
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                window[kCGWindowLayer as String] as? Int == 0,
                let info = window[kCGWindowBounds as String] as? [String: CGFloat],
                let rect = CGRect(dictionaryRepresentation: info as CFDictionary)
            else { return false }
            return CGDisplayBounds(CGMainDisplayID()).contains(CGPoint(x: rect.midX, y: rect.midY))
        }
    }

    static func launch(_ name: String) async throws {
        guard let url = application(name) else {
            throw CueError(L("没找到应用「\(name)」", "Could not find “\(name)”"))
        }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        for _ in 0..<30 {
            try Task.checkCancellation()
            if app.isActive && hasVisibleWindow(app.processIdentifier) { return }
            try await Task.sleep(for: .milliseconds(70))
        }
        throw changed
    }

    private static func post(_ event: CGEvent?) throws {
        guard let event else { throw CueError(L("不能创建输入事件", "Could not create input event")) }
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        event.post(tap: .cghidEventTap)
    }

    private static func mouse(_ type: CGEventType, at p: CGPoint, count: Int64 = 1) throws {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        event?.setIntegerValueField(.mouseEventClickState, value: count)
        try post(event)
    }

    static func verify(_ pid: pid_t?) throws {
        try Task.checkCancellation()
        guard let pid, pid != getpid(), frontPID == pid else { throw changed }
        guard AXIsProcessTrusted() else { throw accessError }
    }

    static func perform(_ step: Step, in frame: Frame?, pid: pid_t?) async throws {
        try Task.checkCancellation()
        if step.action == .open {
            try await launch(step.text ?? "")
            return
        }
        if step.action == .wait {
            try await Task.sleep(for: .milliseconds(450))
            return
        }
        if [.point, .done].contains(step.action) { return }
        try verify(pid)
        if [.key, .type].contains(step.action) {
            guard let pid, hasVisibleWindow(pid) else { throw changed }
        }
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let p = frame?.position(step.x ?? 0, step.y ?? 0) ?? pointer
        switch step.action {
        case .click, .doubleClick:
            try mouse(.mouseMoved, at: p)
            for n: Int64 in 1...(step.action == .click ? 1 : 2) {
                try mouse(.leftMouseDown, at: p, count: n)
                try mouse(.leftMouseUp, at: p, count: n)
            }
        case .drag:
            guard let frame, let x = step.toX, let y = step.toY else { throw changed }
            let end = frame.position(x, y)
            try mouse(.mouseMoved, at: p)
            try mouse(.leftMouseDown, at: p)
            var last = p
            defer { try? mouse(.leftMouseUp, at: last) }
            for index in 1...18 {
                try await Task.sleep(for: .milliseconds(12))
                let d = CGFloat(index) / 18
                last = CGPoint(x: p.x + (end.x - p.x) * d, y: p.y + (end.y - p.y) * d)
                try mouse(.leftMouseDragged, at: last)
            }
        case .scroll:
            guard let amount = step.amount else { throw changed }
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: -Int32(amount), wheel2: 0, wheel3: 0)
            event?.location = p
            try post(event)
        case .key:
            guard let name = step.text, let code = Command.keys[name] else { throw changed }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                if Command.modifiers.contains(name) { event?.flags = .maskCommand }
                try post(event)
            }
        case .type:
            // Keypad events work in numeric controls that ignore Unicode text insertion.
            let keypad: [Character: UInt16] = [
                "0": 82, "1": 83, "2": 84, "3": 85, "4": 86, "5": 87, "6": 88, "7": 89, "8": 91, "9": 92,
                ".": 65, "*": 67, "+": 69, "/": 75, "-": 78, "=": 81,
            ]
            if let text = step.text, text.count <= 48, text.allSatisfy({ keypad[$0] != nil }) {
                for character in text {
                    try verify(pid)
                    guard let code = keypad[character] else { throw changed }
                    for down in [true, false] {
                        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                        event?.flags = .maskNumericPad
                        try post(event)
                    }
                    try await Task.sleep(for: .milliseconds(24))
                }
                return
            }
            var buffer: [UInt16] = []
            func send() throws {
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                    event?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer)
                    try post(event)
                }
                buffer.removeAll(keepingCapacity: true)
            }
            for scalar in (step.text ?? "").unicodeScalars {
                if buffer.count + scalar.utf16.count > 20 {
                    try send()
                    try await Task.sleep(for: .milliseconds(8))
                    try verify(pid)
                }
                buffer.append(contentsOf: scalar.utf16)
            }
            if !buffer.isEmpty { try send() }
        default: break
        }
    }
}
