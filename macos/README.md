# xhisper for macOS

A native menu bar app: hold a key, talk, and the text is pasted at your
cursor. Parakeet runs on the Neural Engine through
[FluidAudio](https://github.com/FluidInference/FluidAudio); your audio never
leaves the Mac. Needs Apple Silicon and macOS 14 or later.

## Install

Needs the Xcode Command Line Tools (`xcode-select --install`), not Xcode.

```sh
cd macos
make install
open ~/Applications/xhisper.app
```

Allow **Microphone** and **Accessibility** when macOS asks (Accessibility
covers the shortcut and the paste). The first start downloads the speech model
to `~/Library/Application Support/FluidAudio`.

The first build creates a self-signed certificate in
`~/Library/Application Support/xhisper/signing`, so that macOS keeps the
permissions when you rebuild. It is in a keychain of its own and isn't added to
any trust list.

## Use

- **Hold Right Option** to talk, and let go to insert the text
- **Tap** it to start a longer dictation, and tap again to stop
- A **live preview** shows the last words heard while you talk
  (`streaming-preedit`). It's a rough one; the final text can differ
- **Sounds** in the menu plays and sets the sounds for start and stop
- **Muting** (`media-while-dictating : mute`) silences the Mac's sound output
  while you dictate. Outputs without a mute control, such as many monitors,
  keep playing. `pause` mutes too: macOS doesn't tell apps what's playing
- A tapped recording **stops by itself** after a minute without speech
  (`auto-stop-seconds`). The text is inserted if you're still in the same app;
  otherwise it's under Copy Last Dictation
- **Smart insertion** fits the text to what's around the cursor: a space after
  a word, a lowercase first word mid-sentence, no period before the words that
  follow (`smart-insert`). It works where the app reports its text; in
  terminals it only adds a space between back-to-back dictations
- **Cleanup** (optional) applies spoken corrections ("to Bob, wait, no,
  Alice"), drops repeated words and formats numbers with a small local model.
  See below. The menu can copy the last dictation as dictated
- **Escape** cancels
- **Scripts** can start a dictation with `open -g xhisper://start`; it's like a
  tap, so tap to stop. It does nothing during a dictation
- Option still works in key combinations: pressing another key within half a
  second discards the recording. The start sound plays, the output mutes for a
  moment if muting is on, and the microphone indicator may flash.

The menu has Copy Last Dictation, the settings and the log. The log
(`~/Library/Logs/xhisper.log`) has timings and errors, never what you said.

## Settings

**Edit Settings…** opens `~/.config/xhisper/xhisperrc`, the same file and
format as on Linux. The app reads `parakeet-model`, `transcription-corrections`,
`remove-fillers`, `silence-threshold`, `smart-insert`, `cleanup-model`,
`streaming-preedit`, `media-while-dictating`, `post-process-model`,
`post-process-mode`, `post-process-standard` (only `off` matters),
`post-process-timeout` and `hold-to-talk`, plus four of its own:
`auto-stop-seconds`, `start-stop-sounds`, `status-position` (`top` or `bottom`) and `mac-shortcut` (`right-option`, `right-command`, `right-control`, `right-shift`
or `fn`), and ignores the rest. `transcription-corrections` sources are literal
text here, not sed patterns.

## Cleanup

Install [Ollama](https://ollama.com/download), then:

```sh
make cleanup-model    # downloads Spokenly cleanup-1, 639 MB, once
```

and set `cleanup-model : xhisper-cleanup-1`. `post-process-standard : off`
turns it off again. It uses about 1.3 GB of memory while loaded. It sometimes
changes a word it shouldn't ("I sort of agree" became "I agree").

Compared on 25 dictations on an M4 Max (macOS 27.3): cleanup-1 got 21 right
at a median 0.04s; Apple's built-in model (AFM 3 Core Advanced) 16 at 0.29s,
or 18 at 0.62s with structured output, and once wrote the email that a
dictation mentioned.

## Email mode

In the body of an email in Outlook or Apple Mail, dictations of 20 words or
more are split into paragraphs, with the greeting and sign-off on their own
lines. It adds nothing you didn't say: a result with new or missing words is
dropped for the plain text. Get a model and set it:

```sh
ollama pull gemma4:e4b    # 9.5 GB
```

`post-process-model : gemma4:e4b`. `post-process-mode` is `auto`, `email`
(every app) or `standard` (off).

On 8 test emails gemma4:e4b got all right at a median 0.28s, qwen3.5:4b 4, and
Apple's built-in model 2: it kept adding sign-offs.

## Limits

- No command mode yet
- The paste presses the key that is V on a QWERTY layout
- The shortcut doesn't work while a password field has the focus

## Development

```sh
make test                                             # logic tests
.build/release/Xhisper --transcribe recording.wav     # model test, no app
.build/release/Xhisper --auto-stop recording.wav      # when it would stop
.build/release/Xhisper --preview recording.wav        # the live preview
.build/release/Xhisper --email text.txt               # email mode
```

`Sources/XhisperCore` is the logic without AppKit; `Fillers.swift` is a port of
`drop_fillers` in `xhisper_transcribe.py` and `SmartInsert.swift` one of
`fit_to_context` in `xhisper_ime.py`, so change both together.
