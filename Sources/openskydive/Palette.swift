import ApplicationServices
import SwiftUI

private let ink = Color.white
private let muted = Color.white.opacity(0.72)
private let wash = Color.white.opacity(0.08)

private struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let panel = NSVisualEffectView()
        panel.material = .hudWindow
        panel.blendingMode = .behindWindow
        panel.state = .active
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct SymbolButton: View {
    let icon: String
    let label: String
    var solid = false
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .foregroundStyle(solid ? .black : .white)
                .frame(width: 31, height: 31)
                .background(solid ? ink : (hovered ? wash : .clear), in: Circle())
                .contentShape(Circle())
        }
        .onHover { hovered = $0 }.help(label).accessibilityLabel(label)
    }
}

struct Palette: View {
    @ObservedObject var pilot: Pilot
    @FocusState private var focused: Bool
    private var hasInput: Bool { !pilot.input.trimmed.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if pilot.settings {
                HStack {
                    Button(action: pilot.toggleSettings) {
                        Label("openskydive", systemImage: "chevron.left").font(.system(size: 15, weight: .semibold))
                    }
                    Spacer()
                    SymbolButton(icon: "xmark", label: L("关闭设置", "Close settings"), action: pilot.toggleSettings)
                }
                Preferences(pilot: pilot)
            } else {
                commands
            }
        }
        .padding(pilot.settings ? 20 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(ink).buttonStyle(.plain).tint(ink)
        .background { Backdrop().overlay(.black.opacity(0.34)) }
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).strokeBorder(.white.opacity(0.16)))
        .preferredColorScheme(.dark)
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusCommand)) { _ in focused = true }
        .onChange(of: pilot.settings) { _, value in if !value { focused = true } }
        .onChange(of: pilot.review) { _, _ in pilot.resize() }
        .onChange(of: pilot.message.isEmpty) { _, _ in pilot.resize() }
    }

    @ViewBuilder private var commands: some View {
        HStack(spacing: 9) {
            Button(action: pilot.toggleSettings) {
                Image(nsImage: App.mark()).renderingMode(.template).resizable()
                    .frame(width: 24, height: 24).padding(3).contentShape(Circle())
            }.accessibilityLabel(L("设置", "Settings")).help(
                "openskydive · \(pilot.engine.model) · " + L("设置", "Settings"))
            TextField(
                "", text: $pilot.input,
                prompt: Text(
                    pilot.listening
                        ? L("正在听…", "Listening…")
                        : (pilot.busy ? L("更改指令…", "Change direction…") : L("想做什么？", "What’s next?"))
                ).foregroundColor(.white.opacity(0.64))
            )
            .font(.system(size: 16, weight: .regular)).textFieldStyle(.plain).focused($focused)
            .accessibilityLabel(L("指令", "Command"))
            .onSubmit { pilot.submit(pilot.input) }
            if !hasInput && !pilot.listening && !pilot.busy {
                Button(action: pilot.toggleSettings) {
                    HStack(spacing: 3) {
                        Text("KAIZO")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium))
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                }.help(L("模型与设置", "Models and settings"))
            }
            if !hasInput || pilot.listening {
                SymbolButton(
                    icon: pilot.listening ? "waveform" : "mic",
                    label: pilot.listening ? L("结束语音", "End voice") : L("语音指令", "Voice control"),
                    solid: pilot.listening, action: pilot.toggleVoice)
            }
            if pilot.busy && !hasInput {
                SymbolButton(icon: "stop.fill", label: L("停止", "Stop"), solid: true) { pilot.stop() }
            } else if hasInput && !pilot.listening {
                SymbolButton(icon: "arrow.up", label: L("执行", "Run"), solid: true) { pilot.submit(pilot.input) }
            }
        }.frame(height: 50).padding(.leading, 11).padding(.trailing, 10)
        if let review = pilot.review {
            HStack(spacing: 10) {
                ScrollView {
                    Text(review).font(.system(size: 14, weight: .medium)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 50)
                Button(L("确认", "Confirm"), action: pilot.approve)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 17).frame(height: 31).background(ink, in: Capsule())
            }.padding(10).background(wash, in: RoundedRectangle(cornerRadius: 15)).padding(.horizontal, 10)
        } else if !pilot.message.isEmpty {
            HStack(spacing: 7) {
                if pilot.busy { ProgressView().controlSize(.mini) }
                Text(pilot.message).lineLimit(2).textSelection(.enabled).help(pilot.message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if pilot.needsModel {
                    Button(L("连接 KAIZO", "Connect KAIZO"), action: pilot.toggleSettings)
                        .fontWeight(.semibold).foregroundStyle(.white)
                        .padding(.vertical, 5).padding(.horizontal, 10).background(.white.opacity(0.13), in: Capsule())
                } else if pilot.needsPermission {
                    Button(L("权限设置", "Permissions"), action: pilot.toggleSettings).underline()
                } else if !pilot.busy {
                    SymbolButton(icon: "xmark", label: L("收起", "Dismiss")) { pilot.stop(silent: true) }
                }
            }.foregroundStyle(muted).font(.system(size: 12)).padding(.leading, 19).padding(.trailing, 11).frame(
                height: 32)
        }
    }
}
private struct Preferences: View {
    @ObservedObject var pilot: Pilot
    @State private var draft = Engine()
    @State private var secret = ""
    @State private var note = ""
    @State private var screen = false
    @State private var access = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(L("KAIZO 模型", "KAIZO model"))
                Spacer()
                Picker("GPT", selection: $draft.model) {
                    ForEach(Engine.models, id: \.self) { model in Text(model).tag(model) }
                }.labelsHidden().accessibilityLabel("GPT").frame(width: 180)
            }
            HStack {
                Text("API Key").frame(width: 64, alignment: .leading)
                SecureField(L("存入钥匙串，留空沿用原密钥", "Keychain · leave blank to keep stored key"), text: $secret)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("KAIZO API Key")
                Button(L("移除", "Remove")) {
                    do {
                        try KeyStore.remove(draft.endpoint)
                        secret = ""
                        note = L("已移除密钥", "Key removed")
                    } catch { note = error.localizedDescription }
                }
            }
            Text(
                L(
                    "执行时会将主屏幕画面、指令和步骤发送给 kaizo.top，按所选 GPT 模型计费。",
                    "Tasks send your main display, instructions and actions to kaizo.top. GPT usage charges apply.")
            )
            .font(.system(size: 12)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Text(L("本机语音", "On-device speech"))
                Spacer()
                Picker("", selection: $draft.locale) {
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en-US")
                }.labelsHidden().frame(width: 124)
            }
            HStack(spacing: 16) {
                Text(L("系统权限", "Permissions"))
                Spacer()
                permission(L("屏幕录制", "Screen Recording"), allowed: screen) {
                    CGRequestScreenCaptureAccess()
                    openPrivacy("ScreenCapture")
                }
                permission(L("辅助功能", "Accessibility"), allowed: access) {
                    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                    _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
                    openPrivacy("Accessibility")
                }
            }
            Divider()
            HStack(spacing: 14) {
                Button(L("退出应用", "Quit app")) { NSApp.terminate(nil) }.foregroundStyle(muted)
                Spacer()
                Text(note).font(.system(size: 12)).lineLimit(2)
                Button(L("保存", "Save")) {
                    do {
                        try draft.save(secret: secret)
                        pilot.engine = draft
                        pilot.toggleSettings()
                    } catch { note = error.localizedDescription }
                }.foregroundStyle(.black).fontWeight(.medium)
                    .frame(width: 80, height: 32).background(ink, in: Capsule())
            }
        }
        .font(.system(size: 13)).padding(.top, 17)
        .onAppear {
            draft = pilot.engine
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private func refresh() {
        screen = CGPreflightScreenCaptureAccess()
        access = AXIsProcessTrusted()
    }

    private func permission(_ text: String, allowed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: allowed ? "checkmark.circle.fill" : "arrow.up.right.circle")
        }.disabled(allowed)
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
