# Roadmap

Improvements borrowed from other dictation tools, each batch ranked by value
for effort.

- Items 1-5 come from [Voquill](https://github.com/voquill/voquill)
  (commit 2a38947) and [Vocalinux](https://github.com/VocaHQ/vocalinux)
  (commit 6cf174e). Item 1 ran first because its benchmark decided a default.
- Items 6 and 8-13 come from [Hex](https://github.com/anomalyco/hex) (commit
  3392a4b), a Rust dictation app for macOS, Windows and Linux that also
  defaults to Parakeet. Item 8 starts with a measurement that decides whether
  it is needed.
- Item 7 came out of a cold-start dictation that typed the wrong text (see
  Later / not planned), and runs next.
- Item 14 comes from [pi-voice](https://github.com/earendil-works/pi-voice)
  (commit 970ef02), Earendil's dictation extension for the Pi coding agent
  (TypeScript, on transcribe.cpp). It types only into Pi's own editor, so
  its other ideas went into Later / not planned as data points.

| # | Item | Effort | Status |
|---|------|--------|--------|
| 1 | [Parakeet at int8](#1-parakeet-at-int8) | Small | Done |
| 2 | [Clipboard handling for non-ASCII typing](#2-clipboard-handling-for-non-ascii-typing) | Small | Done |
| 3 | [Hold-to-talk with tap-to-toggle](#3-hold-to-talk-with-tap-to-toggle) | Medium | Done |
| 4 | [VAD-based no-speech check](#4-vad-based-no-speech-check) | Small | Done |
| 5 | [`xhisper --last`](#5-xhisper---last) | Tiny | Done |
| 6 | [Release tail for hold-to-talk](#6-release-tail-for-hold-to-talk) | Tiny | Done |
| 7 | [Keep the last recording](#7-keep-the-last-recording) | Tiny | Done |
| 8 | [Server memory after long dictations](#8-server-memory-after-long-dictations) | Small | Done |
| 9 | [Filler words without a model](#9-filler-words-without-a-model) | Small | Done |
| 10 | [`xhisper --cancel`](#10-xhisper---cancel) | Small | Done |
| 11 | [Mute or pause media while dictating](#11-mute-or-pause-media-while-dictating) | Small-medium | Done |
| 12 | [Streamed text as preedit](#12-streamed-text-as-preedit) | Medium | Done |
| 13 | [Vocabulary biasing for Parakeet](#13-vocabulary-biasing-for-parakeet) | Large | Planned |
| 14 | [Time from press to first audio](#14-time-from-press-to-first-audio) | Tiny | Done |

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

## 6. Release tail for hold-to-talk

Keep recording briefly after a hold is released, so a last word still being
spoken when the keys come up is not cut.

- **Now:** `hold_dictation` in `xhisper.sh` calls `stop_recording` as soon as
  `wait-keys-released` reports the release.
- **Change:** keep recording about 200ms after the release, then stop. Hex
  shortens the tail when the audio was already quiet before the release
  (it keeps max(40ms, 200ms minus the quiet time)); a fixed 200ms is the
  simple version.
- **Why:** Hex replayed 10 real clips with the release moved: releasing on
  time or up to 200ms late kept the last word 10/10, 50ms early 9/10, 100ms
  early 7/10, 200ms early 2/10.
- **Cost:** the stop comes up to 200ms later. The tail catches the key-up
  click, which the VAD check scores 0.33 at most, so a dictation that ends
  in a pause still reuses the latest streaming pass.
- **Toggle stop:** Hex adds the tail to a toggle's stop press too. Here the
  stop press keeps recording until a new `xhisper.sh` run reaches
  `stop_recording`; measure that delay before adding a tail there.
- **Shipped:** a fixed 200ms (`HOLD_TAIL_MS`). The "(transcribing...)"
  preedit begins during the tail, so it shows about 75ms after the release
  instead of about 120ms. The press lock stays taken until the recording
  has stopped (a deadline in `$XDG_RUNTIME_DIR/xhisper.tail`), since the
  lock used to free 190-225ms after the release: a press in the tail would
  have stopped the recording instead of starting a dictation.
  Live, three holds stopped the recorder 263-267ms after the release (the
  tail, then pw-record's exit). Of two releases made on purpose in the
  middle of the last word, one kept it ("soldier spy") and one didn't
  ("soldiers."); letting go that early is more than 200ms can cover. The
  text comes about 200ms later than before.
  Toggle stop: a stop press stopped the recorder 147ms after its
  `xhisper.sh` started, plus the time the desktop takes to start it, and
  the press comes after the speech, so toggles get no tail. The log keeps
  measuring it (`STOP: recording stopped …ms after xhisper started`).

## 7. Keep the last recording

Keep the audio of the latest dictation, so a wrong result can be checked
against what was recorded.

- **Now:** `finish_dictation` deletes `/tmp/xhisper.wav` after every
  dictation, including the silent and no-speech exits. On 2026-11-29 a
  cold-start hold typed "Ticking." for "Tinker Tailor Soldier Spy", and
  without the audio there was no telling whether the recording or the
  transcription went wrong.
- **Change:** move the recording to `$XDG_RUNTIME_DIR/xhisper-clipboard/last.wav`
  instead of deleting it, replacing the previous one (beside `last`, the
  text kept for `xhisper --last`), and give a way to reach it, such as an
  option that prints its path.
- **Privacy:** only the latest is kept, in the private runtime directory
  (owner-only, RAM-backed, gone at reboot), which is more private than
  `/tmp`, where the recording sits while it records. About 1.9MB a minute.
- **Why:** Voquill keeps its 20 newest recordings, and failed ones, with a
  re-transcribe action.
- **Shipped:** `keep_recording` moves the recording to
  `$XDG_RUNTIME_DIR/xhisper-clipboard/last.wav` (mode 600) once it is
  transcribed, or at the silent exit, and `xhisper --last-recording` prints
  its path (`pw-play "$(xhisper --last-recording)"` plays it). It moves only
  the file this dictation opened at its stop: a dictation started meanwhile
  records a new file at the same path, which the old `rm -f` at the end of
  the run could delete. Live: a hold's recording played back as dictated,
  and a tap with no speech (VAD peak 0.06) replaced it with its 1.4s.

## 8. Server memory after long dictations

The transcription server may hold the memory of its largest input until it
exits.

- **Now:** the server keeps Parakeet loaded between dictations: 981MB
  resident after load at int8, 1933MB peak in item 1's benchmark.
  onnxruntime's CPU memory arena grows to the largest input it has seen and
  does not give memory back by default. Streaming passes run on up to 30s of
  uncut audio, so ordinary long dictations reach that peak. Not measured on
  the server yet.
- **Measure first:** the server's RSS after load, after a 60s dictation, and
  after a short one that follows.
- **Change, if it stays high:** load with an `onnxruntime.SessionOptions`
  whose `enable_cpu_mem_arena` is off (`onnx_asr.load_model` takes
  `sess_options`), or shrink the arena after each run (the
  `memory.enable_memory_arena_shrinkage` run option, which needs onnx-asr's
  private sessions). Compare speed before and after.
- **Why:** Hex found its runtime holding 1195MB after a 45s input against
  792MB loaded, and now drops that scratch after every run (802MB after the
  next run).
- **Measured (2026-11-29, int8, CPU):** it did stay high. An isolated server
  given seven of the sample dictations (6, 40, 67, 6, 14, 67 and 6s) went
  from 1349MB after load and warm-up to 1859MB after the first 67s one and
  2049MB after the second; short ones never brought it down.
- **Shipped:** both changes: the Parakeet sessions load with
  `enable_cpu_mem_arena` off, and the engine calls glibc's `malloc_trim`
  after every model run (either alone kept 1090-1110MB or 1400-1600MB).
  The same server stayed at 731-749MB throughout, peaking at 1229MB during
  a 67s dictation, with identical text on all five samples and 3-5% more
  time over three rounds (within the run-to-run noise). Live, after a
  60.8s streamed dictation (4 passes, 2 cuts) and a 5.7s hold, the server
  held 786MB (peak 1210MB).

## 9. Filler words without a model

Remove "um" and "uh" when no LLM pass runs.

- **Now:** with the default setup (parakeet, `post-process-standard : auto`,
  no `cleanup-model`), standard text gets no AI pass, so fillers Parakeet
  writes down are typed. Item 4's live tests typed "Uh" and "Mm-mm-mm.".
- **Change:** drop um, umm, uh, uhh, erm, er and ah before the corrections
  and the LLM step, behind a setting. Hex's rules: whole words only,
  lowercase or with only the first letter capitalized ("umbrella", "error",
  "ER" stay); a comma or ellipsis after the filler goes with it; a
  capitalized filler at a sentence start passes its capital to the next
  word; line breaks stay.
- **English only:** "er" and "um" are ordinary German and Portuguese words.
  Apply it for `nemo-parakeet-tdt-0.6b-v2` and for whisper with
  `model-language : en`; skip v3 and auto-detect.
- **No speech:** a transcription that is empty afterward reports "(no speech
  detected)", the first idea under Coughs and throat clears below. Hex's
  list has no mm or hmm, so "Mm-mm-mm." would still be typed; adding them
  means "Hmm." alone can't be dictated.
- **Why:** Hex ships it (Labs › Remove filler words), with no model.
- **Shipped:** `remove-fillers : on` (default), as `--remove-fillers` in
  `xhisper_transcribe.py`, applied in `main` to the final text of any path
  (server, streaming, one-shot), before `transcription-corrections`. It
  drops Hex's list with Hex's rules (its 19 test cases pass against the
  port), and a transcription made only of fillers, counting mm, hmm and
  identical repeats ("Mm-mm-mm"), comes back empty, so "(no speech
  detected)"; "Mm-hmm." and "uh-huh" stay words. English-only Parakeet
  models (v2, ctc, rnnt) and whisper with `model-language : en`. The log
  notes each removal. Live: "Um I think we should uh ship it. It's um
  looking very like good." typed "I think we should ship it. It's looking
  very like good."; a held throat clear that Parakeet wrote as "Hmm." gave
  "(no speech detected)"; a sentence without fillers was unchanged.

## 10. `xhisper --cancel`

Discard a recording without transcribing it.

- **Now:** a recording can only be stopped, which transcribes and types it.
  A dictation started by mistake has to be deleted by hand afterward.
- **Change:** `xhisper --cancel` stops pw-record, removes the status
  ("(recording...)" by 14 backspaces if typed, or ends the preedit),
  deletes the recording and types nothing. It exits before the press lock,
  as `--last` does. It's bound to its own shortcut and applies to toggle
  dictations; a hold ends at its release.
- **Constraint:** the streaming server is following the recording; its
  session has to end too, without transcribing.
- **Why:** Hex cancels a tap-mode recording with Escape, or with
  `hex dictation cancel` from a desktop keybinding.
- **Shipped:** `cancel_dictation` in `xhisper.sh`. It skips the press lock
  rather than exiting before it, since deleting a typed status needs the
  daemon. The recorder is stopped first and the status file read after, so
  a start press still deciding either sees the stopped recorder and shows
  nothing, or has already shown a preedit, which the cancel ends. Deleting
  the recording ends the streaming session: the server already stopped
  following a removed file ("recording abandoned"), so it needed no change.
  A hold is refused, as its release tail would go on to transcribe the
  deleted file. The cancelled audio isn't kept as `last.wav`. Live: a
  preedit `(recording...)` in gedit was cleared; a typed one in VS Code was
  deleted by 14 backspaces once the cancel shortcut was released (140ms),
  2ms after the server ended its session; the next dictation was normal.

## 11. Mute or pause media while dictating

Keep music and video out of the recording.

- **Now:** audio playing through the speakers is recorded with the voice, and
  speech or singing in it can pass the VAD and be transcribed. Not tested.
- **Change:** a setting (off, mute, pause). Mute: `wpctl set-mute
  @DEFAULT_AUDIO_SINK@ 1` (or `pactl`) if the output was not muted. Pause:
  pause the MPRIS players that are playing (over D-Bus, or `playerctl`).
  Restore at the stop, before transcription, and only what xhisper changed.
  A tap acts at once; a hold once `press_is_hold` decides, as Hex waits
  300ms so chords and short taps never mute.
- **Constraints:** `hold-sound` plays through the same output, so it must
  play before muting (or use pause). A run killed mid-dictation would leave
  the output muted: keep what was changed in a runtime file and restore it
  at the next run.
- **Why:** Hex does both (`wpctl` or `pactl`, MPRIS over D-Bus) and restores
  only what it changed.
- **Shipped:** `media-while-dictating : off` (default, as in Hex), `mute` or
  `pause`.
  - **Timing:** `quiet_media` runs in the background once a press is known
    to be a tap, and for a hold after its sound, which now plays in the
    foreground of that job so a mute can't cut it off.
  - **Restoring:** each change is appended to `$XDG_RUNTIME_DIR/xhisper.media`
    as it is made. `restore_media` claims the file by renaming it, so two
    restorers never undo a change twice. It runs from `stop_recording` (a
    stop, a hold's end, `--cancel`), from the start run after its `wait`,
    and at the next start for a run that was killed. A player is played
    again only if it is still Paused.
  - **Pause fallback:** games and most apps have no MPRIS player; the live
    test with a LÖVE game showed pause leaving it audible. Pause mode now
    also mutes the output when an output stream is still playing (pactl),
    after waiting up to 500ms for paused players' streams to stop. It never
    mutes a single app's stream, because WirePlumber 0.4.17 restored an
    app's mute on its next stream (tested): an app that quit or opened a
    new stream mid-dictation would have stayed muted.
  - **Live:**
    - Firefox paused 31ms after a tap's release, and 118-223ms into a hold
      (after the sound). It resumed 4-6ms after the stop, and its stream
      went quiet before the first check.
    - A game alone muted the output 42ms after a tap. With a video as well,
      it muted 0.6s after the pause.
    - The game, quit and relaunched mid-dictation, stayed silent until the
      stop, then played normally.
    - Mute mode unmuted 9-15ms after each stop.

## 12. Streamed text as preedit

Show the words transcribed so far while recording, instead of
"(recording...)".

- **Now:** with `insert-method : ibus`, the preedit shows "(recording...)"
  until the stop. With `transcription-streaming`, the server already
  transcribes at pauses during the recording, but only the final text is
  used.
- **Change:** the server reports each pass's text (the cut parts plus the
  latest pass), and `xhisper_ime.py` shows it as preedit while recording.
  At the stop it becomes "(transcribing...)" and then the commit, as now.
  The provisional text is never typed or committed.
- **Constraints:**
  - ibus only: a typed status can't be updated without backspacing it.
  - Tap dictations only: during a hold the key grab keeps IBus focus on its
    placeholder (item 3), so no preedit shows until the release.
  - Text arrives in pieces, at pauses, not word by word.
  - The LLM step can change the final text, so the commit may differ from
    the preedit.
  - Needs a channel from the server to the IBus service.
- **Why:** Hex's Labs › Live typing shows its stream's words as preedit on
  wlroots compositors, unverified on a real one; the IBus half is already
  proven here on GNOME.
- **Shipped:** `streaming-preedit : on` (default; needs streaming and
  `insert-method : ibus`).
  - **Channel:** the start sends `--watch-progress` with the watch request.
    After each pass the server sends the text so far (cut parts plus the
    latest pass) to the IBus service's socket, fire and forget, until the
    stop request comes.
  - **Gate:** the IBus service shows it only after a tap's `begin
    --progress`. Any status, commit or end turns that off, so a late pass
    can't replace "(transcribing...)", and a hold never shows it.
  - **Display, after two rounds of live feedback:**
    - First round: the last 80 characters from a word start, after "…".
      80 felt right. Updates at pauses felt "a little slow, but not too
      bad", and the line jumping to new words at once was "a little
      jarring".
    - Second round, which felt smoother:
      - a trailing " …";
      - words an update shares with the line change in place (compared
        without case and punctuation);
      - new words appear one at a time, 80ms apart, within 1.2s (at most
        the last 20 words).
  - **Live:** 41s and 45s taps sent 6 and 5 updates; a 3s tap with no
    pause kept "(recording...)" until the stop.
  - **Not done:** passes at shorter pauses (e.g. 0.6s instead of 1s) would
    update more often, at a CPU cost while recording. Filler words show in
    the preview until the final text drops them.

## 13. Vocabulary biasing for Parakeet

Steer Parakeet toward names and terms it mishears.

- **Now:** `transcription-corrections` fixes known mishearings after the
  fact (`clawed code=Claude Code`); each wrong form has to be listed.
  Parakeet itself can't be steered toward a term.
- **Change (Hex's approach, in its transcribe.cpp fork):** after the greedy
  TDT decode, find spans of up to 4 words that look or sound like a listed
  term. Score the term's tokens on the same encoder frames, from the same
  decoder state, and replace the span when the term's score plus a boost
  per token beats the heard words'. Hex's boosts are off, light, normal and
  strong (nats per token), with up to 128 terms; it skips terms under 5
  letters unless they have a "sounds like" spelling. Exact "sounds like"
  spellings are replaced with no scoring, as `transcription-corrections`
  already does.
- **Here:** onnx-asr runs the TDT decoding loop in Python over its
  decoder-joint session, so a rescoring pass can reuse the encoder output.
  It needs onnx-asr internals (a subclass or patch of its decoder), word
  timings from the tokens, and a "sounds like" matcher.
- **Risk:** the largest item. The gain is for terms that corrections can't
  cover in every misheard form; measure on dictations with known terms,
  with and without the boost.

## 14. Time from press to first audio

Log how long the microphone takes to deliver audio after the press.

- **Now:** the log gives the stop's time after xhisper started (`STOP:
  recording stopped Nms after xhisper started`), but not when pw-record's
  first samples arrived. Two Later entries need that number: "First words
  on a cold microphone" says to measure it before an always-open microphone
  is considered, and the cold-start entry found the built-in microphone
  stuck at full scale for its first 0.5-0.6s after idle.
- **Change:** after starting pw-record, a background check polls the
  recording (every 5ms, up to 2s) and logs `REC first audio Nms after
  xhisper started` once it holds samples past the WAV header. The line
  names the default source (`wpctl inspect @DEFAULT_AUDIO_SOURCE@` or
  `pactl get-default-source`), so the times can be split by microphone. It
  never delays the recording, the status or the stop.
- **Limit:** xhisper starts only once the desktop has launched it, so the
  time from the physical key press to `SCRIPT_START_US` isn't counted.
  Measure that once (the key event's timestamp from `evtest` against the
  script's start), not on every dictation.
- **Why:** pi-voice logs "microphone opened in N ms, N ms after the key
  press" on every dictation.
- **Shipped:** `log_first_audio` in `xhisper.sh`, started in the background
  right after pw-record. It logs `REC audio from Nms after xhisper started
  (in the file at Mms): <source>`:
  - the first figure is when the first sample was captured (when audio
    showed up in the file, less the length of what was there), the second
    when it showed up;
  - the source is the default's `node.description`, since the built-in
    microphone's `node.nick` ("ALC289 Analog") is also the speakers';
  - a start pinned at full scale adds `; first Nms stuck at full scale`
    (599ms and 492ms on the two recordings kept from the cold-start entry
    in Later); no audio within 2s logs `REC no audio within 2s`.
- **Scripted (3 trials each, 25s idle first; the server either starting
  with the recording or loaded and idle):**
  - C922 webcam (USB): 140, 144, 144ms cold; 143, 144, 138ms warm.
  - Built-in microphone: 75, -1, 71ms cold; 82, -5, 82ms warm.
  - The server's state makes no difference: the time is PipeWire waking a
    microphone it suspended after 5s unused. 2s after the last use: C922
    141 then 14ms, built-in -11 and -4ms. A negative time is a first buffer
    that began before the start.
- **Live (2026-11-30):** C922: 217ms at the day's first dictation (IBus
  service, server and microphone all starting), then 76, 67 and 58ms.
  Built-in: 56ms after about 3 hours unused (server and IBus service
  starting too), then 65ms.
- **Not reproduced:** no start stuck at full scale on the built-in
  microphone (7 starts after 25s to 3 hours unused, `power_save` still 1).
  The line will flag it if it comes back.
- **Not done:** the time from the keypress to xhisper's start (Limit).

## Later / not planned

- **Coughs and throat clears.** Item 4's VAD check stops clicks and room
  tone, but live holds with a throat clear, a cough or background noise
  still typed "Mm-mm-mm.", "Uh mm mm mm." and "Ha sign.": the VAD scored
  them as speech (0.5 or more). Three ideas:
  - Treat a transcription made only of fillers (uh, um, mm, hmm, ah...) as
    no speech. That catches two of those three, with streaming off and the
    whisper engine too; the cost is that "Hmm." alone can't be dictated.
    Item 9 now does this, mm and hmm included.
  - Measure real coughs and throat clears against short, soft and
    whispered words from the same mic, to see whether a higher VAD
    threshold separates them (speech scored 0.996+ even for one word).
    Logging the VAD peak of every streamed dictation would help there.
  - Require a minimum run of speech instead of one hop over the threshold.
    Hex asks for at least 160ms of detected speech, at a threshold of 0.4
    (0.5 missed a whisper at -43 dBFS). It hasn't measured coughs either.
    pi-voice (Handy's smoothed VAD) asks for 60ms, two 32ms frames, at
    0.3: looser than ours, so no help here.
- **Cold-start dictation that came out wrong.** On 2026-11-29 the first
  hold of the morning (the server loading during the recording, ready 2.7s
  after the release) typed "Ticking." for "Tinker Tailor Soldier Spy" (4.0s
  of audio); later warm holds were right. The recording was deleted; item 7
  now keeps the latest one, so the next such dictation can be checked.
  - Ruled out: a freshly started server's first transcription matched a
    warm one (3 of 3), and a recreated cold-start load (server load and
    warm-up, Ollama loading the cleanup model, key-repeat launches) left
    the recordings intact on both microphones.
  - Found: the laptop's built-in microphone (HDA "Internal Microphone", the
    default when undocked) records about 0.5-0.6s stuck at full scale after
    20s or more of idle (not after 1-6s), then settles over about 1s, so
    whatever is said in that first half second is lost. Likely the codec
    powering down (`snd_hda_intel` `power_save=1`). That alone would cost
    the first word, not turn the phrase into one word. Item 14's log line
    flags it; it didn't recur on 2026-11-30 (7 starts after 25s to 3
    hours unused).
  - Ideas: test `power_save=0`; trim a stuck start before transcribing; from
    the other apps, don't load or warm up the model during a recording (Hex
    and Vocalinux load before the shortcut works, Voquill after the stop;
    ours warms up on 24s of noise on all cores, about 4.5s), cap
    onnxruntime threads (Vocalinux: Parakeet 4, VAD 1), reload after a
    resume (Vocalinux), and re-transcribe when the text ends well before
    the detected speech (Hex).
  - From pi-voice, which does load during the recording: it opens the
    microphone first, keeps what it records meanwhile, and loads the model
    only once recording has started, since loading blocks and would hold
    up the start. It runs no warm-up pass, and unloads the model as soon as
    nothing is queued. It also transcribes only the frames its Silero gate
    keeps (0.3, with 450ms kept before and after each run of speech),
    which would drop a stuck start if Silero scores it as non-speech
    (untested).
- **Experiment: Intel iGPU through OpenVINO.** onnxruntime's OpenVINO backend
  could run Parakeet on an Intel iGPU (Iris Xe). Unknown payoff; try it after
  int8, which may make CPU fast enough. Hex's Vulkan backend ran a 35s clip
  at about 0.4x real time on a UHD 620 and an Iris Plus 655, far slower than
  int8 on the CPU here (0.072); it times the iGPU against the CPU once and
  keeps the faster. Iris Xe is faster than those two.
- **Experiment: a streaming Parakeet through transcribe.cpp.** pi-voice's
  English default is Parakeet Unified EN 0.6B (GGUF at Q8_0, 731MB), which
  streams natively: audio is fed as it is recorded, so little is left at
  the stop. pi-voice's benchmark (30s clips on a 2020 Lenovo T14s, Ryzen
  4750U, CPU) gives it 3.99% English word error rate in 2.15s (0.072 of
  real time), against 4.11% in 2.10s for TDT v2; their numbers, not ours.
  It would give item 12 text word by word instead of at pauses, and
  replace the server's repeated passes. onnx-asr 0.12 (installed) supports
  only Parakeet CTC, RNN-T and TDT v2/v3, so it needs transcribe.cpp
  (pi-voice uses its Node binding, `transcribe-cpp` 0.4.0); unchecked
  whether it has a Python binding or a CLI. Hex's vocabulary biasing (item
  13) is in a transcribe.cpp fork too. Same benchmark: Qwen3-ASR 1.7B was
  the most accurate in English (3.23%) but took 12.1s.
- **First words on a cold microphone.** xhisper opens the microphone at the
  press. Hex keeps it open between dictations and includes up to 450ms from
  before the press; with a closed microphone it lost first syllables when
  speech began 150-300ms before the microphone was ready. Measure the time
  from keypress to pw-record's first sample before considering an open
  microphone (privacy, and a Bluetooth headset drops to call-quality audio
  while its microphone is open). Item 14 logs that time from xhisper's
  start: once PipeWire has suspended the microphone (5s unused), about
  140ms for the C922 webcam and 55-80ms for the built-in one; the
  desktop's delay from keypress to start comes on top. pi-voice also opens
  the microphone at the press.
- **A microphone that stops mid-recording.** pi-voice transcribes the audio
  up to the failure and says the microphone stopped. Here, if pw-record
  exited on its own, the next press would find no recording running and
  start a new one: `rm -f "$RECORDING"` deletes the old audio, and a typed
  "(recording...)" stays in the document. Unchecked whether pw-record ever
  exits that way; PipeWire usually moves a stream to the new default
  source when its device goes away (unplugging a headset is the test).
- **A new dictation while the last one is still transcribing.** On
  2026-11-30 a cold-start hold (0.9s) was still waiting for the server to
  load when a tap started the next dictation. That start's `rm -f
  "$RECORDING"` deleted the hold's audio, and pw-record began a new
  `/tmp/xhisper.wav`. The server came up 2s later and read the new file
  before it had any audio ("fmt chunk and/or data chunk missing"). The hold
  failed, its audio was lost, and its "(transcription failed - see xhisper
  --log)" replaced the new dictation's "(recording...)" preedit, then ended
  it. With a warm server the window is the stop-to-text time (under a
  second); with a cold one it is several seconds.
  - Fix: a recording file per dictation (named by the start run's PID, say,
    in the private runtime directory), so a start can't touch one still
    being transcribed. It touches the stop (`PROCESS_PATTERN` finds
    pw-record by the path), `--watch` and the streaming session's
    `_replaced` check, `--cancel`, `keep_recording`, and the IBus service,
    which holds one dictation's preedit at a time.
  - Open: making sure those files don't outlive their dictation. Each run
    deletes its own file or keeps it as `last.wav`, but a killed run or a
    crash leaves one behind. The next start could sweep files whose run is
    gone (`kill -0` on the PID in the name), and the runtime directory is
    a tmpfs emptied at logout (`/tmp` lasts until reboot).
  - Simpler alternative: refuse a start, or show "(busy)", while a
    dictation is still transcribing.
- **Quiet microphones.** `is_silent` checks the whole recording's peak
  against -50 dBFS. Hex uses the same threshold, but after a quiet laptop
  microphone's dictations were discarded it also keeps a clip with a 180ms
  run 12 dB above the clip's own noise floor (never below -66 dBFS) once
  Silero confirms speech, and removes any DC offset before measuring. Not
  seen here.
- **Smaller ideas from Hex:** a formatting mode per application (by window
  class, which `focused_terminal` already reads), typing the last dictation
  again (`--last` only copies it), and a sound at a hold's release. For
  `media-while-dictating` (item 11): Hex's Duck (lower the output instead of
  muting it) and Labs › Only on speakers (leave other audio alone when the
  output is headphones, which the microphone doesn't hear).
- **Smaller idea from pi-voice:** a `microphone` setting (`pw-record
  --target`), so dictation can use another microphone than the system
  default; pi-voice's picker leaves out the monitor sources of outputs.
- **Left out on purpose:**
  - OpenAI-compatible LLM endpoints: Ollama covers our use.
  - Vocabulary as a Whisper prompt: `transcription-prompt` already exists
    (Parakeet biasing is item 13).
  - Typing each segment as you talk (Vocalinux's toggle mode): it splits
    sentences at pauses, and streaming at pauses already makes stop fast.
  - pi-voice's chunking for long recordings: past 40s it cuts at pauses
    into chunks of about 30s and decodes each once, cheaper than our
    repeated passes. Under 40s, the usual dictation, it decodes everything
    at the stop, where ours reuses the latest pass after a ~1s pause.
  - Spoken punctuation commands: Parakeet and the LLM handle punctuation.
  - Tray, settings GUI and history window.
  - Hex's meeting recording, screen annotation and double-tap lock (a tap
    already toggles).
