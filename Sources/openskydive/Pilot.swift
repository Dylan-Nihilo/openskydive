import AppKit
import SwiftUI

@MainActor
final class Pilot: ObservableObject {
    @Published var input = ""
    @Published var message = ""
    @Published var needsModel = false
    @Published var busy = false
    @Published var listening = false
    @Published var review: String?
    @Published var engine = Engine.load()
    @Published var settings = false
    @Published var needsPermission = false

    weak var panel: NSPanel?
    var hide: () -> Void = {}
    var resize: () -> Void = {}
    var activeChanged: (Bool) -> Void = { _ in }
    private let voice = Voice()
    private let marker = Marker()
    private var run: Task<Void, Never>?
    private var approval: CheckedContinuation<Bool, Never>?
    private var observer: Any?
    private var currentGoal = ""
    private var completed: [String] = []
    private var spokenContext = ""

    init() {
        voice.partial = { [weak self] phrase in
            guard let self else { return }
            if self.busy && self.review == nil {
                self.spokenContext = self.currentGoal
                self.cancelRun()
            }
            self.input = phrase
        }
        voice.command = { [weak self] text in
            guard let self else { return }
            if Command.isStop(text) {
                self.stop()
                return
            }
            self.input = ""
            if self.review != nil, ["确认", "执行", "继续", "confirm", "yes"].contains(text.lowercased()) {
                self.approve()
            } else {
                self.submit(text)
            }
        }
        voice.ended = { [weak self] message in
            guard let self else { return }
            self.listening = false
            self.activeChanged(self.busy)
            if !self.busy && !message.isEmpty { self.message = message }
        }
    }

    func toggleVoice() {
        if listening {
            stop()
            return
        }
        message = L("正在开启本机语音…", "Starting on-device speech…")
        input = ""
        needsModel = false
        listening = true
        activeChanged(true)
        Task {
            do {
                try await voice.start(locale: engine.locale)
                if listening { message = L("正在听，说「停止」可结束", "Listening. Say “stop” to finish.") }
            } catch {
                stop()
                show(error)
            }
        }
    }

    private func show(_ failure: Error) {
        message = failure.localizedDescription
    }

    func toggleSettings() {
        stop(silent: true)
        settings.toggle()
        resize()
    }

    func approve() {
        let pending = approval
        review = nil
        approval = nil
        pending?.resume(returning: true)
    }

    private func cancelRun() {
        run?.cancel()
        run = nil
        approval?.resume(returning: false)
        approval = nil
        review = nil
        marker.clear()
        if let observer { NSEvent.removeMonitor(observer) }
        observer = nil
        busy = false
        activeChanged(listening)
    }

    func stop(silent: Bool = false) {
        listening = false
        voice.stop()
        cancelRun()
        spokenContext = ""
        needsPermission = false
        needsModel = false
        message = silent ? "" : L("已停止", "Stopped")
    }

    private func watchInput() {
        observer = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .mouseMoved,
        ]) {
            [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.eventTag else {
                return
            }
            if event.type == .mouseMoved {
                guard self.review == nil, hypot(event.deltaX, event.deltaY) > 6 else { return }
            }
            self.stop()
        }
    }

    func submit(_ raw: String) {
        let command = raw.trimmed
        guard !command.isEmpty else { return }
        if Command.isStop(command) {
            stop()
            return
        }
        let previous = busy ? currentGoal : spokenContext
        let history = previous.isEmpty ? [] : completed
        cancelRun()
        spokenContext = ""
        currentGoal = command
        completed = history
        needsModel = false
        needsPermission = false
        input = ""
        busy = true
        activeChanged(true)
        watchInput()
        message = L("正在处理…", "Working…")
        run = Task {
            defer {
                if !Task.isCancelled {
                    if let observer { NSEvent.removeMonitor(observer) }
                    observer = nil
                    busy = false
                    activeChanged(listening)
                    run = nil
                }
            }
            do {
                let task = previous.isEmpty ? command : "Earlier goal: \(previous)\nLatest user correction: \(command)"
                try await model(task)
            } catch {
                if !Task.isCancelled {
                    if completed == history && input.isEmpty { input = command }
                    show(error)
                }
            }
        }
    }

    private func requireControl() throws {
        guard AXIsProcessTrusted() else {
            needsPermission = true
            throw Desktop.accessError
        }
    }

    private func screen() async throws -> ScreenFeed {
        guard CGPreflightScreenCaptureAccess() else {
            needsPermission = true
            throw CueError(L("请先允许录制屏幕，再重新打开应用。", "Allow Screen Recording, then reopen the app."))
        }
        let feed = ScreenFeed()
        do {
            try await feed.start()
            return feed
        } catch {
            feed.stop()
            throw error
        }
    }

    private func model(_ task: String) async throws {
        guard let key = try KeyStore.read(engine.endpoint) else {
            needsModel = true
            throw CueError(L("请先连接 KAIZO。", "Connect KAIZO first."))
        }
        let client = VisionModel(engine: engine, apiKey: key)
        let feed = try await screen()
        defer { feed.stop() }
        var previous: [Step] = []
        var repeated = 0
        var count = 0
        while count < 12 {
            try Task.checkCancellation()
            var pid = Desktop.frontPID
            let frame = try feed.frame()
            message = "\(engine.model) · " + L("正在看主屏幕…", "Reading main display…")
            let steps = try await client.next(frame: frame, task: task, history: completed)
            try Task.checkCancellation()
            repeated = previous == steps ? repeated + 1 : 0
            guard repeated < 2 else { throw CueError(L("出现重复动作，已停止。", "Repeated action. Stopped.")) }
            previous = steps
            guard count + steps.count <= 12 else { break }
            if steps.count > 1 {
                try requireControl()
                try await requestApproval(steps.map(\.summary).joined(separator: " → "))
            }
            for step in steps {
                let confirm = steps.count == 1 && ![.done, .wait, .point, .scroll].contains(step.action)
                try await apply(step, frame: frame, stream: feed, pid: pid, confirm: confirm)
                if [.done, .point].contains(step.action) { return }
                if step.action == .open {
                    pid = Desktop.frontPID
                    try await Task.sleep(for: .milliseconds(260))
                }
                count += 1
            }
            try await Task.sleep(for: .milliseconds(240))
        }
        throw CueError(L("已到 12 步上限，请检查结果。", "12-step limit. Check the result."))
    }

    private func requestApproval(_ summary: String) async throws {
        try Task.checkCancellation()
        review = summary
        message = L("请确认下一步", "Review next action")
        let approved = await withCheckedContinuation { approval = $0 }
        guard approved else { throw CancellationError() }
    }

    private func apply(_ request: Step, frame: Frame?, stream: ScreenFeed?, pid: pid_t?, confirm: Bool) async throws {
        try Task.checkCancellation()
        let step = try request.validated(width: frame?.image.width ?? 1, height: frame?.image.height ?? 1)
        if ![.done, .point, .wait, .open].contains(step.action) { try requireControl() }
        let points = [(step.x, step.y), (step.toX, step.toY)].compactMap { x, y -> (Int, Int)? in
            guard let x, let y else { return nil }
            return (x, y)
        }
        if let frame, !points.isEmpty, step.action != .scroll {
            let positions = points.map { frame.position($0.0, $0.1) }
            marker.show(positions, timed: step.action == .point)
            if let panel { marker.avoid(panel) }
        }
        if confirm { try await requestApproval(step.summary) }
        try Task.checkCancellation()
        if step.action != .point { marker.clear() }
        if let frame, let stream, ![.done, .wait, .open].contains(step.action) {
            let live = try stream.frame()
            for (x, y) in points where !frame.matches(live, x: x, y: y) { throw Desktop.changed }
        }
        if ![.done, .point, .wait].contains(step.action) {
            panel?.resignKey()
            try await Task.sleep(for: .milliseconds(48))
        }
        try await Desktop.perform(step, in: frame, pid: pid)
        try Task.checkCancellation()
        let summary = step.action == .type ? L("已输入文本", "Entered text") : step.summary
        message = summary
        completed.append(summary)
        if completed.count > 12 { completed.removeFirst() }
    }
}
