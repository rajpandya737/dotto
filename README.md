<h1 align="center">
  <img src="Docs/dotto.png" width="80" alt=""><br>
  Dotto
</h1>

<p align="center">
  Offline dictation for Mac. Hold a key to talk. Release to paste.
</p>

<p align="center">
  <img src="Docs/platforms.svg" alt="macOS 14 or later · Apple silicon · Swift 6">
</p>

<p align="center">
  <a href="https://github.com/rajpandya737/dotto/releases/latest"><strong>Download Dotto for Mac</strong></a>
</p>

https://github.com/user-attachments/assets/6260e801-b80e-4a3a-adb2-d0a5d33166f6

Click in a text field, hold <kbd>Right Option</kbd> and speak when the red dot appears. Dotto pastes the transcript into that field when you let go.

Inspired by [Presspeech](https://github.com/rcourtman/presspeech), Dotto uses the same Parakeet TDT v3 model with less memory overhead at startup. [FluidAudio](https://github.com/FluidInference/FluidAudio) runs it locally through Core ML. Dotto saves no recordings or transcript history.

## Install

On an Apple silicon Mac running macOS 14 or later, open the [latest DMG](https://github.com/rajpandya737/dotto/releases/latest) and drag Dotto into Applications. Open Dotto and choose **Download** if prompted. Dotto reuses a verified Parakeet TDT v3 model or downloads about 461 MiB from Hugging Face.

The app is ad hoc signed and hasn't been notarized by Apple. macOS may block it on first launch. Review [Apple's guidance on opening downloaded apps](https://support.apple.com/en-us/102445) or build from source.

<details>
<summary>Build from source with Swift 6</summary>

If you need the Apple command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/rajpandya737/dotto.git && ./dotto/install.sh
open ~/Applications/Dotto.app
```

The [installer](install.sh) sets up the model and puts Dotto in `~/Applications`.

</details>

## First use

1. Click Dotto in the menu bar. Enable **Microphone** to record and **Accessibility** to paste. Modifier keys also need **Input Monitoring**.
2. Under **Input Device**, keep **System Default** to follow macOS or pick a mic just for Dotto. If that mic disconnects, reconnect it or choose another.
3. Use **Change Shortcut** to pick either side of Option, Control, Shift or Command. You can also choose Fn / Globe or F1 through F20.
4. Make sure no other app uses the same keyboard shortcut.

Each transcript replaces the contents of your clipboard. If you switch windows before the paste, press <kbd>⌘</kbd> + <kbd>V</kbd> to paste it yourself.

<details>
<summary>Updates and permissions</summary>

Quit Dotto and replace your copy with the one from the latest DMG. If you built from source, run `git pull && ./install.sh` inside the `dotto` folder instead.

macOS may ask for permissions again after an update. If an enabled permission doesn't work, quit Dotto, remove its entry in the affected **Privacy & Security** pane, add the new Dotto.app and reopen it.

</details>
