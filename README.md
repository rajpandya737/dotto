# Dotto

Dotto is a menu bar dictation app for Apple silicon Macs. Hold **Right Option** and speak when the red dot appears. The bars in the floating bubble react to your voice. Release the key to paste into the original text field.

<img src="Docs/recording.gif" width="224" alt="The recording bubble responds to speech, then shows Transcribing.">

Dotto runs Parakeet TDT v3 locally through FluidAudio and Core ML. It saves no audio or transcript history.

## Install

Use macOS 14 or later with Swift 6. If you need the Apple command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/rajpandya737/dotto.git
cd dotto
./install.sh
open ~/Applications/Dotto.app
```

The installer verifies your existing FluidAudio model or downloads about 461 MiB from Hugging Face if it's missing. Dictation works offline. To update, quit Dotto, run `git pull`, then rerun `./install.sh`.

## First use

Quit Presspeech if it's running. Open Dotto's menu bar icon and grant **Microphone**, **Input Monitoring**, and **Accessibility** when prompted. Reopen Dotto if macOS asks.

Each transcript replaces the clipboard. If you switch windows before Dotto finishes, press **Command-V** to paste it yourself.

If a permission looks enabled after an update but Dotto still asks for it, macOS may remember the previous build. Quit Dotto, select its entry in the affected **Privacy & Security** pane, click **−**, then add `~/Applications/Dotto.app` with **+** and reopen it.
