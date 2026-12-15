<p align="center"><img src="Resources/Icon.png" width="104" alt="openskydive"></p>
<h1 align="center">openskydive</h1>
<p align="center">用一句话操作 Mac。说出目标，确认动作，随时接管。</p>
<p align="center">A native macOS menu bar assistant powered by GPT through KAIZO.</p>

## 第一次使用

需要 macOS 14 或更新系统、Xcode 16 或更新版本，以及有 GPT 看图权限的 KAIZO API Key。使用 Swift、AppKit 和 SwiftUI，无第三方运行时依赖。

1. 在终端运行下方命令。脚本会构建并打开本地签名的应用。
2. 点悬浮条上的 **KAIZO**，输入自己的 Key。默认模型为 GPT-6.2 Sol。
3. 在系统设置的「隐私与安全性」中为 openskydive 允许「屏幕录制」和「辅助功能」。按 macOS 的提示重新打开应用。
4. 按 **Control + Option + Space** 唤起悬浮条。输入「打开计算器计算 9+8」，核对操作后点「确认」。语音模式也可以说「确认」。

~~~sh
git clone https://github.com/Dylan-Nihilo/openskydive.git
cd openskydive
./script/build_and_run.sh
~~~

| 操作 | 方法 |
| --- | --- |
| 唤起或收起 | 点击菜单栏图标，或按 ⌃⌥Space |
| 语音输入 | 点麦克风，首次使用时允许麦克风和语音识别。可选简体中文或英文 |
| 改变任务 | 正在执行时说出或输入新要求 |
| 停止 | 按 Esc、点击停止或说「停止」 |
| 切换模型 | 点 KAIZO，选择 GPT-6.1 Sol、GPT-6.2 Sol 或 GPT-6.3 Astra |

## 它能看到什么

执行任务期间，ScreenCaptureKit 采集主屏幕并排除助手本身。采集上限为每秒 8 帧、长边 1440 像素。应用保留最新画面，每轮推理按需编码一张 JPEG。动作执行期间仍能接收屏幕变化。模型请求使用 KAIZO 的 Responses 接口，速度取决于网络和推理延迟。

**每次请求都会把主屏幕图像、指令和近期动作摘要发送到 kaizo.top，可能产生费用。** 使用前请移开敏感窗口。应用把 API Key 保存在 macOS 钥匙串中，使用临时网络会话并设置 store 为 false。服务方的数据处理以其条款为准。应用不将截图、语音或任务记录写入文件。

语音转写使用 Apple 本机语音识别，设备需支持对应语言。语音模式在静音 30 秒后关闭。没有可用的本机语音资源时可以直接打字。

## 动作与边界

GPT 根据当前画面规划操作。一次最多确认 4 个连续的打开应用、输入和按键动作。单击、双击和拖动会在屏幕上标明目标。滚动、等待和标注可以直接执行。单个任务最多 12 步。

请在确认前核对目标和即将输入的文字。模型可能误解屏幕内容。停止只能中断后续动作，不能撤销已经执行的操作。不要用于密码输入、付款或不可逆操作。

## Build and run

On macOS 14+ with Xcode 16+, use the commands above. Open **KAIZO** to save a GPT-enabled API key in Keychain. Allow Screen Recording and Accessibility, then relaunch if prompted. Press **Control + Option + Space** to bring up the bar and **Esc** to stop. The microphone is optional.

The app sends a main-display image, your request and recent action summaries to KAIZO on each model turn. Close sensitive windows first. Review proposed actions before confirming them. Usage may be billed by your provider.

~~~sh
swift test
./script/build_and_run.sh --build
~~~

The build produces an ad-hoc signed app in the dist directory. A rebuild may require granting permissions again. The optional --save-kaizo-key argument reads one key from piped standard input and verifies the Keychain entry. Avoid putting secrets in command arguments or shell history.

An independent project, unaffiliated with OpenAI or KAIZO. Licensed under [MIT](LICENSE).
