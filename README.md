# Dotto

Hold **Right Option** in a text field. Speak when the dot turns red. Release the key to insert the text. A gray dot means the microphone is still starting. AirPods can take longer to connect.

![Dotto starting the mic, recording and transcribing](Docs/indicator.png)

Dotto runs in the menu bar on Apple silicon Macs with macOS 14 or later. The shortcut and input menus are its only settings. Choose System Default to follow macOS at the start of each hold. Selecting a specific microphone affects only Dotto. If that mic disconnects, reconnect it or choose another input.

## Install from source

1. Install Apple's command line tools with Swift 6.2 or later. Open **Install.command** in this folder.
2. If Keychain asks, allow **codesign** to use **Dotto Local Signing**. The installer creates this signing key on your Mac. Keep it for updates.
3. Allow Microphone and Accessibility when macOS asks. macOS 27.0 through 27.2 calls Accessibility **Device Control and Data Access**. On macOS 27.3, look for **System & App Protection Override** and allow the apps where you dictate. The menu shows which access is missing.
4. Wait for the waveform icon. Dotto checks a local copy of Parakeet or downloads about 483 MB of model files on first use. Speech recognition works offline once setup finishes.

The app lives in `~/Applications/Dotto.app`. To update, quit Dotto, get the new source and open **Install.command** again. Updates check the signing requirements before swapping the two bundles. An old ad hoc build may need one new approval. No installer edits system trust settings or resets permissions.

For F1 through F12, your keyboard may require holding Fn to send a function key. Choose a key that macOS and your other apps leave available.

## If something goes wrong

- **The permission switch is on but Dotto still asks.** Quit Dotto. In System Settings, open Privacy & Security, then the pane named in Dotto's menu. If you just changed signing identities, remove only the stale Dotto entry where macOS offers that option. Add the installed copy in your Applications folder, enable it and reopen Dotto. Input Monitoring is unnecessary.
- **No text appeared.** Open the Dotto menu. If it offers **Copy Dictation**, copy the text within one minute, before your next hold. Check the destination before pasting. Dotto will never automatically try the same paste twice.
- **A word was cut off.** Wait for the red dot before speaking. The microphone is off between holds. Dotto keeps a 115 ms tail after release. A single hold has a ten-minute safety limit.
- **Model setup failed.** Check free space and the network, then choose **Retry Model Setup**. Dotto reuses valid files and replaces damaged files only after checking their hashes.

## Privacy and insertion

Audio stays in memory. Dotto does not write recordings, keep a transcript history or send speech to a server. The only network work in the app is fetching missing model files from the pinned Hugging Face repository. Diagnostics contain timing, permission status and completion events.

Dotto checks the original process, window, focused field and available selection range. It refuses secure fields and unverified destinations. In Codex, browsers, terminals and other custom editors, Dotto sends a single Command-V to the original process after rechecking focus. In TextEdit, Notes, Mail and Xcode, it can replace the selection directly. Dotto checks whether the caret advanced by the expected amount. If it cannot confirm the change, the menu offers Copy Dictation. Check the field before using it, since some editors paste correctly without reporting cursor movement.

Direct insertion leaves the clipboard alone. For Command-V, Dotto restores small readable clipboards when no later copy has occurred. If macOS would ask for clipboard access, or the clipboard cannot be saved safely, the dictation replaces the clipboard contents. In that case you can also use Command-V to paste it manually. Clipboard managers may retain it. Dotto never requests permission to read your clipboard.

## Engineering

[Design and verification notes](Docs/Engineering.md) cover the capture pipeline, tests, measurements, signing and public releases.
