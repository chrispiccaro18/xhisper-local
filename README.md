<div align="center">
  <h1>xhisper <i>/ˈzɪspər/</i></h1>
  <img src="demo.gif" alt="xhisper demo" width="300">
  <br><br>
</div>

Dictation at cursor for Linux. Now with **local transcription** (Parakeet/Whisper) + **AI formatting** support - no API keys required!

**Original project by [imaginalnika](https://github.com/imaginalnika/xhisper)** - This fork adds local Whisper transcription and AI formatting.

**On a Mac?** There is a native menu bar app in [`macos/`](macos/README.md).

## Features

- 🎤 **Parakeet-first local transcription** — NVIDIA TDT 0.6B via onnx-asr: ~2x more accurate than whisper-base in English, punctuation & capitalization built in, fast on CPU (whisper remains a config-switch away)
- 🔥 **Model stays warm** — a background transcription server keeps Parakeet loaded between dictations (~5s → ~1s per transcription on a laptop CPU), loading while you speak and freeing its RAM after 5 idle minutes
- ⏩ **Transcribes while you speak** — the server transcribes long dictations at your pauses as you go: on a laptop CPU, 37–67s of speech is transcribed 0.05–0.9s after you stop instead of 2.2–2.8s
- 🧹 **Fast dictation cleanup** — optional [Spokenly cleanup-1](https://huggingface.co/spokenly/cleanup-1) pass (0.6B, ~0.1-0.3s) strips filler words, applies spoken corrections ("send it to Bob wait no Alice"), formats numbers, email and web addresses
- ⚡ **No heavyweight LLM for everyday dictation** — the 0.6B cleanup model handles standard text; a bigger Ollama model is only used for command and email modes
- 🧠 **AI-powered formatting** via local LLM (Ollama) for grammar, punctuation, and context-aware correction
- 🔧 **Smart modes**: Auto-detects commands, or manual modes for email/standard text
- 🕐 **Pause-safe long dictation** — thinking pauses never drop your words
- 🚀 **GPU acceleration** with CUDA support (whisper engine)
- 💻 **Works offline** after initial model download
- ⌨️ **Types at cursor** in any application — or, with `insert-method: ibus`, inserts the whole dictation at once through IBus, with no clipboard and no keystrokes
- ✍️ **Fits into your sentence** (`insert-method: ibus`) — spacing, the first word's capital and the final period adapt to the text around the cursor, so continuing a sentence no longer gives `I went to the store andThen we left.`

## Installation

### Dependencies

**Required** for every install:

| Dependency | Why |
|------------|-----|
| `pipewire` + `pw-record` | audio capture (`pipewire-bin` on Debian/Ubuntu, `pipewire-utils` on Fedora) |
| `wl-clipboard` (Wayland) or `xclip` (X11) | clipboard paste for non-ASCII characters — the script exits without one, and it is **not** in Ubuntu's default install |
| `bc` | timing entries in the log |
| `gcc`, `make`, `python3-pip` | build the typing daemon, install |

**Optional**, depending on what you use:

| Dependency | Needed for |
|------------|-----------|
| Ollama + `hf.co/spokenly/cleanup-1-gguf:Q8_0` (639 MB, ~1 GB RAM) | dictation cleanup of standard text — filler words, spoken corrections, numbers |
| Ollama + an instruct model (e.g., `gemma3:4b`) | `command` / `email` formatting modes only |
| `faster-whisper` (pip) | the `whisper` engine only |
| NVIDIA CUDA toolkit | GPU acceleration for the whisper engine (and optionally parakeet via `onnxruntime-gpu`) — Parakeet runs fast on CPU |
| `xprop` (`x11-utils`) | X11, `insert-method: type`: detects terminals, to paste non-ASCII text with Ctrl+Shift+V there |

<details>
<summary>Arch Linux / Manjaro</summary>
<pre><code>sudo pacman -S --needed pipewire wl-clipboard bc gcc make python-pip
# Optional (AI formatting): install ollama from https://ollama.com or AUR</code></pre>
</details>

<details>
<summary>Debian / Ubuntu / Pop!_OS</summary>
<pre><code>sudo apt update
sudo apt install pipewire pipewire-bin wl-clipboard bc gcc make python3-pip
# Optional (AI formatting): install Ollama from https://ollama.com
curl -fsSL https://ollama.com/install.sh | sh</code></pre>
</details>

<details>
<summary>Fedora / RHEL / AlmaLinux / Rocky</summary>
<pre><code>sudo dnf install -y pipewire pipewire-utils wl-clipboard bc gcc make python3-pip
# Optional (AI formatting): install ollama from https://ollama.com</code></pre>
</details>

Note: `ffmpeg` is **not** required — recording uses PipeWire's own WAV writer and both engines read WAV natively.

### Setup

1. **Give your user access to the keyboard devices.** xhisper types through the virtual keyboard `/dev/uinput`, and reads the keyboards in `/dev/input` to tell when you've let go of the shortcut. The `input` group gives access to the keyboards, and to `/dev/uinput` where it belongs to that group:
```sh
sudo usermod -aG input $USER
```
Then **log out and log back in** (restart is safer) for the group change to take effect.

Check by running:
```sh
groups              # should list input
ls -l /dev/uinput   # you need rw: through group input, or a "+" (an ACL for your user)
```
`/dev/uinput` isn't group `input` everywhere. On some systems a udev rule grants it to the logged-in user instead (`ls` shows a `+`; Steam's udev rules do this, for one). If it is root-only, add a rule and reboot:
```sh
echo 'KERNEL=="uinput", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"' | sudo tee /etc/udev/rules.d/99-uinput.rules
```
Reading the keyboards is optional: without it, xhisper uses the X server's key state on X11, and on Wayland assumes you let go within 350ms (see [Troubleshooting](#troubleshooting)).

2. **Install Python dependencies**:
```sh
# Parakeet engine (default) — onnxruntime is an extra since onnx-asr 0.12
pip3 install --break-system-packages 'onnx-asr[cpu]'

# If pip has no onnxruntime wheel for your Python yet (e.g. a just-released
# 3.15), install your distro's onnxruntime package instead, e.g. on Fedora:
#   sudo dnf install python3-onnxruntime

# Whisper engine (optional fallback)
pip3 install --break-system-packages faster-whisper
```

> **⚠️ Package break in onnx-asr ≥ 0.12 (affects reinstallers and fresh installs on any distro):** onnxruntime moved from a hard dependency to an optional *extra*. The old instruction — a bare `pip3 install onnx-asr` — now installs **no** onnxruntime, and dictation fails with `No module named 'onnxruntime'` even though onnx-asr looks installed.
>
> - **CPU setup:** use `'onnx-asr[cpu]'` as shown above (or your distro's onnxruntime package).
> - **GPU setup:** use the pinned `onnxruntime-gpu` command from the *Parakeet on GPU* section under Transcription Engine Settings — it satisfies onnx-asr and replaces the CPU onnxruntime package.
> - onnxruntime wheels also lag brand-new Python releases (there were none for 3.15 at its launch). If pip finds no wheel for your Python, CPU setups can fall back to a distro package; the GPU stack has no fallback and must wait for wheels — Parakeet stays fast on CPU meanwhile.

3. **Pull AI models** (both optional — xhisper works with no LLM at all):

Recommended: [Spokenly cleanup-1](https://huggingface.co/spokenly/cleanup-1), a 0.6B model built specifically for cleaning up dictated text — removes "um"/"uh", applies spoken corrections, formats numbers, email and web addresses, ~0.1-0.3s per dictation:
```sh
ollama pull hf.co/spokenly/cleanup-1-gguf:Q8_0   # 639 MB, one time
```
Enable it in step 5 by setting `cleanup-model : xhisper-cleanup-1` (the tuned alias is created automatically on first use — see [AI Formatting Settings](#ai-formatting-settings) for why the names differ).

For `command`/`email` formatting modes only (multi-GB instruct model):
```sh
ollama pull gemma3:4b
```

4. Clone the repository and install:
```sh
git clone https://github.com/wpbryant/xhisper-local.git
cd xhisper-local && make
sudo make install
```

5. Configure:
```sh
mkdir -p ~/.config/xhisper
cp default_xhisperrc ~/.config/xhisper/xhisperrc
nano ~/.config/xhisper/xhisperrc
```
Most defaults are fine. The two settings you may want to change:
- Dictation cleanup (after the step-3 pull): `cleanup-model : xhisper-cleanup-1`
- Command/email formatting: `post-process-model : gemma3:4b`

6. Set up keyboard shortcut (e.g., in COSMIC Settings → Keyboard → Custom Shortcuts):
```sh
xhisper                    # Auto mode (default)
xhisper --mode=command     # For terminal commands
xhisper --mode=email       # For email bodies
xhisper --mode=standard    # Plain text formatting
```

**Recommended shortcut:** `Alt+Shift+D` (avoids conflicts with browsers/editors)

---

## Usage

Tap your shortcut to start and again to stop, or hold it while you speak:
- **Tap** (released within half a second): starts recording and shows `(recording...)`. The next tap stops and transcribes (shows `(transcribing...)`), then types the result at your cursor; `xhisper --cancel` throws the recording away instead (see below). A `(formatting...)` step appears only when an AI pass actually applies (see the matrix below).
- **Hold**: records until you let go (and a fifth of a second more, so a last word still being said isn't cut), then transcribes the same way. A short sound plays when the hold is recognized; no `(recording...)` appears, because the shortcut's keys are down and hold the focus meanwhile. Needs key state (see Troubleshooting, "Holding the shortcut"); `hold-to-talk : off` makes every press a toggle, and `hold-sound : off` silences the sound.

**Which pipeline runs?** Engine, mode, and configured models combine like this (`cleanup-model` = the fast 0.6B cleanup pass, `post-process-model` = an instruct LLM like Gemma):

| Engine | Mode | Pipeline |
|--------|------|----------|
| `parakeet` | `auto` (prose) / `standard` | Parakeet → **cleanup-1** when `cleanup-model` is set (filler words, spoken corrections, numbers); otherwise Parakeet only — punctuation is built in, no LLM round trip (set `post-process-standard : on` to add the instruct-LLM pass anyway) |
| `parakeet` | `auto` (sounds like a command) | Parakeet → Gemma (command correction) |
| `parakeet` | `command` / `email` | Parakeet → Gemma |
| `whisper` | any | Whisper → cleanup-1 (standard text) or Gemma |

**View logs:**
```sh
xhisper --log
```

Every transcription is tagged with its engine (`Transcription [parakeet]` / `[whisper]`), and skips/failures are logged too.

**Get the last dictation back:**
```sh
xhisper --last
```

Copies the latest dictation's text to the clipboard and prints it, for one that went to the wrong window or didn't arrive. It's the text as dictated, before `type-ascii-punctuation`. Bind it to a second shortcut if you like: it never counts as a press of the dictation shortcut. The text is kept in your per-user runtime directory (`$XDG_RUNTIME_DIR`, cleared when you log out), and a `(no speech detected)` doesn't replace it.

**Hear the last recording:**
```sh
pw-play "$(xhisper --last-recording)"
```

`xhisper --last-recording` prints where the latest dictation's audio is kept (`$XDG_RUNTIME_DIR/xhisper-clipboard/last.wav`), so a dictation that came out wrong can be checked against what was recorded. Only the latest one is kept, readable only by you and cleared when you log out; silent and no-speech dictations replace it too.

**Cancel a dictation:**
```sh
xhisper --cancel
```

Stops the recording and throws it away: nothing is transcribed or typed, and the `(recording...)` goes away. Bind it to a shortcut of its own (`Alt+Shift+X`, say); like `--last`, it never counts as a press of the dictation shortcut. It's for tapped dictations: a held one ends when you let go. The cancelled audio isn't kept, so `--last-recording` still gives the dictation before it.

**Non-QWERTY layouts:**

For non-QWERTY layouts (e.g. Dvorak, International), set up an input switch key to QWERTY (e.g. rightalt). Then bind to:
```sh
xhisper --<your-input-switch-key>
```

**Available input switch keys:** `--leftalt`, `--rightalt`, `--leftctrl`, `--rightctrl`, `--leftshift`, `--rightshift`, `--super`

---

## Configuration

Configuration is read from `~/.config/xhisper/xhisperrc`:

### Transcription Engine Settings
| Setting | Description | Recommended |
|---------|-------------|-------------|
| `transcription-engine` | `parakeet` or `whisper` | `parakeet` (default) |
| `parakeet-model` | onnx-asr model name | `nemo-parakeet-tdt-0.6b-v2` |
| `parakeet-quantization` | `int8` (same accuracy, about half the memory, ~20% faster) or `none` (full precision) | `int8` (default) |
| `transcription-server` | Keep the parakeet model loaded between dictations (`on`/`off`) | `on` (default) |
| `transcription-server-idle` | Minutes without a dictation before the server frees the model; `0` = never | `5` (default) |
| `transcription-streaming` | Transcribe at your pauses while you speak, so long dictations have little left at stop (`on`/`off`, needs the server) | `on` (default) |

**Why Parakeet?** It's ~2x more accurate than whisper-base in English and outputs punctuated, capitalized text natively — so standard dictation skips the LLM formatting pass entirely (faster, no Gemma spin-up). Gemma is still used for `command` and `email` modes. Long recordings (>25s) are automatically segmented with Silero VAD so nothing after a thinking pause is lost. First use downloads ~660MB to `~/.cache/xhisper/parakeet`.

**Parakeet quantization:** by default the model runs at int8. On 73 LibriSpeech clips and 5 real dictations (Intel i5-12500H, CPU) its word error rate matched full precision (2.78% vs 2.87%), it took 981MB of RAM after loading instead of 2198MB, and it transcribed ~20% faster. An install that has only the full-precision files keeps using them while the int8 files download in the background, and switches at the next model load (for the server, its next start). Set `parakeet-quantization : none` for full precision; the same applies in reverse, with int8 in use until the full-precision files are downloaded.

**Parakeet models:** `nemo-parakeet-tdt-0.6b-v2` (English, best accuracy), `nemo-parakeet-tdt-0.6b-v3` (25 languages, auto-detects)

**Transcription server:** loading Parakeet and ONNX Runtime's slow first run cost ~5s per dictation, for under 1s of actual recognition. With `transcription-server : on` (the default), a background process keeps the model loaded and warmed up between dictations. It starts when you begin recording, so the first load overlaps with you speaking, and exits after `transcription-server-idle` minutes (default 5) without a dictation, freeing its RAM (~750MB with int8, also after long dictations: it hands back what a long one needed). If it is unavailable for any reason, xhisper falls back to the one-shot path; if it is only busy, xhisper waits for it. One-shot transcriptions run one at a time, each loading its own model. Measured on an Intel i5-12500H laptop (CPU only), from the second keypress to typed text with cleanup-1:

| | One-shot | Server |
|---|---|---|
| Server already loaded | 6.6s | 1.7s |
| First dictation, 7s of speaking | 6.6s | 2.6s |
| First dictation, 1.5s of speaking | 6.6s | 6.1s |

**Streaming:** with `transcription-streaming : on` (the default), the server follows the recording as pw-record writes it and transcribes at your pauses, so when you stop a long dictation most of it is already done. Pieces transcribed separately can get punctuated or lose a word where they meet, so it only cuts the audio where Parakeet ended a sentence that two passes in a row agree on, and it cuts nothing in the first 20s, so shorter dictations are transcribed whole. If nothing was said since the latest pass, which usually means you paused about a second before stopping, that pass is reused instead of transcribing again, at any length. On the i5-12500H laptop, dictations of 37-67s were transcribed 0.05-0.9s after the second keypress instead of 2.2-2.8s, and 6-14s ones in 0.05-0.3s instead of 0.6-1.3s when they ended with a pause of 1.5s or more, and with fewer punctuation slips than the >25s VAD path, which cuts every 20s even mid-word. The passes keep the CPU busy for about a fifth of the time you spend speaking. A recording in which the voice-activity detector never heard speech (a key click, a cough, room noise) isn't transcribed at all and shows `(no speech detected)`: given half a second of a click and room tone, Parakeet would type `Uh` or `Okay.`. Set `transcription-streaming : off` to transcribe only at stop.

**See the words while you record (`streaming-preedit`, on by default, with `insert-method : ibus`):** with streaming on, a tapped dictation's `(recording...)` is replaced by what the server has heard so far, updated at each pause of a second or more (after the first 2s): only its end, the last ~80 characters, between ellipses (`…heard so far …`), as underlined preedit text that is never part of the document. The words new in an update appear one at a time (80ms apart, all within 1.2s) rather than all at once; words a later pass heard differently change in place. It's a preview of the passes: the words can change at the stop, where the whole dictation is transcribed (or the last pass reused), cleaned up and inserted as usual. Nothing shows until your first pause, holds show none (the shortcut's keys keep IBus away from the field until you let go), and a typed status can't show it. The log's `transcribed …` line counts the updates (`N progress updates sent`). Set `streaming-preedit : off` to keep `(recording...)`.

The server logs to `xhisper --log` (lines tagged `server:`) and listens on a socket in `$XDG_RUNTIME_DIR/xhisper/` that only your user can reach. After upgrading xhisper, stop the old server with `xhisper_transcribe --stop-server`, or wait for it to time out.

**Fixing misheard words (`transcription-corrections`):** the ASR engines have no vocabulary biasing, so homophones get transcribed literally — e.g. "Claude" comes out as "clawed". A comma-separated `from=to` map fixes known mishears right after transcription, before cleanup runs:
```sh
transcription-corrections : clawed code=Claude Code,clawed=Claude
```
Matches are case-insensitive whole phrases, longest source first. Note the trade-off: literal uses of a mapped word are replaced too, so only map words you never dictate with their literal meaning.

**Filler words (`remove-fillers`, on by default):** um, umm, uh, uhh, erm, er and ah are dropped from English transcriptions (parakeet v2, or whisper with `model-language : en`) before corrections and cleanup run: "Um, send it." becomes "Send it." A filler's comma goes with it, and one that started a sentence passes its capital to the next word; "umbrella", "ER" and "uh-huh" are left alone. A transcription made only of fillers, counting mm and hmm ("Uh mm mm.", "Mm-mm-mm.", which Parakeet often makes up from a cough or throat clear), types `(no speech detected)` instead, so "Hmm." alone can't be dictated, though "Hmm, maybe" can. The log notes each removal (`Fillers removed: […] -> […]`). Set `remove-fillers : off` to keep them.

**Music and videos while dictating (`media-while-dictating`, off by default):** audio playing through your speakers is recorded with your voice, and speech or singing in it can end up in the text. `mute` mutes the output while recording; `pause` pauses the media players that are playing and resumes them when the recording stops, so your music picks up where it was. Only what xhisper changed is restored: an output that was muted already stays muted, and a player you stopped meanwhile stays stopped. A tap acts at once, a hold once it is recognized (after its sound). The log notes each change (`MEDIA paused …`, `MEDIA resumed …`). If xhisper is killed mid-dictation, the next dictation puts things back.

What `pause` can pause: apps that offer media controls over MPRIS, the ones your desktop's media keys and sound menu can pause: Firefox and Chrome (videos, web players), Spotify, VLC, Rhythmbox, mpv with its MPRIS plugin. Games and most other apps have none. So when something is still playing half a second after the players paused, `pause` mutes the output for the rest of the recording, as `mute` would (`MEDIA muted the output (…): <app> still playing` in the log); notifications are silent then too. It mutes the output, not just that app: the sound server remembers an app's mute, so an app that quit or opened a new stream mid-dictation could have stayed muted afterward. Telling what still plays needs `pactl` (pulseaudio-utils, or pipewire-pulse's); without it `pause` only pauses the players.

**Parakeet on GPU (optional):** Parakeet runs on CPU by default and is fast there. To run it on an NVIDIA GPU instead, set `model-device : cuda` and install the CUDA 12 build of onnxruntime plus the two libraries its CUDA provider needs:
```sh
pip3 install --break-system-packages 'onnxruntime-gpu==1.24.4' nvidia-curand-cu12 nvidia-cufft-cu12
```
`onnxruntime-gpu` **replaces** `onnxruntime`, and wheels ≥ 1.26 are built for CUDA 13, which won't load against the CUDA 12 libraries most stacks ship (the script fails loudly rather than silently falling back to CPU). There is also an `onnx-asr[gpu]` extra, but it pulls the newest onnxruntime-gpu — CUDA 13-built since 1.26 — so on a CUDA 12 stack use the pinned command above. GPU wheels lag new Python releases too: on a Python without a published wheel the GPU stack can't be pip-installed until one appears. Measured on an RTX 5070 Ti laptop: long VAD-segmented dictations get ~2.3× faster (80s clip: 6.7s → 2.9s), short dictations gain little (~2.1s → ~1.9s) because per-run model load dominates. The first GPU run takes ~40s one time (cuDNN kernel autotuning); later runs are fast. `auto` and `cpu` always stay on CPU.

### Whisper Settings (whisper engine only)
| Setting | Description | Recommended |
|---------|-------------|-------------|
| `model-name` | Whisper model size | `base` (best balance) |
| `model-device` | Device to use (both engines — for parakeet GPU see above) | `cuda` (GPU) or `cpu` |
| `model-language` | Language code | leave empty for auto |
| `transcription-prompt` | Context for accuracy | optional |
| `vad-min-silence-ms` | Pause length before VAD splits segments | `5000` |

**Available models:** `tiny`, `base`, `small`, `medium`, `large-v3`
- `tiny` - fastest, least accurate
- `base` - **recommended**, good speed/accuracy
- `small` - slower, better accuracy
- `medium` - much slower, very good accuracy
- `large-v3` - slowest, best accuracy

### AI Formatting Settings
| Setting | Description | Recommended |
|---------|-------------|-------------|
| `cleanup-model` | Ollama model for fast dictation cleanup of standard text | `xhisper-cleanup-1` (after pulling `hf.co/spokenly/cleanup-1-gguf:Q8_0`) |
| `post-process-model` | Ollama instruct model for command/email formatting | `gemma3:4b` |
| `post-process-mode` | Detection mode | `auto` |
| `post-process-standard` | AI pass for standard text (`auto`/`on`/`off`) | `auto` |
| `post-process-timeout` | Max seconds for formatting | `10` |

**Available modes:**
- `auto` - Detects context (commands vs text) automatically
- `standard` - Grammar, punctuation, capitalization
- `command` - Linux command syntax correction (e.g., "pseudo" → "sudo")
- `email` - Email body formatting with proper paragraph breaks

**Dictation cleanup (`cleanup-model`):** [Spokenly cleanup-1](https://huggingface.co/spokenly/cleanup-1) is a 0.6B model fine-tuned specifically for cleaning up dictated text. It runs on every standard-mode dictation, even on top of parakeet's built-in punctuation, and turns:

```
"um can you send that to bob wait no to alice by three pm tomorrow"
```
into:
```
"Can you send that to Alice by 3 pm tomorrow?"
```

What it does: strips filler words ("um", "uh"), applies spoken corrections ("to Bob wait no to Alice" → "to Alice"), formats numbers and dates ("three thousand five hundred dollars" → "$3,500"), writes spoken email/web addresses in their real forms ("john dot smith at gmail dot com" → `john.smith@gmail.com`), and adds punctuation and capitalization.

**Setup** — one download, one config line:
```sh
ollama pull hf.co/spokenly/cleanup-1-gguf:Q8_0    # 639 MB, one time
```
```sh
cleanup-model : xhisper-cleanup-1                 # in ~/.config/xhisper/xhisperrc
```
That's it — from the next dictation on, standard text goes through it (`post-process-standard : off` disables it again).

**Why two different model names?** You *pull* `hf.co/spokenly/cleanup-1-gguf:Q8_0` but *configure* `xhisper-cleanup-1`. The raw model's embedded prompt template ends in `"out: "` with a trailing space, which under greedy decoding makes it return empty output for many inputs — so on first use xhisper creates the `xhisper-cleanup-1` alias in Ollama with a fixed template, temperature 0, and a 4096-token context. Always configure the alias name; check `ollama list` after your first dictation to see it.

**Requirements and limits:**
- Ollama running locally; 639 MB disk, ~0.7-1.1 GB RAM while loaded
- xhisper loads the model when you start recording, so Ollama's 5-minute idle unload doesn't add ~1s to your next dictation (the same goes for `post-process-model` in `--mode=command`/`email`)
- Runs on CPU (~0.3s per sentence, needs AVX2 — any x86-64 CPU from ~2014 on) or GPU (~0.1s)
- Fully offline after the one-time download; Apache-2.0 licensed
- English is best; German, Spanish, French, Chinese, Russian and Japanese work at lower quality — if you dictate mainly in another language (e.g. with the multilingual `nemo-parakeet-tdt-0.6b-v3`), test before relying on it
- Not an instruct model — it cleans text but doesn't follow instructions, so `command`/`email` modes still use `post-process-model`
- On failure or timeout the raw transcription is pasted unchanged (see `xhisper --log`)

`post-process-standard` controls whether plain (non-command/email) text gets an AI pass: with `cleanup-model` set, `auto` runs the cheap cleanup pass (and `on` behaves the same); without it, `auto` skips the instruct LLM when the parakeet engine already punctuates (fastest) and `on` always formats (~1s+ extra per dictation). `off` never processes standard text. Command and email modes always use the instruct LLM.

### Text Insertion
- `insert-method`: `type` (default) or `ibus`

`type` presses one key per character through the virtual keyboard: about 10ms per character, and status messages like `(recording...)` typed and then deleted. Characters it can't type (non-ASCII, newlines) are pasted through the clipboard, a run at a time:
- Your clipboard is saved before the first paste and put back a second after the last, unless you copied something new meanwhile. A dictation that pastes within that second keeps the same saved clipboard, so the original still comes back. It is saved as text, or as a PNG image; anything else (copied files, say) is lost.
- In terminals (X11, detected with `xprop`) the paste is Ctrl+Shift+V, and newlines become spaces so a dictation can never run a command. `paste-shortcut` (`auto`, the default; `ctrl+v` or `ctrl+shift+v`) forces one for a terminal that isn't detected, or a terminal panel in an IDE. `ctrl+shift+v` also turns newlines into spaces.
- `type-ascii-punctuation` (default `on`) writes curly quotes, dashes, ellipses and special spaces as ASCII, so they are typed instead of pasted: `“it’s…”` becomes `"it's..."` and an em dash `--`. Set it to `off` to paste them as they are.

`ibus` inserts the whole dictation as one commit through an IBus input method, the way Chinese and Japanese typists enter text:
- Near-instant at any length, any Unicode, the clipboard is never touched, and terminals need no Ctrl+Shift+V. In terminals, newlines become spaces so a dictation can never run a command.
- Status messages appear at the cursor as *preedit* text (the underlined, not-yet-final text of input methods). They never enter the document, so there is nothing to delete and nothing left behind if a step fails.
- xhisper switches to its own input method only while a dictation runs, then restores yours. It passes every key through, so typing during a dictation works as usual.
- Where no IBus text field has focus (the desktop, or apps without IBus support such as the VS Code snap, which ships without GTK's IBus module), xhisper notices and types instead.

`smart-insert` (default `on`, `ibus` only) fits the dictation to the text around the cursor, which the focused field reports to IBus. Parakeet punctuates every dictation as a whole text, with a capital first word and a final period. So dictating `and then we left` after `I went to the store` gives ` and then we left.` instead of `And then we left.` glued to the previous word. Inserted before lowercase words, it drops the period. Only common words (`and`, `the`, `so`…) are lowercased: names, `I` and acronyms keep their capitals. Terminals and fields that don't report surrounding text are left as they are.

Where it works: GTK apps such as gedit. Chrome doesn't report surrounding text, so dictations there go in as they are; after the first one, xhisper stops waiting for it. Apps built against IBus older than 1.5.28 (Ubuntu 22.04 and Pop!_OS 22.04 ship 1.5.26) report the text only after something changed. So when you dictate right after typing, xhisper inserts the dictation, reads the text back, and replaces it with the fitted version within a few milliseconds: undo then takes two steps. With newer IBus it fits the text before inserting it.

Requirements: IBus running (the GNOME default) and PyGObject with the IBus typelib, e.g. `sudo apt install python3-gi gir1.2-ibus-1.0` on Debian/Ubuntu/Pop!_OS or `sudo dnf install python3-gobject ibus-libs` on Fedora. The service runs under the system Python, so a virtualenv for onnx-asr doesn't need these. Tested on Pop!_OS 22.04 (GNOME on X11, IBus 1.5.26) in gedit, GNOME Terminal and Chrome, plus the typing fallback in the VS Code snap. On IBus 1.5.27 and later, the focus check uses IBus's documented `focus-in-id` signal; that path is untested.

### Other Settings
- `silence-threshold`: Volume threshold for silence detection (dB, default -50)
- `non-ascii-*-delay`: Timing for Unicode character pasting

---

## Tested Setups

- Custom desktop with a Ryzen 9800X3D and an RTX 5080 (16GB), running Ubuntu 26.04 LTS
- ASUS ROG Zephyrus G14 laptop with an AMD CPU and an RTX 5070 Ti (12GB), running Fedora Workstation 44
- Alienware x14 laptop with an Intel CPU and an RTX 4050 (6GB), running Pop!_OS (COSMIC)

All NVIDIA GPUs; CPU brand matters little — the default Parakeet engine runs fast on any modern CPU and needs no GPU at all.

**Recommended configuration** (same on all of them):

| Component | Model/Setting | Notes |
|-----------|---------------|-------|
| Engine | `parakeet` | More accurate than whisper-base, punctuates natively |
| Parakeet model | `nemo-parakeet-tdt-0.6b-v2` | English, runs fast on CPU |
| Cleanup | `xhisper-cleanup-1` | 0.6B dictation cleanup for standard text, ~0.1-0.3s |
| Formatter | `gemma3:4b` | Used for command/email modes only |
| Mode | `auto` | Detects commands automatically |

This achieves ~1.5s end-to-end for standard dictation (transcription + the 0.6B cleanup pass), or ~1s transcription + Gemma formatting for command/email modes (beware cold Gemma loads: raise `post-process-timeout` if the first command-mode dictation falls back to raw text). Long dictation sessions with thinking pauses are safe: recordings over 25s are VAD-segmented so nothing said after a pause is dropped, and a timed-out formatting pass falls back to your raw transcription instead of pasting truncated text.

---

## Troubleshooting

**Terminal Applications**: on X11, xhisper pastes with Ctrl+Shift+V when the focused window is a terminal emulator (its window class names one: GNOME Terminal, Konsole, kitty, Alacritty, xterm…). That needs `xprop`; without it, on Wayland, or in a terminal it doesn't recognize, the paste is Ctrl+V, which terminals don't take: set `paste-shortcut : ctrl+shift+v`, or remap Ctrl+V to paste in your terminal's settings. Only text that can't be typed is pasted, so with `type-ascii-punctuation : on` most dictations need no paste at all. With `insert-method: ibus` there is no paste: the text arrives as one IBus commit.

**`insert-method: ibus` types instead**: `xhisper --log` says why (`no IBus text field has focus` or `input method unavailable`, with the service's own `ime:` lines). Check that IBus is running (`ibus engine` prints your input method) and that `/usr/bin/python3 -c "import gi; gi.require_version('IBus', '1.0')"` succeeds.

**GPU not detected**: Ensure NVIDIA drivers and CUDA toolkit are installed. Run `nvidia-smi` to verify.

**Formatting not working**: Ensure Ollama is running and the models are pulled (`ollama pull hf.co/spokenly/cleanup-1-gguf:Q8_0`, `ollama pull gemma3:4b`). For cleanup, `xhisper-cleanup-1` should appear in `ollama list` after your first dictation. A failed or timed-out pass falls back to your raw transcription — check `xhisper --log` for the reason.

**Keyboard shortcut conflicts**: Avoid `Ctrl+Space` or `Alt+Space` as they conflict with browsers. Use `Alt+Shift+D` or `Ctrl+Alt+D` instead.

**Holding the shortcut**: xhisper waits until you let go of the shortcut's keys before it types or inserts anything, for up to 2s. Keys typed while they are down would arrive combined with the shortcut's modifiers, or on X11 go to the shortcut instead of the app, and IBus sees no text field until then. It reads the key state from the keyboards (`/dev/input`, readable with the `input` group) or, on X11, from the X server; `xhisper --log` shows `KEYS released after …ms (evdev)` or `(x11)` when it waited. On Wayland without the `input` group it can't tell (the log says `no key state available`) and assumes you let go within 350ms of the press. Holding a press longer there can garble what it types meanwhile, and since the stop press deletes the 14 characters of `(recording...)`, text before the cursor can lose up to 14 characters if the status never appeared.

Holding the shortcut also makes the desktop repeat it, about 30 times a second after half a second. xhisper ignores those repeats for as long as you hold it (the log notes `PRESS held for …ms: ignored N key repeats`), so one press is one dictation however long it lasts: a hold records until you let go (`HOLD released after …ms`) and 200ms more (`HOLD stopped recording …ms after the release`), or with `hold-to-talk : off` it toggles once. Let go before pressing again: a press within a quarter of a second of the last repeat counts as one more. Without key state there is no hold-to-talk, and it treats the first second of a press as held.

**First words missing**: `xhisper --log` shows, for every dictation, when the microphone's audio began and which microphone it was: `REC audio from 140ms after xhisper started (in the file at 160ms): C922 Pro Stream Webcam Analog Stereo`. Words said before that time aren't recorded. PipeWire suspends a microphone after 5s unused, and waking it took ~140ms for a USB webcam (~220ms at the day's first dictation, with everything else starting too) and 55-80ms for a laptop's built-in microphone here; one used seconds before starts at once, and can even show a few ms before the start (its first buffer began earlier). The desktop's delay between your keypress and starting xhisper comes on top. Some built-in microphones start pinned at full scale after being idle, which the line flags as `; first 540ms stuck at full scale`: anything said in that time is lost.

**First run is slow**: Models download on first use and are cached in `~/.cache/xhisper/parakeet/` (Parakeet ~1GB), `~/.cache/huggingface/hub/` (Whisper) and `~/.ollama/models/` (Ollama). Pre-warm before your first dictation:
```sh
python3 -c "import onnx_asr, pathlib; onnx_asr.load_model('nemo-parakeet-tdt-0.6b-v2', pathlib.Path.home()/'.cache/xhisper/parakeet')"
```

---

## Changes from upstream

This is a fork of [xhisper](https://github.com/imaginalnika/xhisper) by [imaginalnika](https://github.com/imaginalnika). The original project used the Groq API for transcription. This fork adds:

- **Parakeet as the default transcription engine** (NVIDIA TDT 0.6B via onnx-asr) — ~2x more accurate than whisper-base in English, punctuates natively, runs fast on CPU; whisper remains available via `transcription-engine`
- **Fast dictation cleanup via [Spokenly cleanup-1](https://huggingface.co/spokenly/cleanup-1)** — a 0.6B model purpose-built for cleaning dictated text (filler words, spoken corrections, numbers, email/web addresses), ~0.1-0.3s per dictation; the script auto-creates a tuned Ollama alias with the correct prompt format and greedy decoding
- **LLM formatting only where it earns its latency** — an instruct LLM (e.g., Gemma) is reserved for command/email modes
- **Transcription server** — keeps Parakeet loaded and warmed up between dictations, loading while you speak
- **Streaming transcription** — the server transcribes at your pauses while you speak, cutting only at sentence ends two passes agree on, so long dictations have little left at stop
- **Text insertion through IBus** (`insert-method: ibus`) — the whole dictation as one input-method commit instead of key-by-key typing, with status messages as preedit text
- **Smart insertion** (`smart-insert`, with IBus) — fits spacing, capitalization and the final period to the text around the cursor
- **Hold-to-talk** — hold the shortcut while you speak and let go to stop; a quick tap still toggles (`hold-to-talk`)
- **Waits for the shortcut's release** — reads the key state (kernel or X11) instead of pausing a fixed time, so typing starts as soon as you let go, however long you hold the keys
- **Long-dictation safety** — VAD segmentation for long clips, tunable pause threshold (`vad-min-silence-ms`), and timeout-killed formatting falls back to raw text instead of truncating
- **Local Whisper transcription** via `faster-whisper` (no Groq API)
- **AI formatting** with local LLM support via Ollama
- **Smart mode detection** for commands vs text
- **Multiple formatting modes** (auto, standard, command, email)
- **GPU acceleration** for both transcription and formatting
- **Works completely offline** after model download

---

<p align="center">
  <em>Low complexity dictation for Linux with AI-powered formatting</em>
  <br><br>
  Forked from <a href="https://github.com/imaginalnika/xhisper">xhisper</a> by <a href="https://github.com/imaginalnika">imaginalnika</a>
</p>
