# Vaani for Mac

Vaani is a native macOS dictation app for Gujarati, Hindi, and English. Hold a customizable shortcut, speak, and release to insert the transcript into the app you’re using. Gujlish and Hinglish output write Gujarati and Hindi in Latin script.

**[Live project site](https://vaani.akashlabs.in)** · **[Download the Mac beta](https://vaani.akashlabs.in/assets/Vaani-macOS-beta.zip)** · **[GitHub releases](https://github.com/Akash-035/vaani/releases)**

![Vaani’s Finished overlay and corrected Hindi and Hinglish paragraphs in TextEdit](docs/vaani-finished-dictation.jpg)

*Captured after Vaani finished transcribing and corrected the draft in TextEdit.*

## Try the Mac beta

Requires **macOS 13 or later** on Apple silicon or Intel.

1. Extract the ZIP in Finder and move **Vaani.app** to **Applications**. The build is ad hoc signed. If macOS asks for first-open approval, see [Apple’s instructions](https://support.apple.com/102445).
2. In **Setup**, allow Microphone to record and Accessibility to insert text into other apps. If an old Vaani entry is already enabled but the new build shows it as ungranted, quit Vaani and replace the Accessibility entry with the copy in Applications.
3. Test your microphone and choose your shortcut. The default is **Control + 0**. Select **Enable Cloud Dictation** to sign in when you want to try cloud transcription. You can explore the app without an account.
4. Focus a text field, hold the shortcut, speak, and release. Enable **Live dictation** in Settings to preview words as you speak. In editors where Vaani can’t insert text, copy the finished result from recent dictations.

## What’s under the hood

| Layer | Implementation |
| --- | --- |
| macOS app | SwiftUI windows and menu bar, registered global shortcut, AVFoundation audio capture, and Accessibility text insertion |
| Cloud dictation | Node.js API, REST for completed recordings, WebSockets for live PCM, and Sarvam Saaras v4 |
| Accounts and usage | Salted scrypt password hashes, short-lived bearer sessions in macOS Keychain, and SQLite usage counters |
| Deployment | Docker Compose on a Hostinger VPS behind an HTTPS reverse proxy. The [download page](https://vaani.akashlabs.in) is hosted separately. |

Live dictation maintains confirmed phrases while partial text changes. When the focused field changes or does not support direct insertion, the preview remains available in Vaani. See [live dictation behavior and editor compatibility](LIVE_DICTATION.md).

## Privacy

Local dictation runs on the Mac with a separately installed engine and model. Cloud dictation sends audio through Vaani’s server to Sarvam. The backend keeps account credentials as salted password hashes and stores request metadata for usage and quotas. Recordings and transcripts are not written to server disk. Dictation history is stored on the Mac.

## Build and test

Open [GujType.xcodeproj](GujType.xcodeproj) in Xcode and run the **GujType** scheme. Use the resulting application bundle when testing macOS permissions.

```sh
swift test

cd beta-server
npm ci
npm test
```

The backend requires Node.js 24. See the [API and deployment guide](beta-server/README.md) for configuration. The [iOS prototype](Vaani-iOS/) is a separate project. The downloadable release is for macOS.

### Add the local transcription engine

For Hindi, Hinglish, and English, install `whisper.cpp` and make `whisper-cli` available under `/opt/homebrew/bin` or `/usr/local/bin`. Place a multilingual `ggml-small.bin` or `ggml-medium.bin` model in `~/Library/Application Support/GujType/models/`. The app prefers the medium model when both are installed.

Gujarati and Gujlish use the separate IndicConformer runtime. They require `runtime/bin/python` with the helper’s Python dependencies and the `models/indicconformer-gu/model.int8.onnx` model under the same application-support directory. The [Gujarati helper](Sources/GujType/Resources/gujarati_asr.py) lists its imports and model inputs. Cloud dictation supports these modes without local models.
