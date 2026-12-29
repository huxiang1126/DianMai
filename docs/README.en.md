# DianMai for Mac

Use a wireless microphone as a dictation remote for WeType (微信输入法). Tested on an Apple silicon Mac with macOS 26, a first-generation DJI Mic USB receiver and two transmitters. The two transmitters send the same button code.

## Build and connect

With the macOS 26 SDK and Swift installed, run `bash tools/test.sh` and then `bash tools/build.sh --install` in the repository. Open 点麦 from Applications. The build uses your local Apple Development identity if available, otherwise an ad hoc signature. This is a source release.

Connect the receiver via USB. Select Wireless Microphone RX in WeType, enable its smart cleanup feature, and configure hold-Fn dictation. Allow Accessibility and enable the remote. Microphone access is used for reactive particles and a local Mandarin undo command. Some configurations also require Input Monitoring.

## Controls

![Amber particles leaving the last few strokes and settling into new characters](plume.gif)

*The app renderer using the high-density setting and synthetic voice levels.*

Click the dotted circle in the menu bar for a sandbox. Right-click to change timing, particle density, color or microphone. To send for real, focus an empty multiline composer in Codex for Mac.

- Tap the link button once to start, speak, then tap once to stop.
- Wait for the text to settle. Press twice, releasing each time. The second press starts a 2.2-second countdown by default. The two presses must be less than 3.2 seconds apart. Very rapid taps can be lost by the receiver.
- Tap a third time before the warm particles disappear to stop the send and delete the verified insertion. You can also say “撤销” on its own while listening is active, usually for 10 seconds after the draft settles. Requires the installed Simplified Chinese speech model. There is no spoken send command.
- Doing nothing leaves the draft intact unless the second press has started a countdown. An already sent message cannot be recalled.

Other USB microphones can try **学习按键** in the device picker. This requires a matching USB microphone and a separate HID collection with repeatable press and release reports. Tap the same button three times, select **使用这个按键**, then enable the remote again. No other model has been verified on physical hardware.

WeType handles transcription under its own settings. DianMai keeps its voice command processing on the Mac and stores no recordings or dictated text. The in-app practice area never submits a message.
