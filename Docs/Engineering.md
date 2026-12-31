# Building and testing Dotto

## Runtime

One AppKit process owns an LSUIElement status item and a nonactivating panel. The controller runs on the main actor. Its current hold owns a capture, a destination task and the work that runs on release. No hold means idle. Recording, transcribing and pasting each have a single entry point. Cancellation clears the current hold. All asynchronous returns check object identity before affecting a later hold. A second press while transcribing is ignored.

The modifier listener uses a pass-through [session event tap](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate(tap:place:options:eventsofinterest:callback:userinfo:)) for flags changes. Device-specific flags distinguish left and right. Two snapshots of the [key-down counter](https://developer.apple.com/documentation/coregraphics/cgeventsource/counterforeventtype(_:eventtype:)) reject ordinary chords without capturing their characters. A selected function key instead uses RegisterEventHotKey for press and release. macOS 27.0 on the test machine stripped key-down and key-up bits from the tap even after Accessibility approval. Checking tap creation alone would have missed this.

Each hold resolves the microphone on the capture queue. An explicit selection never falls back to a different input. Both capture paths deliver mono Float32 PCM at 16 kHz. A timer checks for progress twice a second during recording.

When the selected microphone and the system input are both `BuiltInMicrophoneDevice` and the default output is `BuiltInSpeakerDevice`, Dotto uses Apple's voice processing to reduce speaker bleed. An AVAudioEngine prepares in the background after permissions are granted. Its input feeds only an AVAudioSinkNode. The silent output mixer uses the same sample rate and channel count. Automatic gain control is off and ducking is set to minimum.

Each hold gets its own bounded buffer. On release or cancellation, [pause()](https://developer.apple.com/documentation/avfaudio/avaudioengine/pause()) stops hardware I/O and keeps the graph ready. Dotto resets the graph and detaches the buffer before reuse. Each default-device change invalidates the graph and any active processed hold, even if the same pair returns quickly. Sleep also invalidates the engine. A stopped engine can retry once before the first audio arrives.

For other devices, during preparation, or if the engine fails to start, AVCaptureDeviceInput binds directly to the selected microphone. The serial delegate checks the format and appends samples. A stopped session can restart once before the first sample. Brief [configuration notifications](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/avaudioengineconfigurationchange) alone don't end the hold. Sustained stalls and disconnects do.

The panel draws recent meter values at 30 Hz while active. Reduce Motion slows the meter and uses a static processing state. Hiding the panel invalidates its timer. The listening app neither opens a microphone nor runs an animation while idle.

### Switching apps and windows

Dotto captures the focused field when you press the shortcut. Some editors, including Codex, expose a group before they report a text selection. If the first lookup fails, Dotto checks again during the first second of recording. Any input, app switch or shortcut release stops those checks.

A click while recording triggers a second check at release. Dotto can still paste if it verifies the same field, selection and character count. Switching apps before release or moving the cursor leaves the text for manual copy. If Dotto cannot safely send a paste, the bubble offers **Copy Dictation** for eight seconds. The same action stays in the menu for a minute or until the next recording.

After release, switching windows keeps the original destination. In TextEdit, Notes, Mail and Xcode, Dotto can edit a background field directly if it still belongs to the same window and its selection, character count and document identifier all match. It never brings the window forward.

If the document identifier is missing or the editor needs Command-V, Dotto waits up to 60 seconds for the original field and selection to regain focus. It listens for activation and window or field changes in the original app. If the app doesn't support those notifications, Dotto checks for focus twice a second during the wait. Moving the cursor in that field prevents the paste. Copying the dictation, starting a new hold or putting the Mac to sleep cancels the wait. Once Dotto sends a paste or makes an unconfirmed edit, it never repeats it automatically.

### Slow pastes

After sending Command-V, Dotto checks the original field for about two seconds. It looks for the expected cursor position and, when available, the change in character count after replacing a selection. It never reads the text of the field.

Dotto supplies the text when macOS requests it. A clipboard manager can also request text, so Dotto requires both a read and the expected edit before restoring the previous clipboard. It checks clipboard ownership again before restoring anything.

If the first paste is still unread, a second dictation goes to **Copy Dictation** for manual recovery. An unconfirmed paste can still read the original dictation for up to one minute. Dotto then clears its temporary item if it still owns the clipboard. An explicit copy remains yours.

## Model and software pins

- Swift 6 language mode with SwiftPM 6.2 or later. [FluidAudio 0.18.5](https://github.com/FluidInference/FluidAudio/tree/84f3724aa6fd7b53cb90360270acdf0276665fb4) has no enabled optional traits. SwiftPM may still fetch its manifest's binary artifact during resolution.
- [Parakeet TDT 0.6B v3 Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/tree/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe) uses the standard int8 encoder, preprocessor, decoder, v3 joint and vocabulary. The manifest pins all 21 files. Dotto checks SHA-256 in 1 MiB reads. It stages each file beside the destination and renames it after verification. A compatible FluidAudio cache is a read-only source for the app's own model folder.
- AsrModels.loadLocal loads only verified files. A silent pass warms the manager. Each utterance gets a new decoder state. Long recordings use one chunk at a time. The app never loads a replacement model for a new hold.

## Checks

Run `./test.sh` to synthesize a fixed sentence with the local Samantha voice and run the Swift Testing suite. Set `DOTTO_RUNS=3` for a short run. The script deletes the temporary fixture on exit. It never uses your microphone or main pasteboard. Run `Tests/installer.zsh` to test new installation, replacement, signer mismatch and occupied destinations in a temporary directory with disposable identities.

`Tools/check.sh` launches an isolated permission check from the installed bundle. It exits immediately after testing the microphone grant, Accessibility trust, posting preflight and tap creation. `Tools/hardware.sh` builds a separate Dotto Preview probe. Run it only when ready to approve its own prompts and briefly open the available microphones. It discards the samples, reports device class, frame count and startup time, then waits for Right Control.

With the built-in microphone and speakers selected, run `Tools/hardware.sh --echo` to exercise three consecutive holds without the shortcut check. Look for “Using built-in echo cancellation” in Console under the probe process to confirm the capture path. Verify that the mic turns off afterward. For a speech check, play a spoken sentence through the speakers and dictate a different sentence into an empty note. Repeat without speaking and check for false insertions.

For manual regression checks, use a disposable text field in TextEdit, a browser, an Electron editor and a terminal. Check selected-text replacement and ordinary Option shortcuts. Change fields or apps during recognition and verify that no text goes to the new field. Disconnect a selected mic mid-hold, reconnect it and repeat. Test sleep and wake while holding the key. Repeat a signed update and compare permission checks before and after. Do not use live shells for potentially executable text.

## Signing and releases

The installer uses a nonexportable, local code-signing key in the user's default Keychain. The default [designated requirement](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/) pins the identifier and signing certificate for a self-signed build. The key has no system trust override. Keychain may ask the user to authorize signing. Different Macs have different local identities, so local bundles are for their build machine only.

For a public release, use a clean checkout, Xcode, a Developer ID Application certificate and a stored notarytool Keychain profile. Set `DOTTO_SIGNING_IDENTITY` to the certificate fingerprint and `DOTTO_NOTARY_PROFILE` to the profile name. Run `Packaging/release.sh`. It checks the signing authority, submits the signed archive, waits for acceptance, staples the ticket, validates Gatekeeper and writes the release ZIP and checksum into `dist/`. No upload occurs during local builds. The release path requires credentials and has not been exercised here.

[Apple's event-tap guidance](https://developer.apple.com/videos/play/wwdc2019/701/) and [the macOS 27.3 permission changes](https://developer.apple.com/news?id=oqng0zjk) explain why permission names and API checks need separate handling.

## Measurements on December 29, 2026

Apple M3, 8 GB, macOS 27.0 build 26A428, Swift 6.3.3. These are observations on one machine.

| Capture source | First sample in three separate holds |
| --- | --- |
| MacBook Pro built-in | 100 ms, 615 ms, 81 ms |
| AirPods Pro | 460 ms, 105 ms, 54 ms |

All six captures delivered 16 kHz mono frames. The probe selected each UID directly and verified the default UID did not change. In two interactive runs the app received audio after 440 and 198 ms. The first implementation logged an Accessibility acknowledgement for each. Those events do not establish whether the field changed. Recognition took 452 and 216 ms. These durations exclude input startup, the release tail and insertion.

### Memory and latency

The first 100-pass release test used a synthesized English sentence. Startup, including the initial local model staging and warm-up, took 19.4 seconds. Median recognition was 42.7 ms and p95 was 58.4 ms. A later run with cached models took 1.03 seconds to warm and 41.9 ms median to recognize the same sentence. This benchmark repeats one waveform. It is not an accuracy evaluation or a bound on live latency.

| First test process | Physical footprint, MiB | Resident, MiB | Peak resident, MiB | Live heap, MiB |
| --- | ---: | ---: | ---: | ---: |
| Before loading | 4.8 | 14.5 | 14.5 | 0.9 |
| After warm-up | 37.9 | 59.4 | 446.5 | 6.8 |
| After utterance 1 | 38.7 | 64.8 | 446.5 | 6.9 |
| After utterance 100 | 32.9 | 46.6 | 446.5 | 6.9 |
| Two seconds later | 28.3 | 46.4 | 446.5 | 6.6 |

The test uses TASK_VM_INFO and malloc_zone_statistics. During recognition, 20 ms sampling saw up to 42.0 MiB of physical footprint and 7.8 MiB of live heap. That difference from steady heap estimates temporary demand. Sampling misses shorter spikes. Resident memory includes mapped pages. These numbers describe the test process, excluding allocations charged to other processes or devices. A separate idle sample of the installed application showed 32.5 MiB physical footprint and 0.0% CPU in ps.

### Remaining hardware checks

The startup target of 150 ms was missed on some holds. The test did not time physical key-to-panel latency or verify frame pacing with Instruments. No USB microphone was connected. Real device unplugging, Bluetooth profile changes mid-hold, system sleep, full-screen spaces and the full browser, terminal and Electron matrix still need manual testing. Simulations cover the decision paths for interruptions, stale callbacks, disconnected inputs and changed focus. No system privacy permissions are revoked during automated testing.

### Installed update

A live check initially failed even though System Settings displayed an enabled Dotto switch. After a user-approved reset of only Dotto's stale Accessibility approval and a fresh grant, the signed app reported microphone access, AX trust, event posting and an enabled modifier tap. An update changed the executable's code hash while preserving its bundle identifier and certificate requirement. All four checks passed again without a second privacy prompt. The updated listener's active Quartz mask contained only flagsChanged. A separate test registered F20, switched to F19 and unregistered it. Physical function-key delivery remains unverified.

### Initial regression run

All 15 Swift tests passed. A dedicated controller test ran 100 consecutive simulated holds using actual Parakeet recognition and an in-memory destination. It issued two releases for each hold and saw exactly 100 insertions. Two extra holds simulated an app switch and a click. Both offered manual copy with no insertion. The separate 100-pass model benchmark measured 41.7 ms median and 51.1 ms p95. Installer tests also passed for an ad hoc migration, clean install, same-signer update, mismatched signer and unrelated destination.

### Codex insertion regression

The Codex composer accepted AXSelectedText writes without displaying the dictation. The previous implementation reported success on an API acknowledgement and discarded the text. The app now uses one process-targeted Command-V for Codex and other custom editors. It uses a private event source and stages text on the local Mac. Direct replacement is limited to specific Apple apps. Dotto checks the original field and compares the reported selection to the expected UTF-16 caret position. It never retries automatically. A missing or unchanged selection leaves Copy Dictation available for 60 seconds.

The controller test uses an in-memory destination. It can verify that an unconfirmed edit offers recovery without a second insertion. It cannot verify how Codex processes an actual key event. Test this in a blank composer and check the visible draft without sending it.

The updated suite passed all 17 tests. The controller recorded 100 simulated insertions, two focus fallbacks and one unconfirmed edit. The unconfirmed edit retained its text for manual recovery and produced no duplicate insertion. Microphone, Accessibility, event posting and the shortcut tap passed the installed app's checks after the update.
