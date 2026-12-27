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

https://github.com/user-attachments/assets/6260e801-b80e-4a3a-adb2-d0a5d33166f6

Click in a text field, hold <kbd>Right Option</kbd> and speak when the red dot appears. Dotto pastes the transcript into that field when you let go.

Inspired by [Presspeech](https://github.com/rcourtman/presspeech), Dotto uses the same Parakeet TDT v3 model with less memory overhead at startup. [FluidAudio](https://github.com/FluidInference/FluidAudio) runs it locally through Core ML. Dotto saves no recordings or transcript history.

<details>
<summary>How much less overhead?</summary>

On an 8 GB M3 Mac, the median peak memory footprint across three fresh runs was **60.7 MiB for Dotto** and **503.5 MiB for Presspeech Local**. Most of the difference came from verifying the model files. In a separate test of 100 short dictations after warmup, median footprints were much closer at 24.9 and 27.1 MiB.

These measurements cover the recognizers alone. Both used FluidAudio 0.18.5 and the same model files. Dotto maps those files, so its peak resident size was higher. The footprint difference doesn't translate directly into free RAM.

</details>

## Install

Use an Apple silicon Mac with macOS 14 or later and Swift 6. If you need the command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/rajpandya737/dotto.git && ./dotto/install.sh
open ~/Applications/Dotto.app
```

The [installer](install.sh) verifies the cached model or downloads about 461 MiB from Hugging Face. Once installed, Dotto works offline.

## First use

1. Click Dotto in the menu bar. Enable **Microphone** to record and **Accessibility** to paste. Modifier keys also need **Input Monitoring**.
2. Use **Change Shortcut** to pick either side of Option, Control, Shift or Command. You can also choose Fn / Globe or F1 through F20.
3. If you use Presspeech too, assign different keys so the apps don't both record and paste.

Each transcript replaces the contents of your clipboard. If you switch windows before the paste, press <kbd>⌘</kbd> + <kbd>V</kbd> to paste it yourself.

<details>
<summary>Updates and permissions</summary>

Quit Dotto and run `git pull && ./install.sh` inside the `dotto` folder. Reopen the app from `~/Applications`.

macOS may ask for permissions again after a local rebuild. If an enabled permission doesn't work, quit Dotto, remove its entry in the affected **Privacy & Security** pane, add `~/Applications/Dotto.app` again and reopen it.

</details>
