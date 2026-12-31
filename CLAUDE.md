# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

xhisper-local is a fork of [xhisper](https://github.com/imaginalnika/xhisper) by imaginalnika. It provides dictation at cursor for Linux using local Whisper transcription and AI-powered formatting.

**Key features:** Local transcription via Parakeet or Whisper (no API keys), AI formatting via Ollama, smart command detection, GPU acceleration, works offline.

The macOS version is a separate native Swift app in `macos/` (see `macos/README.md`); everything below is about the Linux version.

## Build & Install

```bash
# Install Python dependencies
pip3 install --break-system-packages 'onnx-asr[cpu]'  # parakeet engine (default); onnxruntime is an extra since onnx-asr 0.12 — a distro onnxruntime package satisfies it too
pip3 install --break-system-packages faster-whisper # whisper engine (optional)

# Build C binary
make

# Install system-wide
sudo make install

# Run from source (without installing)
./xhisper.sh --local
```

To use AI formatting, install Ollama and pull Gemma3:
```bash
curl -fsSL https://ollama.com/install.sh | sh
ollama pull gemma3:4b
```

## Architecture

### Components

1. **xhispertoold** (C daemon) - Virtual keyboard via Linux uinput, listens on abstract Unix socket `@xhisper_socket`
2. **xhispertool** (C client) - Communicates with daemon via socket; symlinked as `xhispertoold` for daemon mode. `wait-keys-released [MAX_MS]` runs without the daemon: it polls the key state until no key is held (kernel EVIOCGKEY if every /dev/input/event* is readable, i.e. the input group; else X11 XQueryKeymap via dlopen'd libX11, not under Wayland). Exit 0 released (stdout `<source> <ms>`), 3 still held at MAX_MS, 4 no key state — distinct from the client's 1/2 so an older binary reads as "no key state"
3. **xhisper_transcribe.py** (Python) - Transcription via faster-whisper (whisper engine) or onnx-asr (parakeet engine, default); `--engine` dispatch. For parakeet it can also run as a transcription server (`--serve`) that keeps a warmed-up model loaded, on a socket in `$XDG_RUNTIME_DIR/xhisper/`; `--use-server` transcribes through it and falls back to a one-shot run (a full backlog, EAGAIN, means busy: it waits instead; one-shot runs take turns on `oneshot.lock`, as each loads a model of ~1GB at int8, ~2.2GB at full precision). Parakeet sessions run without onnxruntime's CPU memory arena (`_session_options`), and the engine calls glibc's `malloc_trim` after every model run (`_release_memory`), so the server stays at ~750MB at int8: with the arena it kept its peak, 2049MB after two 67s dictations, for 3-5% less time. Parakeet loads at `--parakeet-quantization` (int8 by default); onnx-asr never downloads into an existing model directory, so when only the other precision's files are there (an fp32 install upgrading, or a switch to `none`) it loads those and starts a detached `--download-parakeet`, which fetches the requested files into `~/.cache/xhisper/parakeet-download/`, test-loads them, and moves them into the model directory (data files first) for the next load. With `--watch`, the server streams a recording: it follows the WAV while pw-record writes it and transcribes at pauses, cutting only at sentence ends two passes agree on (none before 20s), so less is left at stop. With `--watch-progress` (xhisper.sh adds it for `streaming-preedit` with ibus), each pass's text so far (cut parts + latest pass) goes to the IBus service's socket as `{"cmd": "progress"}`, fire and forget (`_send_ime_progress`), until the stop request. If no hop of the recording reached the Silero speech threshold (0.5), the stream returns empty text without running Parakeet, which otherwise makes up "Uh"/"Okay." from a click and room tone; speech scored 0.996+ even for 0.3s of one word, non-speech 0.33 at most
4. **xhisper_ime.py** (Python) - IBus input method for `insert-method: ibus`. `--serve` runs a service (PyGObject; started under the system Python since the xhisper venv usually lacks `gi`) that registers a pass-through engine at runtime, activates it only during a dictation, shows statuses as preedit and commits the final text in one go; socket in `$XDG_RUNTIME_DIR/xhisper/`. `begin --progress` (a tap with `streaming-preedit`) lets the server's `progress` requests replace the status with `progress_text` (the last PROGRESS_MAX_CHARS=80 characters from a word start, after "…", and PROGRESS_MORE " …" after it). `show_progress` shows at once the words an update shares with what is shown (`_same_word`: ignoring case and punctuation, so they change in place) and reveals the rest one at a time on a GLib timeout (PROGRESS_WORD_MS=80 apart, within PROGRESS_REVEAL_MAX_MS=1200, at most the last 20 words); any `status`, `finish`/commit or `end` turns that off, so a late pass can't replace "(transcribing...)". The client commands (`begin`/`status`/`finish`/`end`) need only the standard library
5. **xhisper.sh** (Bash) - Main orchestrator: recording, transcription, AI formatting, typing

### Data Flow

```
User presses hotkey → xhisper.sh toggles recording state (a held shortcut
  repeats ~30/s: a run that finds the press lock taken is a key repeat and
  exits; see hold_press_lock)
  ├─ First press: start the transcription server if not running (parakeet,
  │  transcription-server on), have it follow the recording (transcription-
  │  streaming on), and preload the Ollama model post-processing will
  │  likely use → pw-record starts → press_is_hold: shortcut still down
  │  500ms after the press (hold-to-talk on, key state available)?
  │  ├─ Tap: types "(recording...)" (insert-method ibus: shows it as
  │  │  preedit instead, unless no IBus text field has focus)
  │  └─ Hold (hold_dictation): plays hold-sound, waits for the release
  │     (wait-keys-released, up to 5 min), records 200ms more
  │     (HOLD_TAIL_MS; the preedit status begins meanwhile), stops
  │     pw-record and runs finish_dictation itself; nothing was typed, so
  │     no 14 backspaces
  └─ Second press: kill pw-record → finish_dictation: check silence
      ├─ Silent: type "(no sound detected)", exit
      └─ Not silent:
          ├─ transcribe via parakeet (default; through the server when on)
          │  or faster-whisper
          ├─ no text: "(no speech detected)" if the engine exited 0 (noise
          │  that passed the silence check; with streaming, the VAD heard
          │  no speech and Parakeet didn't run; with remove-fillers, only
          │  fillers), "(transcription failed -
          │  see xhisper --log)" if it exited non-zero; exit
          ├─ standard text: cleanup model if cleanup-model set (native
          │  "text:..." prompt; the tuned alias appends the "\nout:" marker),
          │  else instruct LLM per post-process-standard
          ├─ command/email text: instruct LLM (post-process-model)
          └─ type result via daemon (insert-method ibus: commit it via
             xhisper_ime; type only if no IBus text field has focus, or
             if the statuses were typed)
```

At every start, `log_first_audio` (background, python stdlib) logs `REC audio from Nms after xhisper started (in the file at Mms): <source>`: when pw-record's first sample was captured (seen in the file, less the audio's length), from SCRIPT_START_US, and the default source's `node.description` (the built-in mic's `node.nick`, "ALC289 Analog", is also the speakers'). A start pinned at full scale (|x| >= 32000 from the first sample, read up to 1s) adds `; first Nms stuck at full scale`. It gives up 2s after the start (`REC no audio within 2s`).

### Character Input

- **ASCII (32-126)**: Typed directly via uinput keycodes (US QWERTY layout)
- **Anything else** (non-ASCII, newlines, tabs): pasted through the clipboard (wl-clipboard or xclip, behind the `clip_*` functions in xhisper.sh), one run of such characters per paste. `type_text` saves the clipboard before the first paste (text, else PNG) into `$XDG_RUNTIME_DIR/xhisper-clipboard/` (data, type, owner) and a background subshell restores it 1s after the last, unless the clipboard no longer holds the pasted text (the user copied something). A paste while another restore is pending (owner under 5s old) takes over that restore (rewrites owner) instead of saving the previous dictation as the clipboard; the older restore then exits. On X11, `focused_terminal` (xprop, the active window's WM_CLASS) picks `xhispertool paste-terminal` (Ctrl+Shift+V), and newlines become spaces there, as with ibus; `paste-shortcut` (auto, ctrl+v, ctrl+shift+v) can force either. `type-ascii-punctuation` (default on) first maps curly quotes, dashes (em dash → `--`), ellipses and special spaces to ASCII so they are typed
- The daemon is restarted when `/proc/PID/exe` is no longer the installed `xhispertoold` and its content differs (`make install` writes a new copy even of an unchanged binary, so the inode alone would restart it after every install): an old daemon ignores commands it doesn't know

The `ascii2keycode_map` in xhispertool.c maps ASCII to Linux keycodes.

With `insert-method: ibus`, the final text is one IBus commit (any Unicode, no clipboard; newlines become spaces when the field's input purpose is terminal). Focus check: IBus attaches the engine to an internal placeholder context when no app text field has focus and drops commits there. IBus >= 1.5.27 reports it via `focus-in-id` client "fake"; older IBus only via the placeholder's path, `InputContext_1` (an implementation detail). The hotkey's key grab moves IBus focus to the placeholder until the keys are released (GTK counts NotifyGrab as focus-out), so xhisper.sh calls `begin`/`finish` only after `wait_for_key_release`, with `--focus-wait-until` 150ms later for the focus to come back (~30ms measured); `xhisper_ime.py start` warms the service meanwhile. One channel per dictation: if the statuses were typed, the text is typed too — a commit overtakes the typed backspaces still erasing the status, which then eat the end of the text. `wait_for_key_release` (once per press) waits for the real release via `xhispertool wait-keys-released`, up to 2s; without key state (Wayland without the input group) it falls back to 350ms after the keypress, and a press held longer can still type into the grab — the typed status lost or garbled, its 14 backspaces at stop eating text before the cursor (README Troubleshooting, "Holding the shortcut"). Key repeats of a held shortcut re-run xhisper; before anything else, each run tries `flock -n` on `$XDG_RUNTIME_DIR/xhisper.press`. The press that gets it hands it to a background `hold_press_lock` (key release, capped at 2s, or 1s without key state; then until no repeat for 250ms, and until a hold's release tail has stopped the recording: `xhisper.tail` holds a deadline, removed at the stop) and closes its own fd, so pw-record and the services don't inherit the lock; repeats append their start time to `xhisper.repeats` and exit. `xhisper --cancel` (`cancel_dictation`) skips the lock, as it isn't a press of the dictation shortcut: it stops pw-record, deletes the recording (the streaming session then ends untranscribed, `_replaced`: "recording abandoned"), and deletes a typed status (14 backspaces) or ends the preedit (`xhisper_ime end`, also when the status file isn't written yet). It refuses a hold, whose release tail would go on to transcribe the deleted file. Unguarded, holding the shortcut toggled hundreds of dictations whose one-shot transcriptions exhausted 32GB RAM + swap. When a runtime-registered component goes away, ibus-daemon unsets an installed global engine (it only checks runtime-registered engines), so the service restores the user's engine after it exits (detached helper) and on its next start after a crash.

## Configuration

Location: `~/.config/xhisper/xhisperrc` (or `$XDG_CONFIG_HOME/xhisper/xhisperrc`)

Key settings:
- `transcription-engine`: parakeet (default) or whisper
- `parakeet-model`: onnx-asr model (nemo-parakeet-tdt-0.6b-v2 = English, v3 = multilingual)
- `parakeet-quantization`: int8 (default) or none (full precision). int8: same WER (2.78% vs 2.87% on 73 LibriSpeech clips), 981MB resident after load instead of 2198MB, ~20% faster on CPU. An install with only the other precision's files uses them while the requested ones download in the background (see component 3)
- `transcription-server`: on (default) or off — keep the parakeet model loaded between dictations; started at record time, falls back to one-shot
- `transcription-server-idle`: minutes without a dictation before the server exits (default 5; 0 = never)
- `transcription-streaming`: on (default) or off — the server transcribes at pauses during recording, so long dictations have little left at stop, and any dictation that ends with a ~1s pause reuses the latest pass (near-instant); needs the server
- `streaming-preedit`: on (default) or off — with streaming and `insert-method: ibus`, a tap dictation's preedit shows the end of the text heard so far, updated at each streaming pass, in place of "(recording...)"
- `model-name`: Whisper size (tiny, base, small, medium, large-v3) — whisper engine only
- `model-device`: auto, cpu, or cuda — whisper always; parakeet stays on CPU for auto/cpu and uses the GPU for cuda via onnxruntime-gpu (pin `==1.24.4`, the last CUDA 12 build; wheels ≥ 1.26 need CUDA 13), plus `nvidia-curand-cu12 nvidia-cufft-cu12`
- `remove-fillers`: on (default) or off — `--remove-fillers` drops um, umm, uh, uhh, erm, er, ah from English transcriptions (parakeet v2 and the other English-only parakeet models, or whisper with `model-language: en`), with Hex's rules (a filler's comma goes with it, a capitalized one passes its capital on); a transcription made only of fillers, counting mm/hmm and identical repeats ("Mm-mm-mm"), comes back empty, so "(no speech detected)". Applied in `xhisper_transcribe.py`'s `main` to the final text of any path, before `transcription-corrections`
- `transcription-corrections`: comma-separated from=to phrase map applied to raw transcriptions (ASR mishear fixups, e.g. `clawed code=Claude Code,clawed=Claude`); case-insensitive whole-phrase, longest source first
- `vad-min-silence-ms`: pause length before whisper VAD splits (default 5000)
- `post-process-model`: Ollama instruct model (e.g., gemma3:4b); used for command/email modes, and for standard text per the next two keys
- `cleanup-model`: Ollama model for fast dictation cleanup of standard text — Spokenly cleanup-1 (`xhisper-cleanup-1` alias, auto-created from the `hf.co/spokenly/cleanup-1-gguf:Q8_0` pull with the correct prompt format and greedy decoding). When set, standard text goes through it and `post-process-model` only serves command/email modes
- `post-process-standard`: AI pass for standard text — auto (run cleanup model if set, else skip when parakeet punctuates; default), on (always), off (never; command/email unaffected)
- `post-process-mode`: auto, standard, command, email
- `post-process-timeout`: Max seconds for LLM formatting (on timeout the raw transcription is kept)
- `type-ascii-punctuation`: on (default) or off — when typing, write typographic punctuation as ASCII so it is typed, not pasted
- `paste-shortcut`: auto (default; Ctrl+Shift+V and newlines as spaces in a detected terminal), ctrl+v or ctrl+shift+v — how typing pastes what it can't type
- `hold-to-talk`: on (default) or off — a shortcut held past 500ms records until released; a tap toggles. `hold-sound`: on (default) or off — a short sound (freedesktop audio-volume-change, via pw-play/paplay) when a hold is recognized, since no status can show while the keys are down
- `media-while-dictating`: off (default), mute or pause — `quiet_media` mutes the default output (wpctl, else pactl; unless already muted) or pauses the MPRIS players reporting Playing (dbus-send) and then, if any output stream is still uncorked and unmuted (`playing_apps`, pactl list sink-inputs; waits up to MEDIA_CORK_WAIT_MS=500 for paused players' streams to cork), mutes the output too: games and most apps have no MPRIS player. Never a single stream: the sound server restores a stream's mute per app (tested on WirePlumber 0.4.17: an app's next stream started muted), so an app that quit or opened a stream mid-dictation would stay muted. All this runs in the background once a tap is known, or after a hold's sound (played in the foreground there, so the mute can't cut it off). Each change is appended to `$XDG_RUNTIME_DIR/xhisper.media` as it is made; `restore_media` claims the file by renaming it (so two restorers never undo one twice) and unmutes, or plays a player only if it is still Paused. `stop_recording` restores (so a stop, a hold's end and `--cancel` do), as does the start run after its `wait`, and the next start undoes a file a killed run left; `quiet_media` restores itself if the recorder stopped before it wrote the file
- `insert-method`: type (default; key by key via uinput) or ibus (one IBus commit, statuses as preedit, typing fallback where no IBus text field has focus; needs python3-gi + gir1.2-ibus-1.0)
- `smart-insert`: on (default) or off, ibus only — `fit_to_context` in xhisper_ime.py adjusts spacing, first-word case and the final period to the IBus surrounding text. At commit it asks the field (RequireSurroundingText plus a hide/show of the preedit, a GTK trigger point) and fits first if a fresh answer comes within 40ms (IBus >= 1.5.28 clients always answer). Older clients send only changed text, so otherwise it commits as is and fits from the update sent after the commit (delete_surrounding_text + commit). Terminals are skipped; fields that never answer (Chrome) are remembered per context path

## Command Line Options

```
xhisper                  # Toggle recording (auto mode)
xhisper --local          # Run from build dir
xhisper --log            # Show log
xhisper --last           # Copy the latest dictation's text to the clipboard (and print it)
xhisper --last-recording # Print the path of the latest dictation's audio
xhisper --cancel         # Discard the recording in progress: nothing transcribed or typed
xhisper --mode=command   # Force command mode
xhisper --mode=email     # Force email mode
xhisper --mode=standard  # Force standard text mode
xhisper --rightalt       # Use right alt as input switch (non-QWERTY layouts)
```

## AI Formatting Modes

- **auto**: Detects commands vs text automatically (checks for sudo, apt, git, etc.)
- **standard**: Grammar, punctuation, capitalization
- **command**: Linux command syntax correction (e.g., "pseudo" → "sudo")
- **email**: Email body formatting with paragraph breaks (no subject/salutation added)

## Environment

- `/dev/uinput` must be writable by the user (the `input` group where udev gives it that group; on Pop!_OS 22.04 a uaccess ACL from Steam's udev rule grants it). The `input` group also makes /dev/input/event* readable, which `wait-keys-released` needs on Wayland
- Requires CUDA toolkit for GPU acceleration
- Models cached in `~/.cache/xhisper/parakeet/` (Parakeet — local dir, not the HF blob cache, to avoid ONNX external-data path errors; full-precision and int8 files sit side by side, onnx-asr picks them by exact name), `~/.cache/huggingface/hub/` (Whisper) and `~/.ollama/models/` (Ollama)
- Log: `/tmp/xhisper.log`
- Latest recording: `$XDG_RUNTIME_DIR/xhisper-clipboard/last.wav` (`keep_recording` moves it there once transcribed, or at a silent exit; only the file `finish_dictation` opened at the stop, so a dictation started meanwhile keeps its own)
- Daemon log: `/tmp/xhispertoold.log`

## Testing

Test transcription standalone:
```bash
python3 xhisper_transcribe.py recording.wav --engine parakeet
python3 xhisper_transcribe.py recording.wav --engine whisper --model base --device cuda
```

Test AI formatting:
```bash
echo "fix this text" | ollama run gemma3:4b "Fix grammar. Output only text."
```
