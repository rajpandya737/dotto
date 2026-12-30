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

1. Click Dotto in the menu bar. Follow each prompt to allow recording and pasting. Modifier keys also need **Input Monitoring**. When Dotto is ready, the menu shows which key to hold.
2. Under **Input Device**, keep **System Default** to follow macOS or pick a mic just for Dotto. If that mic disconnects, reconnect it or choose another.
3. Use **Change Shortcut** to pick either side of Option, Control, Shift or Command. You can also choose Fn / Globe or F1 through F20.
4. Make sure no other app uses the same keyboard shortcut.

Each transcript replaces the contents of your clipboard. If you switch windows before the paste, press <kbd>⌘</kbd> + <kbd>V</kbd> to paste it yourself.

### If a permission looks enabled but Dotto still asks

An update can leave a switch pointing to an older build. In Dotto’s menu, choose **Already enabled?** → **Show App and Open Settings**. Finder selects the exact copy of Dotto you’re running.

1. In the pane that opens, select Dotto and click **−** to remove the old entry.
2. Click **+** and drag Dotto from Finder into the file picker. You can also press **⇧⌘G** and enter `~/Applications/Dotto.app`.
3. Click **Open** and turn on Dotto. If needed, choose **Already enabled?** → **Reopen Dotto**.

For **Microphone**, use **Check Microphone Access** instead. If Dotto is already on, switch it off and back on, then reopen Dotto.

<details>
<summary>Which setting lets Dotto paste?</summary>

Dotto checks the focused field before sending ⌘V. The name of this permission under **Privacy & Security** depends on macOS.

| macOS | Setting |
| --- | --- |
| 14 through 26 | Accessibility |
| 27.0 through 27.2 | Device Control and Data Access |
| 27.3 and later | System & App Protection Override |

</details>

<details>
<summary>Updating Dotto</summary>

To update, quit Dotto and run these commands inside the `dotto` folder. They also work if you installed from the old `v1.0.0` tag.

```sh
git switch main && git pull --ff-only &&
  ./install.sh && open ~/Applications/Dotto.app
```

The installer warns if the new build doesn’t match the previous app’s signing identity. It never resets privacy settings.

If you already have a code signing certificate, you can use the same identity on every install to help macOS recognize updates. Find the identity with `security find-identity -v -p codesigning` and use its fingerprint in place of `YOUR_IDENTITY`.

```sh
DOTTO_SIGNING_IDENTITY="YOUR_IDENTITY" ./install.sh
```

The first switch from local signing to a certificate may require fresh approval. The installer won’t silently replace a certificate-signed copy with an ad hoc build.

</details>
