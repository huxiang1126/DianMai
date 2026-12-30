# DianMai for Mac · 2.8

Dictate with the link button on your wireless mic. Let WeType (微信输入法) clean up the draft, read it in Codex, then decide whether to send.

[中文说明](../README.md) · [Release notes](https://github.com/huxiang1126/DianMai/releases/tag/v2.8)

## Menu bar settings

Click or right-click the dotted circle while idle. Settings now open under the menu bar. Only **··· → 试写** (practice) opens full screen.

<img src="menu.png" width="342" alt="DianMai menu preview with amber particles, high density and a 2.2-second delay">

- Open a control under the sample sentence. Hover to preview a color, density or delay, then click to save. Choose 1.6, 2.2 (default) or 3 seconds.
- Click **让声音像丝带** to preview the countdown. Click again to stop. The preview uses synthetic levels, leaves the microphone off and sends nothing.
- Click the device name to switch microphones. **···** contains voice undo, particle motion, sounds, practice, pause and quit.
- Press Escape, click outside or click the dotted circle again to close settings before dictating. Clicking the circle during an external dictation, review or countdown leaves that session alone.

## Install or upgrade

This source release requires an Apple silicon Mac, macOS 26 or later, WeType, Swift, the macOS 26 SDK and signing tools. There are no third-party Swift packages.

**New install.** Clone the repository or extract the [2.8 source ZIP](https://github.com/huxiang1126/DianMai/archive/refs/tags/v2.8.zip) and open the folder containing `tools` in Terminal. Skip the clone step if using the ZIP.

```bash
git clone https://github.com/huxiang1126/DianMai.git
cd DianMai
```

**Upgrading from 2.7.** Right-click the dotted circle and choose **退出点麦** to quit. In 2.8, Quit is under **···**. Pausing leaves the app running. Run `git pull --ff-only` on `main` in the existing checkout, or switch to the newly extracted ZIP folder.

**Build and open** for either path.

```bash
bash tools/test.sh &&
  bash tools/check-menu.sh &&
  bash tools/build.sh --install &&
  open /Applications/点麦.app
```

The installer backs up an existing copy with the same bundle ID under `build/`. It signs locally with an Apple Development identity if available, otherwise with an ad hoc signature. Recheck permissions in System Settings if needed after rebuilding.

## Try it without sending

1. Connect the receiver via USB. In WeType, select **Wireless Microphone RX** for the first-generation DJI Mic, enable smart cleanup and set dictation to hold Fn.
2. Click the dotted circle. Follow the upper-left prompts for **允许辅助功能** (Accessibility) and, if shown, **允许读取对频键** (Input Monitoring). Click **启用遥控** to enable the remote.
3. Under **···**, allow microphone access for **语音撤销** (voice undo) or **颗粒动态** (reactive particles). Voice undo also requires the Simplified Chinese speech model on your Mac. If you see **本地模型不可用**, install the model and reopen DianMai. Button undo still works.
4. Choose **··· → 试写**. Tap the side link button, speak, then tap once to stop. When the text settles, tap twice to simulate a send. Practice uses your mic but never submits a message. Press Escape or click the circle to leave.

## Dictate in Codex

![Amber particles leaving the last few strokes and settling into new characters](plume.gif)

*The app renderer using the high-density setting and synthetic voice levels.*

Focus an **empty multiline composer in Codex for Mac**. Use short taps on the transmitter’s link button, releasing each time. Leave the red record button alone.

| Action | Result |
| --- | --- |
| Tap once | Start dictation. Speak when WeType starts listening. |
| Tap again | Stop and let WeType finish editing. This tap does not count toward sending. |
| Tap twice after the text settles | The particles gather, turn warm, then fade. DianMai presses Return after a final check. |
| Tap a third time before the warm particles disappear | Stop the send and remove only the verified insertion. |
| Say “撤销” by itself while listening is active | Undo without a button press. There is no spoken send command. |
| Do nothing or confirm just once | Keep the draft. Review expires 45 seconds after the text settles. |

Make the second tap within 3.2 seconds of the first. Gaps shorter than 180 ms are filtered out. The first-generation receiver can miss rapid taps, including the third tap. **You cannot recall a sent message.**

A few particles to the right of the text indicate voice undo is listening, normally for 10 seconds after the draft settles. A countdown extends this window. Only while listening can speech pause a send. An unclear command leaves the draft in place.

DianMai checks the focused field and the inserted text again before acting. Other editors and composers with an existing draft never get a simulated Return or a warm countdown. If the insertion can be verified, you can still tap three times within the same timing limits or use voice undo.

## Devices and privacy

Hardware tested with one first-generation DJI Mic USB receiver and two transmitters. Both send the same button code, so use one at a time. Other models are experimental. A physical link button alone does not establish compatibility.

For a USB mic with a separate HID control interface, click the device name or **选择麦克风**, select **学习按键** for that device, tap the same button three times and wait briefly. Click **使用这个按键**, select the matching input in WeType and re-enable the remote.

WeType handles transcription under its own settings. DianMai processes voice undo locally and saves no audio or dictated text. [Device details (中文)](devices.md) · [Privacy (中文)](privacy.md)
