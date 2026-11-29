# Roadmap

Five improvements borrowed from [Voquill](https://github.com/voquill/voquill)
(commit 2a38947) and [Vocalinux](https://github.com/VocaHQ/vocalinux)
(commit 6cf174e), ranked by value for effort. Item 1 runs first because its
benchmark decides a default.

| # | Item | Effort | Status |
|---|------|--------|--------|
| 1 | [Parakeet at int8](#1-parakeet-at-int8) | Small | Done |
| 2 | [Clipboard handling for non-ASCII typing](#2-clipboard-handling-for-non-ascii-typing) | Small | Done |
| 3 | [Hold-to-talk with tap-to-toggle](#3-hold-to-talk-with-tap-to-toggle) | Medium | Done |
| 4 | [VAD-based no-speech check](#4-vad-based-no-speech-check) | Small | Done |
| 5 | [`xhisper --last`](#5-xhisper---last) | Tiny | Done |

## 1. Parakeet at int8

The int8 model uses less than half the memory, transcribes about 20% faster
and loads about 25% faster, with no measurable accuracy loss.

- **Now:** `xhisper_transcribe.py` loads the full-precision model
  (`onnx_asr.load_model` in the Parakeet engine). Its encoder weights are
  2.4GB on disk, which is why one-shot runs take turns on `oneshot.lock`.
- **Change:** a `parakeet-quantization` setting (none or int8), passed to
  `onnx_asr.load_model(..., quantization=)`. onnx-asr 0.12 already supports
  it and downloads the int8 files (encoder 652MB) into the same cache folder.
- **Why:** less RAM, faster model loads, and likely faster CPU inference
  (AVX-VNNI CPUs such as the i5-12500H accelerate int8 math). Vocalinux runs
  Parakeet at int8 by default.
- **Risk:** some accuracy loss. Compare both on the same recordings (speed,
  memory, word error rate) before changing the default.
- **Comparison (2026-11-27, nemo-parakeet-tdt-0.6b-v2, CPU, i5-12500H):**
  73 LibriSpeech dev-clean clips with reference transcripts (481s) plus 5 real
  dictations (165s), run through `ParakeetEngine.transcribe` (VAD segmentation
  above 25s included).

  | | fp32 | int8 |
  |---|---|---|
  | LibriSpeech word error rate | 2.87% (33/1150) | 2.78% (32/1150) |
  | RSS after load | 2198 MB | 981 MB |
  | Peak RSS | 3048 MB | 1933 MB |
  | Model load (warm page cache) | 1.79 s | 1.31 s |
  | Warm-up run | 3.86 s | 2.95 s |
  | Real-time factor, all clips | 0.092 | 0.072 |
  | Real-time factor, real dictations | 0.056 | 0.046 |
  | Longest dictation (67 s) | 2.87 s | 2.52 s |

  Speed was measured on an otherwise idle machine. Each variant ran 2
  alternating rounds, and each clip's time is the fastest of 2 repeats.
  Round totals agreed within 3%.

  int8 and fp32 differ in 18 of 78 transcripts, 0.65% of words. The
  differences are mostly spelling variants (travelled/traveled, Betsey/Betsy,
  rare names) and punctuation, with mistakes in both directions.
- **Shipped:** `parakeet-quantization` (int8 by default, or none). An
  install that has only the other precision's files keeps using them and
  downloads the requested ones in a detached process (staged, test-loaded,
  then moved in), so no dictation waits on a download; the switch happens at
  the next model load. Not done at install time: `make install` may run under
  sudo, which would download into root's cache.

## 2. Clipboard handling for non-ASCII typing

Typing non-ASCII text should not clobber the clipboard or fail in terminals.

- **Now:** with `insert-method: type` (the default, and the IBus typing
  fallback), every non-ASCII character is copied to the clipboard and pasted
  with Ctrl+V, one character at a time (`type_text` in `xhisper.sh`). The
  user's clipboard is lost, and Ctrl+V does not paste in terminals.
- **Change:**
  - Map typographic punctuation (curly quotes, en/em dashes, ellipsis,
    non-breaking space) to ASCII before typing, so most text never touches
    the clipboard.
  - Paste any remaining non-ASCII run as one chunk, saving the clipboard
    before and restoring it after.
  - On X11, detect terminals by window class and send Ctrl+Shift+V there
    (a shifted variant of `xhispertool paste`).
- **Why:** both Voquill and Vocalinux save and restore the clipboard and
  switch to Ctrl+Shift+V in terminals.
- **Shipped:** all three, behind `type-ascii-punctuation` (default on) for
  the mapping. Newlines are pasted too and become spaces in terminals, as
  with ibus. The clipboard is saved as text or PNG and restored 1s after
  the last paste, unless something new was copied; a paste during that
  second takes over the pending restore (from Vocalinux), so the original
  comes back. `paste-shortcut` (auto, ctrl+v, ctrl+shift+v) overrides the
  terminal detection, also from Vocalinux. The daemon restarts when
  its binary's content changed, so the new `paste-terminal` command
  reaches it.
  Found on the way: on X11 the copy never ran (`$CLIP_COPY` named a
  function, not a variable), so every non-ASCII paste since the first
  upstream version pasted whatever the clipboard already held.

## 3. Hold-to-talk with tap-to-toggle

Holding the shortcut should record until release; a quick tap keeps today's
toggle.

- **Now:** press to start, press again to stop.
- **Change:** if the shortcut is released within about 500ms, behave as
  today; if held longer, stop on release (Voquill's rule; Vocalinux defaults
  to hold-to-talk). `xhispertool wait-keys-released` already does the hard
  part; `hold_press_lock` would wait until release instead of capping at 2s.
  Possibly a `hotkey-mode` setting (toggle, hold, auto).
- **Constraints:**
  - While the keys are held, the shortcut's key grab moves IBus focus to the
    placeholder, and typed status text would combine with the held modifiers.
    A held dictation cannot show "(recording...)" until release, so it needs
    a start sound instead.
  - Needs key state: X11, or Wayland with the input group. Without it,
    toggle only.
- **Shipped:** `hold-to-talk : on` (default) and `hold-sound : on`. The
  start press records first, then checks whether the shortcut is still down
  500ms after the press; if so it plays the sound, waits for the release (up
  to 5 minutes) and finishes the dictation itself. The press lock needed no
  change: the desktop's key repeats keep it held for the whole hold. The
  stop logic moved into `finish_dictation`, which deletes a typed
  "(recording...)" only if one was typed. Typing mode now starts the
  recorder before the status too, as ibus mode already did.

## 4. VAD-based no-speech check

Skip the model and the LLM when the recording holds no speech.

- **Now:** `is_silent` in `xhisper.sh` checks peak loudness only. A mouse
  click or key tap passes it, and the full transcription (and LLM step) still
  runs.
- **Change:** the streaming session already runs Silero VAD frame by frame.
  If no frame reached the speech threshold, report "(no speech detected)"
  right away. With streaming off, keep the loudness check.
- **Why:** Vocalinux drops segments in which its VAD saw no speech.
- **Shipped:** `StreamSession` keeps the highest Silero speech probability
  of any hop; at stop, below 0.5, it returns empty text without running
  Parakeet. Measured first: speech scored 0.996+ for 0.3s of a single word
  and 0.84+ even at -50 dB (which the -50 dBFS loudness check already
  rejects); all 73 LibriSpeech clips 1.000; white noise, hum, keyboard and
  mouse clicks 0.33 at most. Through a real server, main typed "Uh" or
  "Okay." for 0.6s of a key click and room tone, in five of five; now
  "(no speech detected)", 0.08s after the stop. Speech, speech 40 dB
  quieter and a lone "Yes." came out the same.

## 5. `xhisper --last`

Copy the last final text to the clipboard, so a dictation that lands in the
wrong window or gets eaten is not lost.

- **Now:** the text is in `/tmp/xhisper.log`, but digging it out is awkward.
- **Why:** both projects keep a dictation history.
- **Shipped:** `insert_text` saves the final text (as dictated) to
  `$XDG_RUNTIME_DIR/xhisper-clipboard/last` before inserting it, so a failed
  insert is kept too; `xhisper --last` copies it and prints it. It exits
  before the press lock, so a `--last` shortcut never counts as a press of
  the dictation shortcut, even mid-hold. The clipboard setup moved ahead of
  the press lock for that.

## Later / not planned

- **Coughs and throat clears.** Item 4's VAD check stops clicks and room
  tone, but live holds with a throat clear, a cough or background noise
  still typed "Mm-mm-mm.", "Uh mm mm mm." and "Ha sign.": the VAD scored
  them as speech (0.5 or more). Two ideas:
  - Treat a transcription made only of fillers (uh, um, mm, hmm, ah...) as
    no speech. That catches two of those three, with streaming off and the
    whisper engine too; the cost is that "Hmm." alone can't be dictated.
  - Measure real coughs and throat clears against short, soft and
    whispered words from the same mic, to see whether a higher VAD
    threshold separates them (speech scored 0.996+ even for one word).
    Logging the VAD peak of every streamed dictation would help there.
- **Experiment: Intel iGPU through OpenVINO.** onnxruntime's OpenVINO backend
  could run Parakeet on an Intel iGPU (Iris Xe). Unknown payoff; try it after
  int8, which may make CPU fast enough.
- **Left out on purpose:**
  - OpenAI-compatible LLM endpoints: Ollama covers our use.
  - Vocabulary as a Whisper prompt: `transcription-prompt` already exists, and
    Parakeet has no biasing input.
  - Typing each segment as you talk (Vocalinux's toggle mode): it splits
    sentences at pauses, and streaming at pauses already makes stop fast.
  - Spoken punctuation commands: Parakeet and the LLM handle punctuation.
  - Tray, settings GUI and history window.
