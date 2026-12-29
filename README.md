# 点麦 · DianMai

**用发射器的对频键，在 Mac 上说完、看一眼，再决定发不发。**

![点麦与一代 DJI Mic 发射器](docs/cover.jpg)

Talk into a wireless mic, review the draft in Codex, then tap twice to send. A third tap during the countdown, or the Mandarin command “撤销”, cancels the send and removes the verified insertion. Tested with a first-generation DJI Mic. [English setup](docs/README.en.md)

## 先连起来

需要 Apple 芯片 Mac、macOS 26 或更高版本、微信输入法。代发只对 Mac 版 Codex 里开始时空白、能够核对的多行输入框开放。其他编辑器可以试听写和撤销。

1. 接收器用 USB 数据线连 Mac。一代 DJI Mic 在微信输入法里选 **Wireless Microphone RX**，快捷键设为按住 Fn 说话，打开智能整理。其他麦克风选择相应的 USB 输入。
2. 按下方步骤本机编译。打开点麦，允许辅助功能。要让颗粒随音量变化或听「撤销」，再允许麦克风。部分设备需要输入监控。启用遥控。
3. 点击菜单栏点阵小圆，在那一行试写，不会向外发送。鼠标移到下方可以看谱。右击小圆可直接设置。按 Esc 收起。

## 怎么按

![金色颗粒从笔画里散开，落进新写的字](docs/plume.gif)

*「浓」档的琥珀色颗粒。用应用的绘制代码和合成语音电平演示。*

| 动作 | 结果 |
| --- | --- |
| 短按一次侧面链条键 | 看到收音开始后说话 |
| 说完再短按一次 | 微信输入法整理文字。这一下不算发送 |
| 文字稳定、字尾右侧出现颗粒后，短按两下 | 第一下聚拢，第二下变暖色。默认 2.2 秒散尽后按回车 |
| 暖色散尽前再按第三下 | 停止发送，核对后只删这一轮新增的文字 |
| 听令时单独说「撤销」 | 同样撤销，无需再按。没有语音发送口令 |
| 只确认一下，或不操作 | 不发。等待第二下超时会退回，整轮 45 秒后保留草稿 |

每下都松开。**不用数一秒。** 两次按下之间须有松开，间隔小于 180 毫秒会被当作抖动。等第二下的窗口是 3.2 秒。第二下之后的撤销时间可选 1.6、2.2 或 3 秒。第一代接收器可能漏报快速连按。只认实际收到的按键，别把这项当成撤回已发消息的功能。第三下漏报有发出的风险。

右边还有一小撮细粒时，可以直接说「撤销」。文字稳定后通常听 10 秒，进入发送倒计时会延长听令。听到疑似人声会先暂停发送，没听清也会保留草稿。实时跟随需要输入法在收音期间提供文字位置。右击菜单栏小圆可选随正文、潮汐、鸢尾、琥珀，颗粒有疏、适中、浓三档。

## 你的麦能用吗

| 设备 | 验证情况 |
| --- | --- |
| DJI Mic 一代，USB 接收器 `2CA3:4008` | 一收两发实机验证。两只发射器报同一个键，一轮用一只。短按对频键，别长按，也不用红色录音键 |
| 能同时向 Mac 提供 USB 音频输入和独立 HID 控制信号的其他接收器 | 实验性按键学习。请按机型实测 |
| 只有音频、配对仅发生在设备内部、蓝牙直连、键盘模拟或私有协议 | 当前无法通过这个入口适配 |

右击小圆 → 点设备名 → 选择「学习按键」旁的麦克风。未接入一代时，也可以点「选择麦克风」。短按同一个键三次，每次松开。确认「使用这个按键」，选择对应的微信输入法音频设备，重新启用遥控。若按键会更改静音状态，请先确认收音仍正常。学习超时或取消后仍用上一次的设置。一次只启用一套接收器。

[学习条件与复测方法](docs/devices.md) · [隐私与安全边界](docs/privacy.md)

## 在 Mac 上安装

有可用的 macOS 26 SDK、Swift 编译器和签名工具即可。本项目没有外部 Swift 包。先退出在运行的点麦，然后在终端执行以下命令。

```bash
git clone https://github.com/huxiang1126/DianMai.git
cd DianMai
bash tools/test.sh
bash tools/build.sh --install
open /Applications/点麦.app
```

只运行 `bash tools/build.sh` 时，生成的程序放在 `build/staging/点麦.app`。优先使用本机 Apple Development 签名，没有可用身份就用临时签名。安装会备份已存在的同标识应用到 `build/`。重新编译后若授权失效，请在系统设置中核对点麦的权限。仓库提供可检查的源代码，未发布经 Apple 公证的安装包。

## 测试

- `bash tools/test.sh` 检查全部源文件，回放两只发射器的相对按键时序，测试发送保护、超时、语音匹配和按键学习。
- `bash tools/preview.sh` 离屏渲染颗粒，检查位置、疏密、亮度与倒计时。
- `bash tools/check-thought.sh` 检查收音颗粒的规则：不被光标拖动、不压住已写好的字、轻重分得开、换行时跟着输入框走。输入是系统合成语音的音量数字。
- `bash tools/plume.sh` 用同一份合成输入生成动效样片。需要 FFmpeg。
- `bash tools/test-voice.sh` 用合成的普通话音频检查口令。需要 FFmpeg、脚本列出的系统音色和已安装的简体中文语音模型。

## 来由

灵感来自 [misakagogogo 的演示](https://x.com/misakagogogo/status/2137479005444210735) 和 [dji-vibe-mic](https://github.com/Misakago/dji-vibe-mic)。点麦为独立的 macOS 实现，首个实测设备是一代 DJI Mic。与 DJI、Apple、腾讯及 OpenAI 均无官方隶属关系。
