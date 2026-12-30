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
  <a href="#install"><strong>Install from source</strong></a>
</p>

https://github.com/user-attachments/assets/6260e801-b80e-4a3a-adb2-d0a5d33166f6

Click in a text field, hold <kbd>Right Option</kbd> and speak when the red dot appears. Dotto pastes the transcript into that field when you let go.

Inspired by [Presspeech](https://github.com/rcourtman/presspeech), Dotto uses the same Parakeet TDT v3 model with less memory overhead at startup. [FluidAudio](https://github.com/FluidInference/FluidAudio) runs it locally through Core ML. Dotto saves no recordings or transcript history.

## Install

**Dotto is still in development.** There's no stable release yet. The command below builds the latest code on `main`.

You'll need an Apple silicon Mac running macOS 14 or later and Swift 6. To install the Apple command line tools, run `xcode-select --install`.

```sh
git clone https://github.com/rajpandya737/dotto.git &&
  ./dotto/install.sh && open ~/Applications/Dotto.app
```

The [installer](install.sh) builds Dotto in `~/Applications`. It verifies the cached Parakeet TDT v3 model or downloads about 461 MiB from Hugging Face. Once installed, Dotto works offline.

## First use

1. Click Dotto in the menu bar. Allow **Microphone** for recording, **Input Monitoring** for modifier keys, and the permission Dotto opens for pasting.
2. Under **Input Device**, keep **System Default** to follow macOS or pick a mic just for Dotto. If that mic disconnects, reconnect it or choose another.
3. Use **Change Shortcut** to pick either side of Option, Control, Shift or Command. You can also choose Fn / Globe or F1 through F20.
4. Make sure no other app uses the same keyboard shortcut.

The permission for pasting is under **Privacy & Security**. Look for **Accessibility** through macOS 26, **Device Control and Data Access** on macOS 27.0–27.2, or **System & App Protection Override** on macOS 27.3 and later. Dotto uses this access to check the focused field and send ⌘V.

Each transcript replaces the contents of your clipboard. If you switch windows before the paste, press <kbd>⌘</kbd> + <kbd>V</kbd> to paste it yourself.

<details>
<summary>Updates and permissions</summary>

To update, quit Dotto and run these commands inside the `dotto` folder. They also work if you installed from the old `v1.0.0` tag.

```sh
git switch main && git pull --ff-only &&
  ./install.sh && open ~/Applications/Dotto.app
```

macOS may ask for permissions again after an update. If an enabled permission doesn't work, quit Dotto, remove its entry in the affected **Privacy & Security** pane, add `~/Applications/Dotto.app` and reopen it.

</details>
