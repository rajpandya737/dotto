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
  <a href="#install"><strong>Install from source</strong></a> · <a href="https://github.com/rajpandya737/dotto/releases/tag/v1.0.0">Release notes</a>
</p>

https://github.com/user-attachments/assets/6260e801-b80e-4a3a-adb2-d0a5d33166f6

Click in a text field, hold <kbd>Right Option</kbd> and speak when the red dot appears. Dotto pastes the transcript into that field when you let go.

Inspired by [Presspeech](https://github.com/rcourtman/presspeech), Dotto uses the same Parakeet TDT v3 model with less memory overhead at startup. [FluidAudio](https://github.com/FluidInference/FluidAudio) runs it locally through Core ML. Dotto saves no recordings or transcript history.

## Install

Dotto 1.0.0 is a source-only release for Apple silicon Macs running macOS 14 or later. You'll need Swift 6. If you need the Apple command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/rajpandya737/dotto.git &&
  git -C dotto checkout -q --detach v1.0.0 &&
  ./dotto/install.sh && open ~/Applications/Dotto.app
```

The [installer](install.sh) builds Dotto in `~/Applications`. It verifies the cached Parakeet TDT v3 model or downloads about 461 MiB from Hugging Face. Once installed, Dotto works offline.

## First use

1. Click Dotto in the menu bar. Enable **Microphone** to record and **Accessibility** to paste. Modifier keys also need **Input Monitoring**.
2. Under **Input Device**, keep **System Default** to follow macOS or pick a mic just for Dotto. If that mic disconnects, reconnect it or choose another.
3. Use **Change Shortcut** to pick either side of Option, Control, Shift or Command. You can also choose Fn / Globe or F1 through F20.
4. Make sure no other app uses the same keyboard shortcut.

Each transcript replaces the contents of your clipboard. If you switch windows before the paste, press <kbd>⌘</kbd> + <kbd>V</kbd> to paste it yourself.

<details>
<summary>Updates and permissions</summary>

The install command pins your checkout to `v1.0.0`. To update, quit Dotto and run `git fetch --tags origin` inside the `dotto` folder. Check out the tag from the [latest release](https://github.com/rajpandya737/dotto/releases/latest) and run `./install.sh` again.

macOS may ask for permissions again after an update. If an enabled permission doesn't work, quit Dotto, remove its entry in the affected **Privacy & Security** pane, add `~/Applications/Dotto.app` and reopen it.

</details>
