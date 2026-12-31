<p align="center"><img src="Docs/dotto.png" width="88" alt=""></p>
<h1 align="center">Dotto</h1>
<p align="center">Hold a key and speak. Let go and Dotto types what you said.<br>Your voice stays on your Mac.</p>

<p align="center">
  <strong><a href="https://github.com/rajpandya737/dotto/archive/refs/heads/main.zip">Download Dotto for Mac (ZIP)</a></strong>
  &nbsp; · &nbsp;
  <a href="https://github.com/rajpandya737/dotto/raw/refs/heads/main/Docs/Dotto.mp4">Setup video with sound (24 seconds)</a>
</p>

<p align="center"><a href="https://github.com/rajpandya737/dotto/raw/refs/heads/main/Docs/Dotto.mp4"><img src="Docs/demo.gif" width="640" alt="Dotto pastes a sentence into a message when you release the right Option key. Click for the full setup video."></a></p>

## Install Dotto

You need a Mac with an Apple chip (M1 or newer), macOS 14 or later, and internet access for setup.

1. In **Downloads**, open the **dotto-main** folder. If you see **dotto-main.zip** instead, double-click it first.
2. Double-click **Install.command**. Leave Terminal open while your Mac builds Dotto. When it’s ready, Dotto opens in the menu bar at the top of the screen.
3. Allow **Microphone** so Dotto can hear you and **Accessibility** so it can type for you. If your Mac uses a different name, click Dotto’s menu bar icon to see which setting to open.
4. Wait for the waveform icon. Dotto downloads about 483 MB of speech files once, then works offline.

## Try it in Notes

Click in a note. Hold the **Option ⌥** key to the **right** of the space bar. When the dot turns red, say “Let’s grab coffee by the river tomorrow.” Let go to paste the sentence.

<details>
<summary>Mac asking about Command Line Tools, Keychain, or a blocked installer?</summary>

The installer builds Dotto on your Mac using Apple’s Command Line Tools (Swift 6.2 or newer).

- **Command Line Tools** · Click **Install**. When it finishes, double-click **Install.command** again.
- **Keychain** · Allow **codesign** to use **Dotto Local Signing**, the key the installer creates for Dotto and its updates.
- **Blocked installer** · If you trust this download, follow [Apple’s steps to open a blocked app](https://support.apple.com/en-us/102445).

</details>

<details>
<summary>Nothing appeared when you let go?</summary>

Switched apps or windows? Return to the original text field within a minute. Some apps need that field active before Dotto can paste.

Click **Copy Dictation** on the bubble, then press **Command-V** where you want your words. If the bubble disappears, you can still choose **Copy Dictation** from Dotto’s menu for one minute or until you record again.

Use **Input Device** in the same menu to check your microphone. If Dotto still asks for permission, choose **Permission Help**.

</details>

<details>
<summary>What does Dotto save?</summary>

Dotto keeps no recordings or transcript history. In some apps, Dotto uses the clipboard to paste. Your words may replace what you copied, and clipboard managers may keep a copy.

</details>

[Developer notes](Docs/Engineering.md)
