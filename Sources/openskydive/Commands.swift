import CoreGraphics
import Foundation

let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
func L(_ zh: String, _ en: String) -> String { chinese ? zh : en }

struct CueError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum Command {
    static let keys: [String: UInt16] = [
        "return": 36, "tab": 48, "space": 49, "escape": 53, "left": 123,
        "right": 124, "down": 125, "up": 126, "backspace": 51,
        "copy": 8, "paste": 9, "selectAll": 0, "undo": 6, "find": 3,
    ]
    static let modifiers = ["copy", "paste", "selectAll", "undo", "find"]
    static let stopWords = ["停", "停下", "停止", "取消", "等一下", "停一下", "stop", "cancel", "pause"]
    static func isStop(_ text: String) -> Bool { stopWords.contains(text.trimmed.lowercased()) }
}

struct Step: Codable, Equatable {
    enum Kind: String, Codable {
        case point, click, doubleClick, drag, scroll, type, key, wait, done, open
    }
    var action: Kind
    var x: Int?
    var y: Int?
    var toX: Int?
    var toY: Int?
    var text: String?
    var amount: Int?

    func validated(width: Int, height: Int) throws -> Self {
        let error = CueError(L("动作参数无效，已停止。", "Invalid action. Stopped."))
        func valid(_ x: Int?, _ y: Int?) -> Bool {
            guard let x, let y else { return false }
            return (0..<width).contains(x) && (0..<height).contains(y)
        }
        switch action {
        case .point, .click, .doubleClick, .drag, .scroll:
            guard valid(x, y) else { throw error }
            if action == .drag && !valid(toX, toY) { throw error }
            if action == .scroll {
                guard let amount, (-900...900).contains(amount), amount != 0 else { throw error }
            }
        case .type:
            guard let text, !text.trimmed.isEmpty, text.utf16.count <= 1500,
                text.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw error }
        case .key:
            guard let text, Command.keys[text] != nil else { throw error }
        case .open:
            guard let text, !text.trimmed.isEmpty, text.count <= 64,
                !text.contains("/"), !text.contains(":")
            else { throw error }
        case .wait, .done: break
        }
        guard (text?.count ?? 0) <= 1500 else { throw error }
        return self
    }

    var summary: String {
        switch action {
        case .click: return L("单击标记位置", "Click the marker")
        case .doubleClick: return L("双击标记位置", "Double-click the marker")
        case .point: return text ?? L("已标出位置", "Marked on screen")
        case .drag: return L("从起点拖到终点", "Drag between markers")
        case .scroll: return (amount ?? 0) > 0 ? L("向下滚动", "Scroll down") : L("向上滚动", "Scroll up")
        case .type: return L("输入「", "Type “") + (text ?? "") + L("」", "”")
        case .key: return L("按键 ", "Press ") + (text ?? "")
        case .open: return L("打开 ", "Open ") + (text ?? "")
        case .wait: return L("等待画面更新", "Waiting for screen")
        case .done: return text ?? L("已完成", "Done")
        }
    }
}
