# Mac live dictation beta

In Setup or Settings, select **Enable Cloud Dictation** and sign in. In Settings, enable **Live dictation**. Hold your dictation shortcut in an editable field, speak, and release to finalize. You can switch Live dictation off to send completed recordings instead.

The public Mac beta uses the account-based HTTPS API. See the [backend guide](beta-server/README.md) to run the service and proxy the `/v1/realtime` WebSocket route.

## Behavior and limits

- 100 ms packets of 16 kHz mono PCM; no audio recording file in live mode.
- Beta bearer authentication; provider credentials stay on the server.
- Server uses Saaras v4 realtime, balanced partials, VAD phrase detection.
- Each admitted stream consumes one existing daily beta quota slot (even on
  failure). One stream per beta subject, eight globally, two minutes per stream.
- Ordered bounded queues, partial replacement, final phrase accumulation, and
  an explicit end/completion handshake. Network failure preserves the latest
  preview in the Mac app; audio is not silently replayed.
- Direct insertion requires readable text and writable Accessibility ranges.
  Only an empty initial selection is supported. A changed value, cursor, or
  focused field stops further insertion. Unsupported editors show the overlay;
  copy the result from History. Password fields are excluded from direct insertion.
- Gujlish/Hinglish partials are locally transliterated; provider final spellings
  can differ. All five output modes are exposed for empirical language testing.
- Editor updates are coalesced every 120 ms (250 ms for Gujlish/Hinglish).
  Romanized drafts hold the trailing word until more context or a final arrives.
  Final phrases render immediately and are protected from subsequent corrections.
  Unchanged text produces no Accessibility write. New suffixes append at the
  existing caret without selection; corrections replace only the changed
  grapheme-aligned range. Some editors may still briefly highlight a correction.

## Real-device acceptance checks (not yet verified)

Test Gujarati, Gujlish, Hindi, Hinglish, and English separately: short phrases,
pauses, and a 45-second utterance. Confirm words appear before release, earlier
phrases remain, and release does not duplicate the result. Repeat in Notes,
browser inputs, and messaging editors; record which allow direct insertion.
Move the cursor, change apps, and type manually during speech: insertion must
stop without deleting user text. Disconnect the network: preview must survive and
a new dictation must be possible after reconnecting. Test silence and immediate
shortcut release, plus session expiry. No language-quality claim is made from
the mock integration tests.

References: https://docs.sarvam.ai/api/api-guides-tutorials/speech-to-text/realtime-streaming
and https://developer.apple.com/documentation/foundation/urlsessionwebsockettask
