#!/bin/bash

# When the hotkey fired, near enough: see wait_for_key_release
SCRIPT_START_US=$(date +%s%6N)

# xhisper v2.0
# Dictate anywhere in Linux. Transcription at your cursor.
# - Transcription via local Whisper models (faster-whisper)

# Configuration (see default_xhisperrc or ~/.config/xhisper/xhisperrc):
# - transcription-engine : parakeet or whisper (default parakeet)
# - parakeet-model : onnx-asr model for the parakeet engine
# - parakeet-quantization : int8 (default) or none (full precision). int8 has
#   the same accuracy in about half the memory and is ~20% faster. An install
#   with only the other precision's files keeps using them while the ones set
#   here download in the background, and switches at the next model load.
# - transcription-server : on or off (default on, parakeet only). Keeps the
#   model loaded and warmed up between dictations (~1s instead of ~5s per
#   transcription on a laptop CPU); started when recording begins so the load
#   overlaps with speaking. Falls back to a one-shot run if unavailable.
# - transcription-server-idle : minutes without a dictation before the server
#   exits and frees the model's memory (~1GB int8, ~2.2GB full precision;
#   default 5; 0 = never)
# - transcription-streaming : on or off (default on, needs the server). The
#   server transcribes at pauses while you speak, so a long dictation has
#   little left to transcribe at stop. Dictations under 20s are transcribed
#   whole; if you pause ~1s before stopping, that is already done too.
# - streaming-preedit : on (default) or off, with streaming and insert-method
#   ibus. While you record, a tap dictation's preedit shows the end of what
#   was heard so far, updated at your pauses, in place of "(recording...)".
# - model-name : Whisper model size (tiny, base, small, medium, large-v3)
# - model-device : Device to use (auto, cpu, cuda). whisper: auto detects
#   CUDA. parakeet: auto/cpu run on CPU (default, fast); cuda runs on the
#   GPU via onnxruntime-gpu (which replaces onnxruntime)
# - model-language : Language code for faster/more accurate transcription (e.g., en)
# - transcription-prompt : context words for better Whisper accuracy
# - vad-min-silence-ms : silence before the whisper VAD splits segments (whisper only)
# - silence-threshold : max volume in dB to consider silent (e.g., -50)
# - silence-percentage : percentage of recording that must be silent (e.g., 95)
# - non-ascii-initial-delay : sleep after first non-ASCII paste (seconds)
# - non-ascii-default-delay : sleep after subsequent non-ASCII pastes (seconds)
# - transcription-corrections : comma-separated from=to phrase corrections
#   applied to the raw transcription (the ASR cannot be vocabulary-biased, so
#   words it mishears — e.g. "Claude" heard as "clawed" — are fixed here).
#   Case-insensitive whole-phrase matches, longest source first:
#     transcription-corrections : clawed code=Claude Code,clawed=Claude
# - remove-fillers : on (default) or off - drop um, uh, er, ah from English
#   transcriptions; one made only of fillers (mm, hmm too) is no speech
# - post-process-standard : LLM pass for standard text - auto (skip when
#   parakeet already punctuates), on (always), off (never; command/email
#   modes are unaffected and always use the LLM)
# - cleanup-model : Ollama model for fast dictation cleanup of standard text
#   (filler words, spoken corrections, numbers), e.g. Spokenly cleanup-1.
#   When set it replaces the LLM for standard text (see post-process-standard);
#   post-process-model then only serves command/email modes.
# - insert-method : type (default) or ibus. type: key by key through the
#   uinput daemon (~10ms per character; non-ASCII pasted through the
#   clipboard, which is restored after, with Ctrl+Shift+V in terminals). ibus:
#   the whole text as one commit through xhisper's IBus input method, with
#   status messages shown as preedit text that never enters the document;
#   falls back to typing where no IBus text field has focus. See
#   xhisper_ime.py.
# - smart-insert : on (default) or off, insert-method ibus only. Fits the
#   dictation to the text around the cursor: a leading space after a word,
#   a lowercase first word mid-sentence (common words only, never names),
#   no period before the words that follow.
# - type-ascii-punctuation : on (default) or off. When typing, write curly
#   quotes, dashes, ellipses and special spaces as ASCII ("--" for an em
#   dash), so they are typed instead of pasted through the clipboard.
# - paste-shortcut : auto (default), ctrl+v or ctrl+shift+v. How typing
#   pastes what it can't type. auto: Ctrl+Shift+V with newlines as spaces in
#   a terminal (X11, detected with xprop), else Ctrl+V. The other two force
#   one, for a terminal auto misses or a terminal panel in an IDE.
# - hold-to-talk : on (default) or off. on: a shortcut still held 500ms after
#   the press records until it is released; a quicker tap toggles as before.
#   Needs key state (X11, or Wayland with the input group); without it,
#   toggle only. A held dictation shows no "(recording...)": the shortcut's
#   keys are down and hold the focus. hold-sound (on, default) plays a short
#   sound instead when the hold is recognized.
# - media-while-dictating : off (default), mute or pause. Keeps music and
#   videos out of the recording: mute mutes the output while recording,
#   pause pauses the media players that are playing (MPRIS: most players
#   and browsers). The stop restores only what xhisper changed.
# Note: model-language, transcription-prompt, and vad-min-silence-ms apply to
# the whisper engine only; parakeet v2 is English-only, v3 auto-detects.

# Requirements:
# - pipewire with pw-record (pipewire-bin on Debian/Ubuntu, pipewire-utils on Fedora)
# - wl-clipboard (Wayland) or xclip (X11) — required, non-ASCII is pasted via clipboard
# - xprop (x11-utils), optional: detects terminals on X11 to paste with Ctrl+Shift+V
# - bc (timing in the log)
# - Python 3 with onnx-asr (parakeet engine) and/or faster-whisper (whisper engine)
# - make to build, sudo make install to install
# Optional: ollama for command/email formatting and/or dictation cleanup
#   (see cleanup-model below); CUDA toolkit for whisper on GPU; IBus with
#   python3-gi and gir1.2-ibus-1.0 for insert-method ibus

# Parse command-line arguments
LOCAL_MODE=0
LAST_MODE=0
LAST_RECORDING_MODE=0
CANCEL_MODE=0
WRAP_KEY=""
POST_PROCESS_MODE=""  # Empty = use config/default
for arg in "$@"; do
  case "$arg" in
    --local)
      LOCAL_MODE=1
      ;;
    --log)
      if [ -f "/tmp/xhisper.log" ]; then
        cat /tmp/xhisper.log
      else
        echo "No log file found at /tmp/xhisper.log" >&2
      fi
      exit 0
      ;;
    --last)
      LAST_MODE=1
      ;;
    --last-recording)
      LAST_RECORDING_MODE=1
      ;;
    --cancel)
      CANCEL_MODE=1
      ;;
    --mode=*)
      POST_PROCESS_MODE="${arg#--mode=}"
      ;;
    --leftalt|--rightalt|--leftctrl|--rightctrl|--leftshift|--rightshift|--super)
      if [ -n "$WRAP_KEY" ]; then
        echo "Error: Multiple wrap keys not yet supported" >&2
        exit 1
      fi
      WRAP_KEY="${arg#--}"
      ;;
    *)
      echo "Error: Unknown option '$arg'" >&2
      echo "Usage: xhisper [--local] [--log] [--last] [--last-recording] [--cancel] [--mode=auto|standard|command|email] [--leftalt|--rightalt|--leftctrl|--rightctrl|--leftshift|--rightshift|--super]" >&2
      exit 1
      ;;
  esac
done

# Set binary paths based on local mode
if [ "$LOCAL_MODE" -eq 1 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  XHISPERTOOL="$SCRIPT_DIR/xhispertool"
  XHISPERTOOLD="$SCRIPT_DIR/xhispertoold"
else
  XHISPERTOOL="xhispertool"
  XHISPERTOOLD="xhispertoold"
fi

RECORDING="/tmp/xhisper.wav"
LOGFILE="/tmp/xhisper.log"
PROCESS_PATTERN="pw-record.*$RECORDING"
# How the start press showed "(recording...)": "ime" (preedit) or "type"
# (typed, so the stop press deletes it)
STATUS_MODE_FILE="/tmp/xhisper.status-mode"

# Default configuration
transcription_engine="parakeet"
parakeet_model="nemo-parakeet-tdt-0.6b-v2"
parakeet_quantization="int8"
transcription_server="on"
transcription_server_idle=5
transcription_streaming="on"
streaming_preedit="on"
model_name="base"
model_device="auto"
model_language=""
transcription_prompt=""
vad_min_silence_ms=5000
silence_threshold=-50
silence_percentage=95
non_ascii_initial_delay=0.1
non_ascii_default_delay=0.025
post_process_model=""
transcription_corrections=""
remove_fillers="on"
cleanup_model=""
post_process_timeout=10
post_process_mode="auto"
post_process_standard="auto"
insert_method="type"
smart_insert="on"
type_ascii_punctuation="on"
paste_shortcut="auto"
hold_to_talk="on"
hold_sound="on"
media_while_dictating="off"

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/xhisper/xhisperrc"

if [ -f "$CONFIG_FILE" ]; then
  while IFS=: read -r key value || [ -n "$key" ]; do
    # Skip comments and empty lines
    [[ "$key" =~ ^[[:space:]]*# ]] && continue
    [[ -z "$key" ]] && continue
    # Drop an inline comment ("key : value # note"), which used to end up
    # in the value. A "#" inside a quoted value, or one not preceded by
    # whitespace ("C#"), is kept.
    if [[ "$value" =~ ^[[:space:]]*\" ]]; then
      [[ "$value" == *\"*\"* ]] && value="${value%\"*}\""  # cut after the closing quote
    else
      value="${value%%[[:space:]]#*}"
    fi

    # Trim whitespace, then one pair of surrounding quotes from the value.
    # Parameter expansion, not echo | sed: two subshells per line added
    # ~0.1s to every keypress.
    key="${key#"${key%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    value="${value#\"}"
    value="${value%\"}"

    case "$key" in
      transcription-engine) transcription_engine="$value" ;;
      parakeet-model) parakeet_model="$value" ;;
      parakeet-quantization) parakeet_quantization="$value" ;;
      transcription-server) transcription_server="$value" ;;
      transcription-server-idle) transcription_server_idle="$value" ;;
      transcription-streaming) transcription_streaming="$value" ;;
      streaming-preedit) streaming_preedit="$value" ;;
      model-name) model_name="$value" ;;
      model-device) model_device="$value" ;;
      model-language) model_language="$value" ;;
      transcription-prompt) transcription_prompt="$value" ;;
      transcription-corrections) transcription_corrections="$value" ;;
      remove-fillers) remove_fillers="$value" ;;
      vad-min-silence-ms) vad_min_silence_ms="$value" ;;
      silence-threshold) silence_threshold="$value" ;;
      silence-percentage) silence_percentage="$value" ;;
      non-ascii-initial-delay) non_ascii_initial_delay="$value" ;;
      non-ascii-default-delay) non_ascii_default_delay="$value" ;;
      post-process-model) post_process_model="$value" ;;
      cleanup-model) cleanup_model="$value" ;;
      post-process-timeout) post_process_timeout="$value" ;;
      post-process-mode) post_process_mode="$value" ;;
      post-process-standard) post_process_standard="$value" ;;
      insert-method) insert_method="$value" ;;
      smart-insert) smart_insert="$value" ;;
      type-ascii-punctuation) type_ascii_punctuation="$value" ;;
      paste-shortcut) paste_shortcut="$value" ;;
      hold-to-talk) hold_to_talk="$value" ;;
      hold-sound) hold_sound="$value" ;;
      media-while-dictating) media_while_dictating="$value" ;;
    esac
  done < "$CONFIG_FILE"
fi

# Command-line mode overrides config
[ -n "$POST_PROCESS_MODE" ] && post_process_mode="$POST_PROCESS_MODE"

# Detect clipboard tool. clip_copy sets the clipboard to its input,
# clip_types lists what it holds (empty if nothing), clip_read prints it as
# one type, clip_write sets it from a file. Functions for both tools: X11's
# copy was once a function called as "$CLIP_COPY", an unset variable, so on
# X11 every paste pasted whatever the clipboard already held. The setters
# leave a process behind that serves the clipboard; it gets no stdout or
# stderr, which a caller may read to EOF.
if command -v wl-copy &> /dev/null; then
    clip_copy() { wl-copy > /dev/null 2>&1; }
    clip_types() { timeout 1 wl-paste --list-types 2>/dev/null; }
    clip_read() { timeout 1 wl-paste --no-newline --type "$1" 2>/dev/null; }
    clip_write() { wl-copy --type "$1" < "$2" > /dev/null 2>&1; }
    clip_clear() { wl-copy --clear > /dev/null 2>&1; }
elif command -v xclip &> /dev/null; then
    clip_copy() { xclip -selection clipboard > /dev/null 2>&1; }
    clip_types() { timeout 1 xclip -selection clipboard -o -t TARGETS 2>/dev/null; }
    clip_read() { timeout 1 xclip -selection clipboard -o -t "$1" 2>/dev/null; }
    clip_write() { xclip -selection clipboard -t "$1" -i "$2" > /dev/null 2>&1; }
    clip_clear() { xclip -selection clipboard -i /dev/null > /dev/null 2>&1; }
else
    echo "Error: No clipboard tool found. Install wl-clipboard or xclip." >&2
    exit 1
fi

# A private directory for the clipboard. The saved clipboard waiting to be
# restored: data (the content), type (the type to restore it as: "-" for
# an empty clipboard, empty if it can't be restored) and owner (the restore
# that will put it back, and when it was taken). A paste during another
# dictation's restore delay takes over that restore instead of saving the
# clipboard again, which by then holds the previous dictation. And last:
# the latest dictation's text, for xhisper --last, and last.wav: its audio
# (see keep_recording), for xhisper --last-recording.
CLIP_DIR="${XDG_RUNTIME_DIR:-/tmp}/xhisper-clipboard"
LAST_RECORDING="$CLIP_DIR/last.wav"
CLIP_PENDING_MAX_S=5  # an owner older than this is left over from a crash

clip_dir_ok() {
  mkdir -p -m 700 "$CLIP_DIR" 2>/dev/null
  [ -d "$CLIP_DIR" ] && [ ! -L "$CLIP_DIR" ] && [ -O "$CLIP_DIR" ]
}

# xhisper --last: copy the latest dictation's text to the clipboard and
# print it, to recover one that went to the wrong window or got lost. It
# returns here, before the press lock, so it never counts as a press of the
# dictation shortcut, and it starts nothing.
if [ "$LAST_MODE" -eq 1 ]; then
  if clip_dir_ok && [ -f "$CLIP_DIR/last" ]; then
    clip_copy < "$CLIP_DIR/last"
    cat "$CLIP_DIR/last"
    echo
    exit 0
  fi
  echo "No dictation yet since you logged in" >&2
  exit 1
fi

# xhisper --last-recording: print where the latest dictation's audio is
# kept, to listen to it or transcribe it again. Like --last, before the
# press lock.
if [ "$LAST_RECORDING_MODE" -eq 1 ]; then
  if clip_dir_ok && [ -f "$LAST_RECORDING" ]; then
    echo "$LAST_RECORDING"
    exit 0
  fi
  echo "No recording yet since you logged in" >&2
  exit 1
fi

# A held shortcut repeats: after the key repeat delay (~500ms) the desktop
# runs xhisper again at the repeat rate, ~30 times a second, and each run
# toggled the recording. Holding it once started and stopped dictations
# until their transcriptions had used up all memory. So a press takes this
# lock and keeps it while its keys are held, then as long as repeats keep
# coming; a run that finds it taken is a repeat and only notes its time.
PRESS_LOCK="${XDG_RUNTIME_DIR:-/tmp}/xhisper.press"
PRESS_REPEATS="${XDG_RUNTIME_DIR:-/tmp}/xhisper.repeats"
PRESS_KEYS_MAX_MS=2000  # longer is a stuck key, not the shortcut's
PRESS_NO_KEY_STATE_HOLD=1  # seconds without key state: past the repeat delay
PRESS_REPEAT_GAP_US=250000  # repeats come every ~30ms; none for this long: over
# A hold records on past its release (HOLD_TAIL_MS), and a press meanwhile
# would stop that recording instead of starting one. So hold_dictation
# writes a deadline here at the release and removes it once the recording
# has stopped; the press lock stays taken until then (the deadline only
# matters if the run dies first).
PRESS_TAIL="${XDG_RUNTIME_DIR:-/tmp}/xhisper.tail"
# xhisper --cancel skips the lock: it isn't a press of the dictation
# shortcut, and a cancel soon after the start press would pass for one of
# its repeats.

# Runs in the background, holding the lock until the press is over
hold_press_lock() {
  local released last now n tail_end
  "$XHISPERTOOL" wait-keys-released "$PRESS_KEYS_MAX_MS" > /dev/null 2>&1
  case $? in
    0|3) ;;  # released, or still held after PRESS_KEYS_MAX_MS
    *) sleep "$PRESS_NO_KEY_STATE_HOLD" ;;  # no key state (4), or an older xhispertool
  esac
  # A repeat sent just before the release can still be starting up
  released=$(date +%s%6N)
  while :; do
    last=$(tail -n 1 "$PRESS_REPEATS" 2>/dev/null)
    [[ "$last" =~ ^[0-9]+$ ]] && (( last > released )) || last=$released
    now=$(date +%s%6N)
    if (( now - last >= PRESS_REPEAT_GAP_US )); then
      tail_end=""
      { read -r tail_end < "$PRESS_TAIL"; } 2>/dev/null
      [[ "$tail_end" =~ ^[0-9]+$ ]] && (( now < tail_end )) || break
    fi
    sleep 0.05
  done
  n=$(wc -l < "$PRESS_REPEATS" 2>/dev/null)
  if (( n > 0 )); then
    echo "[$(date +%H:%M:%S.%3N)] PRESS held for $(( (last - SCRIPT_START_US) / 1000 ))ms: ignored $n key repeats" >> "$LOGFILE"
  fi
}

if [ "$CANCEL_MODE" -eq 0 ] && exec {press_lock_fd}>>"$PRESS_LOCK"; then
  flock -n "$press_lock_fd"
  case $? in
    0) : > "$PRESS_REPEATS"
       rm -f "$PRESS_TAIL"  # from a run that died in its release tail
       # The holder shares the lock; this script lets go of it right away,
       # so nothing it starts (pw-record, the IBus service) inherits it
       hold_press_lock > /dev/null 2>> "$LOGFILE" &
       exec {press_lock_fd}>&- ;;
    1) echo "$SCRIPT_START_US" >> "$PRESS_REPEATS"  # taken: a key repeat
       exit 0 ;;
    *) exec {press_lock_fd}>&- ;;  # no flock(1): go ahead unguarded
  esac
fi

# Add CUDA library paths for faster-whisper.
# pip-installed nvidia packages (cublas, cudnn, nvrtc) are not on the default
# loader path, and ctranslate2 needs them when it runs the encoder on the GPU.
# Resolve their lib dirs at runtime so this works for any python version.
# Only when a GPU run is possible (whisper's auto device may pick CUDA): the
# lookup starts a python3 process on every keypress.
if [ "$model_device" = "cuda" ] || { [ "$transcription_engine" = "whisper" ] && [ "$model_device" != "cpu" ]; }; then
  NV_LIBS=$(python3 -c "import os, site, sysconfig, glob; dirs = [sysconfig.get_paths()['purelib'], site.getusersitepackages()]; print(':'.join(d for base in dirs for d in glob.glob(os.path.join(base, 'nvidia', '*', 'lib')) if os.path.isdir(d)))" 2>/dev/null)
  # Ollama bundles a CUDA 12 runtime (cublas, cudart) directly in cuda_v12/ —
  # there is no lib/ subdir, and it is a fine libcublas.so.12 source for ctranslate2.
  [ -d /usr/local/lib/ollama/cuda_v12 ] && NV_LIBS="$NV_LIBS:/usr/local/lib/ollama/cuda_v12"
  export LD_LIBRARY_PATH="$NV_LIBS:$LD_LIBRARY_PATH"
fi

# Restart the daemon if its binary changed since it started (make install):
# an old daemon silently ignores commands it doesn't know, such as
# paste-terminal. /proc/PID/exe is the file it runs, even deleted. The same
# file (a builtin test) is the usual case; a different one is compared by
# content, since make install writes a new copy of an unchanged binary too.
daemon_pid=$(pgrep -x xhispertoold | head -1)
daemon_bin=$(command -v "$XHISPERTOOLD")
if [ -n "$daemon_pid" ] && [ -n "$daemon_bin" ] && [ -e "/proc/$daemon_pid/exe" ] \
    && ! [ "/proc/$daemon_pid/exe" -ef "$daemon_bin" ] \
    && ! cmp -s "/proc/$daemon_pid/exe" "$daemon_bin"; then
  echo "[$(date +%H:%M:%S.%3N)] restarting xhispertoold: its binary changed" >> "$LOGFILE"
  kill "$daemon_pid" 2>/dev/null
  for _ in {1..20}; do  # its socket name is free once it has exited
    kill -0 "$daemon_pid" 2>/dev/null || break
    sleep 0.05
  done
fi

# Auto-start daemon if not running
if ! pgrep -x xhispertoold > /dev/null; then
    "$XHISPERTOOLD" 2>> /tmp/xhispertoold.log &
    sleep 1  # Give daemon time to start

    # Verify daemon started successfully
    if ! pgrep -x xhispertoold > /dev/null; then
        echo "Error: Failed to start xhispertoold daemon" >&2
        echo "Check /tmp/xhispertoold.log for details" >&2
        exit 1
    fi
fi

# Check if xhispertool is available
if ! command -v "$XHISPERTOOL" &> /dev/null; then
    echo "Error: xhispertool not found" >&2
    echo "Please either:" >&2
    echo "  - Run 'sudo make install' to install system-wide" >&2
    echo "  - Run 'xhisper --local' from the build directory" >&2
    exit 1
fi

# Resolve transcription script to an absolute path.
# python3 does not search PATH for script files, so a bare name would only
# work when the cwd happens to be the install directory.
if [ "$LOCAL_MODE" -eq 1 ]; then
    TRANSCRIPT_SCRIPT="$SCRIPT_DIR/xhisper_transcribe.py"
else
    TRANSCRIPT_SCRIPT="$(command -v xhisper_transcribe)"
fi

if [ -z "$TRANSCRIPT_SCRIPT" ] || [ ! -f "$TRANSCRIPT_SCRIPT" ]; then
    echo "Error: xhisper_transcribe not found" >&2
    echo "Please either:" >&2
    echo "  - Run 'sudo make install' to install system-wide" >&2
    echo "  - Run 'xhisper --local' from the build directory" >&2
    exit 1
fi

# The input-method client (insert-method ibus); without it, type as usual
IME_SCRIPT=""
if [ "$insert_method" = "ibus" ]; then
  if [ "$LOCAL_MODE" -eq 1 ]; then
    IME_SCRIPT="$SCRIPT_DIR/xhisper_ime.py"
  else
    IME_SCRIPT="$(command -v xhisper_ime)"
  fi
  if [ -z "$IME_SCRIPT" ] || [ ! -f "$IME_SCRIPT" ]; then
    echo "Warning: insert-method is ibus but xhisper_ime is not installed; typing instead" >> /tmp/xhisper.log
    IME_SCRIPT=""
  fi
fi

press_wrap_key() {
  if [ -n "$WRAP_KEY" ]; then
    "$XHISPERTOOL" "$WRAP_KEY"
  fi
}

# Type text at the cursor. Named type_text (not paste): a function named
# paste silently shadows the paste(1) binary, which bit this script once —
# apply_corrections' "paste -sd';' -" rule-join typed "-sd;" at the cursor
# on every corrected dictation.
#
# Printable ASCII (32-126) is typed key by key. Anything else (non-ASCII,
# newlines, tabs) is pasted through the clipboard, a run of such characters
# at a time. The clipboard is saved before the first paste and restored
# after the last (restore_clipboard). In a terminal the paste is
# Ctrl+Shift+V, and newlines become spaces, as with insert-method ibus: a
# pasted newline would run the command.
type_text() {
  local text="$1"
  audit "TYPE [${text:0:70}]"
  [ "$type_ascii_punctuation" = "on" ] && ascii_punctuation text
  local i char code run="" pasted="" paste_cmd=""
  press_wrap_key
  # One past the end, so a trailing run is pasted too
  for ((i = 0; i <= ${#text}; i++)); do
    char="${text:$i:1}"
    code=32
    [ -n "$char" ] && printf -v code '%d' "'$char"
    if (( code < 32 || code > 126 )); then
      run+="$char"
      continue
    fi
    if [ -n "$run" ]; then
      if [ -z "$paste_cmd" ]; then  # the first paste
        case "$paste_shortcut" in
          ctrl+v) paste_cmd=paste ;;
          ctrl+shift+v) paste_cmd=paste-terminal ;;
          *) paste_cmd=paste; focused_terminal && paste_cmd=paste-terminal ;;
        esac
        save_clipboard
      fi
      [ "$paste_cmd" = paste-terminal ] && run="${run//[$'\n\r']/ }"
      audit "PASTE [$(printf '%q' "${run:0:70}")] ($paste_cmd)"
      printf '%s' "$run" | clip_copy
      "$XHISPERTOOL" "$paste_cmd"
      # The first paste is the most error-prone: give it longer
      [ -z "$pasted" ] && sleep "$non_ascii_initial_delay" || sleep "$non_ascii_default_delay"
      pasted="$run"
      run=""
    fi
    [ -n "$char" ] && "$XHISPERTOOL" type "$char"
  done
  press_wrap_key
  [ -n "$pasted" ] && restore_clipboard "$pasted"
  return 0
}

# Replace typographic punctuation (as an LLM may write it) in the variable
# named $1 with ASCII, so it is typed instead of pasted. An em dash becomes
# "--", which also undoes a command's "--help" turned into "—help". Each
# character is a whole UTF-8 byte string, not a bracket set: in a non-UTF-8
# locale a set would match single bytes of other characters.
ascii_punctuation() {
  local -n _text="$1"
  [[ $_text == *[![:ascii:]]* ]] || return 0
  local from to
  while read -r from to; do
    printf -v from "$from"
    _text="${_text//$from/$to}"
  done <<'EOF'
\xe2\x80\x98 '
\xe2\x80\x99 '
\xe2\x80\x9a '
\xe2\x80\xb2 '
\xe2\x80\x9c "
\xe2\x80\x9d "
\xe2\x80\x9e "
\xe2\x80\xb3 "
\xe2\x80\x92 -
\xe2\x80\x93 -
\xe2\x88\x92 -
\xe2\x80\x94 --
\xe2\x80\x95 --
\xe2\x80\xa6 ...
EOF
  # no-break, narrow no-break and thin spaces
  _text="${_text//$'\xc2\xa0'/ }"
  _text="${_text//$'\xe2\x80\xaf'/ }"
  _text="${_text//$'\xe2\x80\x89'/ }"
}

# Whether the focused window is a terminal emulator, where Ctrl+V is a
# control key and Ctrl+Shift+V pastes. X11 only (the active window's
# WM_CLASS, through xprop); elsewhere it reports no terminal.
focused_terminal() {
  [ -n "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && command -v xprop > /dev/null || return 1
  local window class
  window=$(xprop -root -notype _NET_ACTIVE_WINDOW 2>/dev/null) || return 1
  window="${window##* }"
  class=$(xprop -id "$window" -notype WM_CLASS 2>/dev/null) || return 1
  class="${class#*=}"
  case "${class,,}" in
    *terminal*|*xterm*|*rxvt*|*kitty*|*alacritty*|*konsole*|*tilix*|*wezterm*|*ghostty*|\
    *st-256color*|*kgx*|*ptyxis*|*guake*|*yakuake*|*sakura*|*terminology*|*foot*)
      return 0 ;;
  esac
  return 1
}

# Save the clipboard before a paste overwrites it, as the first type it can
# be restored as (text, else PNG). One it can't restore (copied files, say)
# is replaced by the paste for good. Sets CLIP_TOKEN, this restore's owner id.
save_clipboard() {
  local types type now owner since
  printf -v now '%(%s)T' -1
  CLIP_TOKEN="$$.$RANDOM$RANDOM"
  clip_dir_ok || { CLIP_TOKEN=""; return; }
  if read -r owner since 2>/dev/null < "$CLIP_DIR/owner" \
      && (( now - since <= CLIP_PENDING_MAX_S )) && [ -f "$CLIP_DIR/type" ]; then
    echo "$CLIP_TOKEN $now" > "$CLIP_DIR/owner"  # take over its restore
    return
  fi
  rm -f "$CLIP_DIR/data" "$CLIP_DIR/type" "$CLIP_DIR/owner"
  types=$(clip_types)
  if [ -z "$types" ]; then
    type="-"
    : > "$CLIP_DIR/data"
  else
    for type in UTF8_STRING "text/plain;charset=utf-8" text/plain STRING image/png ""; do
      [ -z "$type" ] && break
      grep -qxF -- "$type" <<< "$types" || continue
      # The directory is 0700 and usually in the per-user tmpfs: it may be a password
      clip_read "$type" > "$CLIP_DIR/data" && break
    done
    [ -z "$type" ] && audit "CLIPBOARD not restorable (holds ${types//$'\n'/ })"
  fi
  printf '%s\n' "$type" > "$CLIP_DIR/type"
  echo "$CLIP_TOKEN $now" > "$CLIP_DIR/owner"
}

# Put the saved clipboard back once the app has read the last paste, in the
# background so typing ends at once. Skipped if a later paste took over the
# restore, or if something else was copied meanwhile: the clipboard no
# longer holds what was pasted.
restore_clipboard() {
  local pasted="$1" token="$CLIP_TOKEN"
  [ -n "$token" ] || return 0
  (
    sleep 1
    read -r owner _ 2>/dev/null < "$CLIP_DIR/owner" && [ "$owner" = "$token" ] || exit 0
    if [ "$(clip_read UTF8_STRING)" = "$(printf '%s' "$pasted")" ]; then
      read -r type < "$CLIP_DIR/type"
      case "$type" in
        "") ;;
        -) clip_clear ;;
        *) clip_write "$type" "$CLIP_DIR/data" ;;
      esac
    fi
    rm -f "$CLIP_DIR/data" "$CLIP_DIR/type" "$CLIP_DIR/owner"
  ) < /dev/null > /dev/null 2>&1 &
}

# Audit trail for the typing layer: timestamps every keystroke command the
# script issues so injected-text bugs can be localized (if characters appear
# at the cursor while no audit line covers them, they come from outside
# xhisper — hotkey leakage, compositor, other software).
audit() {
  echo "[$(date +%H:%M:%S.%3N)] $1" >> "$LOGFILE"
}

delete_n_chars() {
  local n="$1"
  audit "BKSP x$n"
  for ((i=0; i<n; i++)); do
    "$XHISPERTOOL" backspace
  done
}

# Apply the transcription-corrections word map to a transcription: the ASR
# engines are pure speech-to-text with no vocabulary biasing, so words they
# mishear (homophones like "Claude"/"clawed") are corrected here, before mode
# detection and cleanup see the text. Matches are case-insensitive whole
# phrases (GNU sed \b + I flag); longest sources are applied first so
# "clawed code=Claude Code" wins over a standalone "clawed" rule.
apply_corrections() {
  local text="$1"
  [ -z "$transcription_corrections" ] && { echo "$text"; return; }

  # Split the comma list into sed rules, sorted by source length descending
  local -a rules=()
  local pair from to
  while IFS= read -r pair; do
    [ -z "$pair" ] && continue
    from="${pair%%=*}"
    to="${pair#*=}"
    # pairs without '=' (or with an empty source) are malformed — skip
    [ "$from" = "$pair" ] || [ -z "$from" ] && continue
    rules+=("s|\b${from}\b|${to}|gI")
  done < <(tr ',' '\n' <<<"$transcription_corrections" | awk -F= '{print length($1)"\t"$0}' | sort -rn | cut -f2-)

  # guard for a corrections list with no valid pairs
  [ "${#rules[@]}" -eq 0 ] && { echo "$text"; return; }

  # Join rules with ';' via IFS — pure bash. Do not use paste(1) here (see
  # the type_text comment: a same-named typing function once shadowed it and
  # typed "-sd;" at the cursor instead of joining the rules).
  local joined
  local IFS=';'
  joined="${rules[*]}"

  echo "$text" | sed -e "$joined"
}

is_silent() {
  local recording="$1"

  # Peak-amplitude check in Python rather than ffmpeg volumedetect:
  # snap-packaged ffmpeg (often symlinked as ffmpeg on Ubuntu) runs in its
  # own mount namespace and cannot read files in /tmp, which made the old
  # check fail open (silence was never detected).
  python3 - "$recording" "$silence_threshold" <<'EOF'
import sys, wave, array

path, threshold = sys.argv[1], float(sys.argv[2])
# dBFS threshold -> 16-bit sample amplitude (e.g., -50 dB -> ~104)
limit = 32768 * 10 ** (threshold / 20)
try:
    w = wave.open(path)
    data = array.array('h', w.readframes(w.getnframes()))
    peak = max(map(abs, data)) if data else 0
except Exception:
    peak = 32768  # unreadable file: assume not silent and let whisper try
sys.exit(0 if peak < limit else 1)
EOF
}

logging_end_and_write_to_logfile() {
  local title="$1"
  local result="$2"
  local logging_start="$3"

  local logging_end=$(date +%s%N)
  local time=$(echo "scale=3; ($logging_end - $logging_start) / 1000000000" | bc)

  echo "=== $title ===" >> "$LOGFILE"
  echo "Result: [$result]" >> "$LOGFILE"
  echo "Time: ${time}s" >> "$LOGFILE"
}

detect_mode() {
  local text="$1"
  local mode="${2:-$post_process_mode}"

  if [ "$mode" != "auto" ]; then
    echo "$mode"
    return
  fi

  # Check for command indicators
  if echo "$text" | grep -qE "^(sudo |apt |apt-get |git |npm |pip |systemctl |docker |podman |cd |ls |mkdir |rm |cp |mv |grep |find |cat |tail |head |ssh |curl |wget |make |cargo |python |node |code |vim |nano |man |chmod |chown |ln |tar |zip |unzip |mount |umount |ps |kill |top |htop |df |du |free |uname |export |alias |source |exit |pseudo )|^(apt|git|npm|pip|sudo|systemctl|docker|cargo) " || \
     echo "$text" | grep -qE " (sudo|apt|apt-get|git|npm|pip|systemctl|docker|podman|cargo|make) (install|update|upgrade|remove|purge|status|start|stop|restart|enable|disable|clone|pull|push|commit|add|log|diff|checkout|branch|merge|rebase|init)( |$)"; then
    echo "command"
  else
    echo "standard"
  fi
}

# Should the AI pass be skipped for standard-mode text?
#   auto (default): run the dedicated cleanup model when configured (it is
#                   cheap, ~0.3s); otherwise skip when the parakeet engine
#                   already punctuates
#   on  : always run the AI pass for standard text (even on parakeet)
#   off : never run any AI pass for standard text (command/email unaffected)
skip_standard_formatting() {
  [ "$1" = "standard" ] || return 1
  [ "$post_process_standard" = "off" ] && return 0
  [ "$post_process_standard" = "on" ] && return 1
  [ -n "$cleanup_model" ] && return 1
  [ "$transcription_engine" = "parakeet" ]
}

# Will any AI pass run for this resolved mode?
#   command/email : only when the instruct model (post-process-model) is set
#   standard      : when either the cleanup model or the instruct model is set
formatting_applies() {
  case "$1" in
    command|email) [ -n "$post_process_model" ] ;;
    *)             [ -n "$cleanup_model" ] || [ -n "$post_process_model" ] ;;
  esac
}

# Spokenly cleanup-1 (https://huggingface.co/spokenly/cleanup-1): a 0.6B
# dictation-cleanup model, ~639MB as Q8_0 GGUF. It is a fine-tune of a BASE
# model (Qwen3): it understands only its native completion format
# "text: ...\nout:" and expects greedy decoding. Two problems with running
# the plain hf.co pull: ollama's default sampling is temperature 0.8, and the
# chat template embedded in the GGUF renders "out: " WITH a trailing space —
# at temperature 0 that trailing-space token makes the model emit EOS
# immediately for many inputs (empty output). So on first use the script
# creates a tuned alias from the pull — instant, no weight copy — that
# overrides the template with the card-exact bare "out:" marker and pins
# greedy decoding plus the card's 4096-token context.
CLEANUP_MODEL_BASE="hf.co/spokenly/cleanup-1-gguf:Q8_0"

ensure_cleanup_model() {
  ollama show "$cleanup_model" &>/dev/null && return 0
  ollama show "$CLEANUP_MODEL_BASE" &>/dev/null || return 1
  local modelfile
  modelfile=$(mktemp)
  cat > "$modelfile" <<EOF
FROM $CLEANUP_MODEL_BASE
TEMPLATE """{{ if .Prompt }}{{ .Prompt }}
out:{{ end }}{{ .Response }}<|endoftext|>"""
PARAMETER temperature 0
PARAMETER num_ctx 4096
PARAMETER num_predict 1024
PARAMETER stop "<|endoftext|>"
EOF
  ollama create "$cleanup_model" -f "$modelfile" >/dev/null 2>&1
  local status=$?
  rm -f "$modelfile"
  return "$status"
}

# Run one prompt through ollama with a timeout: the cleaned result is written
# to $3 and the timeout/ollama segment's exit status (0 = ok, 124/137 =
# timeout) to $4. Both go through files rather than variables/command
# substitution — pipelines inside $(...) run in a subshell and would leave
# the parent's PIPESTATUS empty (and ollama's spinner escape codes are
# stripped by the sed, which is why it is part of the pipeline).
ollama_run() {
  local model="$1" prompt="$2" result_file="$3" status_file="$4"
  printf '%s' "$prompt" | timeout "$post_process_timeout" ollama run "$model" 2>/dev/null \
    | tr -d '\n\r' \
    | sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/^[[:space:]]*//;s/[[:space:]]*$//' > "$result_file"
  echo "${PIPESTATUS[1]}" > "$status_file"
}

# Did ollama_run's status come from timeout? (124 = SIGTERM, 137 = SIGKILL)
is_timeout_status() {
  [ "$1" -eq 124 ] || [ "$1" -eq 137 ]
}

post_process() {
  local text="$1"
  local mode="${2:-$post_process_mode}"
  local logging_start=$(date +%s%N)

  # Skip if empty or no model configured
  [ -z "$text" ] && echo "$text" && return
  [ -z "$post_process_model" ] && [ -z "$cleanup_model" ] && echo "$text" && return

  # Check if ollama is available
  if ! command -v ollama &> /dev/null; then
    echo "Error: ollama not found. Install ollama or disable post-processing." >&2
    echo "$text"
    return
  fi

  # Resolve auto-detection
  mode=$(detect_mode "$text" "$mode")

  # command/email modes need the instruct model (post-process-model);
  # if only the cleanup model is configured there is nothing to do for them
  if [ "$mode" != "standard" ] && [ -z "$post_process_model" ]; then
    echo "$text"
    return
  fi

  # Standard text may skip the AI pass — see skip_standard_formatting().
  # command/email always get LLM treatment on both engines.
  if skip_standard_formatting "$mode"; then
    logging_end_and_write_to_logfile "Post-Process [standard] (skipped: post-process-standard=$post_process_standard)" "$text" "$logging_start"
    echo "$text"
    return
  fi

  local prompt model

  if [ "$mode" = "standard" ] && [ -n "$cleanup_model" ]; then
    # Dedicated dictation-cleanup model: the tuned alias (see
    # ensure_cleanup_model) appends the native "\nout:" completion marker,
    # so the prompt is just the text under the "text:" key
    model="$cleanup_model"
    prompt=$(printf 'text: %s' "$text")
    mode="standard/cleanup"
  else
    # Build prompt based on mode
    model="$post_process_model"
    case "$mode" in
      command)
        prompt="You are a Linux command expert. Fix this command transcription. Rules: 1) Correct command names (sudo, apt, git, npm, systemctl, docker, etc.) 2) Keep flags exactly as spoken 3) Keep file paths as spoken 4) Fix pipe syntax 5) Output ONLY the corrected command, no explanations. Input: $text"
        ;;
      email)
        prompt="Fix the grammar, punctuation, and capitalization of this email body text. Rules: 1) Use proper paragraph breaks (double line breaks between paragraphs) 2) Keep the tone natural and conversational 3) Do NOT add subject, salutation, or sign-off - user is typing in the body field 4) Output ONLY the formatted body text. Input: $text"
        ;;
      standard|*)
        prompt="Fix the grammar, punctuation, and capitalization of this text. Important: use apostrophes for contractions like don't, can't, I'm, you're, it's, etc. Keep text natural and conversational. Output ONLY the corrected text. Text: $text"
        ;;
    esac
  fi

  local result_file status_file result
  result_file=$(mktemp)
  status_file=$(mktemp)
  ollama_run "$model" "$prompt" "$result_file" "$status_file"

  # First use of the cleanup alias: a plain run fails with "model not found"
  # — create the tuned alias from the base pull once and retry. Never after
  # a timeout: the model was found, and a retry would make the user wait out
  # post-process-timeout a second time before getting the raw text.
  local status
  status=$(<"$status_file")
  if [ "$status" -ne 0 ] && ! is_timeout_status "$status" && \
     [ "$mode" = "standard/cleanup" ] && ensure_cleanup_model; then
    ollama_run "$model" "$prompt" "$result_file" "$status_file"
    status=$(<"$status_file")
  fi
  result=$(<"$result_file")
  rm -f "$result_file" "$status_file"

  # Timeout (124 = SIGTERM, 137 = SIGKILL) or ollama crash: never paste
  # partial output — a killed run leaves whatever it already flushed in the
  # pipe, which would truncate the middle of the text.
  if [ "$status" -ne 0 ]; then
    echo "Warning: post-process failed (exit $status after ${post_process_timeout}s, mode=$mode); keeping original transcription" >> "$LOGFILE"
    [ "$mode" = "standard/cleanup" ] && ! is_timeout_status "$status" && \
      echo "Hint: run 'ollama pull $CLEANUP_MODEL_BASE' to use the cleanup model" >> "$LOGFILE"
    logging_end_and_write_to_logfile "Post-Process [$mode] FAILED (exit $status)" "$text" "$logging_start"
    echo "$text"
    return
  fi

  logging_end_and_write_to_logfile "Post-Process [$mode]" "$result" "$logging_start"

  # If ollama produced nothing, return original text
  if [ -z "$result" ]; then
    echo "$text"
  else
    echo "$result"
  fi
}

# Load the Ollama model the post-processing pass will most likely use, while
# the user speaks: Ollama unloads idle models after 5 minutes by default,
# and reloading costs ~1s (cleanup-1) when recording stops. Auto mode bets on
# standard text, which most dictations are. Only loads installed models —
# `ollama run` would otherwise start downloading a missing one.
preload_post_process_model() {
  local mode="$post_process_mode" model
  [ "$mode" = "auto" ] && mode="standard"
  formatting_applies "$mode" || return 0
  skip_standard_formatting "$mode" && return 0
  command -v ollama &> /dev/null || return 0

  if [ "$mode" = "standard" ] && [ -n "$cleanup_model" ]; then
    model="$cleanup_model"
    ensure_cleanup_model || return 0  # creates the tuned alias on first use
  else
    model="$post_process_model"
    ollama show "$model" &> /dev/null || return 0
  fi
  # An empty prompt loads the model without generating anything
  ollama run "$model" "" < /dev/null &> /dev/null
}

# The transcription server keeps the parakeet model loaded between
# dictations — see the server section of xhisper_transcribe.py
use_transcription_server() {
  [ "$transcription_engine" = "parakeet" ] && [ "$transcription_server" = "on" ]
}

# Streaming: the server follows the recording as pw-record writes it and
# transcribes at pauses — see the streaming section of xhisper_transcribe.py
use_streaming() {
  use_transcription_server && [ "$transcription_streaming" = "on" ]
}

transcribe() {
  local recording="$1"
  local logging_start=$(date +%s%N)

  # Build command arguments as an array so multi-word values (e.g. a
  # multi-word transcription-prompt) survive as single arguments
  local -a cmd_args=(--engine "$transcription_engine")

  if [ "$transcription_engine" = "parakeet" ]; then
    # device: auto/cpu stay on CPU (pinned providers); cuda opts into the
    # GPU via onnxruntime-gpu — see xhisper_transcribe.py
    cmd_args+=(--parakeet-model "$parakeet_model" --parakeet-quantization "$parakeet_quantization"
      --device "$model_device")
    use_transcription_server && cmd_args+=(--use-server)
  else
    cmd_args+=(--model "$model_name" --device "$model_device" --vad-min-silence-ms "$vad_min_silence_ms")
    [ -n "$model_language" ] && cmd_args+=(--language "$model_language")
    [ -n "$transcription_prompt" ] && cmd_args+=(--prompt "$transcription_prompt")
  fi
  # English only: xhisper_transcribe.py checks the model or language
  [ "$remove_fillers" = "on" ] && cmd_args+=(--remove-fillers)

  # Run transcription — stderr goes to the log so failures are diagnosable
  # via 'xhisper --log' instead of silently producing empty output
  local transcription status
  transcription=$(python3 "$TRANSCRIPT_SCRIPT" "$recording" "${cmd_args[@]}" 2>>"$LOGFILE")
  status=$?

  logging_end_and_write_to_logfile "Transcription [$transcription_engine]" "$transcription" "$logging_start"

  echo "$transcription"
  # Non-zero if the engine failed; zero with no text if it heard no words
  return "$status"
}

# The hotkey's keys (e.g. Alt+Shift+D) are usually still down when this
# script starts. Keys typed meanwhile arrive combined with its modifiers
# (Alt+Backspace deletes a whole word in many apps), and on X11 they go to
# the shortcut's key grab instead of the app, which also has no focus
# meanwhile. So wait until every key is up: xhispertool reads the key state,
# the kernel's (with the input group) or else the X server's. Where it can't
# (Wayland without the input group), assume they are up 350ms after the
# keypress, where the old fixed pauses happened to put the first keystroke.
KEY_RELEASE_MARGIN_US=350000
KEY_RELEASE_DEADLINE_US=$(( SCRIPT_START_US + KEY_RELEASE_MARGIN_US ))
KEY_RELEASE_MAX_MS=2000  # a key down longer than this isn't the hotkey's
KEYS_RELEASED=""

# Sleep until time $1 (microseconds since the epoch, as date +%s%6N); no
# sleep if it has passed
sleep_until_us() {
  local remaining=$(( $1 - $(date +%s%6N) ))
  if (( remaining > 0 )); then
    sleep "$(printf '%d.%06d' $(( remaining / 1000000 )) $(( remaining % 1000000 )))"
  fi
}

wait_for_key_release() {
  [ -n "$KEYS_RELEASED" ] && return  # once per press
  KEYS_RELEASED=1
  local out
  out=$("$XHISPERTOOL" wait-keys-released "$KEY_RELEASE_MAX_MS" 2>>"$LOGFILE")
  case $? in
    0) [ "${out#* }" != "0" ] && audit "KEYS released after ${out#* }ms (${out%% *})"
       return 0 ;;
    3) audit "KEYS still held after ${KEY_RELEASE_MAX_MS}ms; going ahead"
       return 0 ;;
  esac
  # 4: no key state (the reason is in the log); other codes: an older
  # xhispertool without wait-keys-released
  sleep_until_us "$KEY_RELEASE_DEADLINE_US"
}

# Hold-to-talk: a shortcut still down HOLD_TAP_MS after the press records
# until it is released; a quicker tap toggles. While it is held, its keys
# combine with anything typed and its key grab keeps the focus (and IBus)
# off the text field, so the hold shows no status until the release, and
# plays a sound when recognized instead. The key repeats it sends meanwhile
# find the press lock taken and exit (see hold_press_lock).
HOLD_TAP_MS=500
HOLD_MAX_MS=300000  # a key down for 5 minutes is stuck: stop there
# Keep recording this long after the release: people often let go while
# still saying the last word. Hex replayed 10 real clips with the release
# moved: on time or later kept the last word 10/10, 50ms early 9/10, 100ms
# early 7/10.
HOLD_TAIL_MS=200
HOLD_TAIL_STOP_US=2500000  # past the tail: stop_recording gives up after 2s
HOLD_SOUND=/usr/share/sounds/freedesktop/stereo/audio-volume-change.oga

# Whether this press is a hold. A tap's release also counts as the press's
# key release (KEYS_RELEASED). Without key state there are no holds.
press_is_hold() {
  [ "$hold_to_talk" = "on" ] || return 1
  local wait_ms out
  wait_ms=$(( HOLD_TAP_MS - ($(date +%s%6N) - SCRIPT_START_US) / 1000 ))
  (( wait_ms < 0 )) && wait_ms=0  # a slow start (the daemon's): one look
  out=$("$XHISPERTOOL" wait-keys-released "$wait_ms" 2>/dev/null)
  case $? in
    0) KEYS_RELEASED=1
       [ "${out#* }" != "0" ] && audit "KEYS released after ${out#* }ms (${out%% *}): a tap"
       return 1 ;;
    3) return 0 ;;
    *) return 1 ;;  # no key state: wait_for_key_release falls back
  esac
}

# Returns once the sound has played: hold_dictation runs it in the
# background, and mutes the output only after it
play_hold_sound() {
  [ "$hold_sound" = "on" ] && [ -f "$HOLD_SOUND" ] || return 0
  if command -v pw-play > /dev/null; then
    pw-play "$HOLD_SOUND" > /dev/null 2>&1
  elif command -v paplay > /dev/null; then
    paplay "$HOLD_SOUND" > /dev/null 2>&1
  fi
}

# media-while-dictating: keep music and videos out of the recording. mute
# mutes the default output (wpctl, else pactl) unless it is muted already;
# pause pauses the MPRIS players that are playing, over the session D-Bus,
# and mutes the output if anything else still plays: a game, or any app
# without media controls. Not that app's own stream: the sound server
# remembers a stream's mute per app (tested: a new stream from an app whose
# stream ended muted started muted), so an app that quit or opened another
# stream mid-dictation could stay muted for good. Each change is noted in MEDIA_STATE as it is made, and stop_recording
# undoes them; one a run left behind (killed meanwhile) is undone by the
# next start.
MEDIA_STATE="${XDG_RUNTIME_DIR:-/tmp}/xhisper.media"
MPRIS_PREFIX="org.mpris.MediaPlayer2."
MPRIS_PATH="/org/mpris/MediaPlayer2"

dbus_call() {
  dbus-send --session --print-reply --reply-timeout=500 "$@" 2>/dev/null
}

mpris_players() {
  dbus_call --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListNames \
    | grep -o '"org\.mpris\.MediaPlayer2\.[^"]*"' | tr -d '"'
}

# Playing, Paused or Stopped
mpris_status() {
  dbus_call --dest="$1" "$MPRIS_PATH" org.freedesktop.DBus.Properties.Get \
    string:org.mpris.MediaPlayer2.Player string:PlaybackStatus | grep -o '"[A-Za-z]*"' | tr -d '"'
}

# $1: the player's bus name, $2: Pause or Play
mpris_player() {
  dbus_call --dest="$1" "$MPRIS_PATH" "org.mpris.MediaPlayer2.Player.$2" > /dev/null
}

# The apps playing sound: the names of the output streams neither corked
# (paused) nor muted, one per line. Empty without pactl.
playing_apps() {
  command -v pactl > /dev/null || return 0
  LC_ALL=C pactl list sink-inputs 2>/dev/null | awk '
    function done() { if (open && !corked && !muted) print name }
    /^Sink Input #/ { done(); open = 1; corked = muted = 0; name = "an app" }
    /^\tCorked: yes/ { corked = 1 }
    /^\tMute: yes/ { muted = 1 }
    /^\t\tapplication\.name = / { sub(/^[^"]*"/, ""); sub(/"$/, ""); name = $0 }
    END { done() }' | sort -u
}

# Mute the default output unless it is muted already. $1: why, for the log.
mute_output() {
  local id
  if command -v wpctl > /dev/null; then
    id=$(wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | sed -n '1s/^id \([0-9]*\),.*/\1/p')
    if [ -n "$id" ] && ! wpctl get-volume "$id" 2>/dev/null | grep -q MUTED \
        && wpctl set-mute "$id" 1; then
      echo "mute wpctl $id" >> "$MEDIA_STATE"
      audit "MEDIA muted the output (wpctl $id)$1"
    fi
  elif command -v pactl > /dev/null; then
    id=$(pactl get-default-sink 2>/dev/null)
    if [ -n "$id" ] && [ "$(pactl get-sink-mute "$id" 2>/dev/null)" = "Mute: no" ] \
        && pactl set-sink-mute "$id" 1; then
      echo "mute pactl $id" >> "$MEDIA_STATE"
      audit "MEDIA muted the output (pactl $id)$1"
    fi
  fi
}

# A paused player's stream can take a moment to cork: wait this long for
# the streams to stop before muting the output for what still plays
MEDIA_CORK_WAIT_MS=500

# Runs in the background once the press is known to be a tap, or a hold
# after its sound
quiet_media() {
  local name paused="" apps waited=0
  case "$media_while_dictating" in
    mute) mute_output ;;
    pause)
      if command -v dbus-send > /dev/null; then
        for name in $(mpris_players); do
          [ "$(mpris_status "$name")" = "Playing" ] && mpris_player "$name" Pause || continue
          echo "pause $name" >> "$MEDIA_STATE"
          audit "MEDIA paused ${name#"$MPRIS_PREFIX"}"
          paused=1
        done
      fi
      apps=$(playing_apps)
      if [ -n "$paused" ]; then
        while [ -n "$apps" ] && (( waited < MEDIA_CORK_WAIT_MS )); do
          sleep 0.05
          (( waited += 50 ))
          apps=$(playing_apps)
        done
        [ -z "$apps" ] && audit "MEDIA the paused players went quiet within ${waited}ms"
      fi
      # No media controls (a game, most apps): mute the output instead
      [ -n "$apps" ] && mute_output ": ${apps//$'\n'/, } still playing" ;;
    *) return 0 ;;
  esac
  # Stopped meanwhile: the stop came before this was noted, and found nothing
  kill -0 "$record_pid" 2>/dev/null || restore_media
}

# Undo what quiet_media changed. The rename claims the changes, so a stop
# and a quiet_media that both restore never undo one twice.
restore_media() {
  [ -e "$MEDIA_STATE" ] || return 0
  local claimed="$MEDIA_STATE.$BASHPID" kind what where
  mv -f "$MEDIA_STATE" "$claimed" 2>/dev/null || return 0
  while read -r kind what where; do
    case "$kind" in
      mute)
        case "$what" in
          wpctl) wpctl set-mute "$where" 0 ;;
          pactl) pactl set-sink-mute "$where" 0 ;;
        esac && audit "MEDIA unmuted the output ($what $where)" ;;
      pause)
        # Only one still paused: a player stopped or played meanwhile stays so
        if [ "$(mpris_status "$what")" = "Paused" ] && mpris_player "$what" Play; then
          audit "MEDIA resumed ${what#"$MPRIS_PREFIX"}"
        fi ;;
    esac
  done < "$claimed"
  rm -f "$claimed"
}

# The start press of a hold: record until the release and HOLD_TAIL_MS
# past it, then finish the dictation here. Nothing was typed, so the
# statuses begin after the release.
hold_dictation() {
  local out released_us
  echo "hold" > "$STATUS_MODE_FILE"
  audit "HOLD: recording until the shortcut is released"
  { play_hold_sound; quiet_media; } > /dev/null 2>> "$LOGFILE" &
  out=$("$XHISPERTOOL" wait-keys-released "$HOLD_MAX_MS" 2>>"$LOGFILE")
  [ $? -eq 3 ] && audit "KEYS still held after ${HOLD_MAX_MS}ms: stopping"
  released_us=$(date +%s%6N)
  KEYS_RELEASED=1
  # Keeps the press lock taken until the recording stops (see PRESS_TAIL)
  echo $(( released_us + HOLD_TAIL_MS * 1000 + HOLD_TAIL_STOP_US )) > "$PRESS_TAIL"
  # Stopped meanwhile by another run (xhisper started by hand, say), which
  # finishes the dictation
  if ! kill -0 "$record_pid" 2>/dev/null; then
    rm -f "$PRESS_TAIL"
    exit 0
  fi
  audit "HOLD released after $(( (released_us - SCRIPT_START_US) / 1000 ))ms"
  # Show the status during the tail: the focus is back ~30ms after the
  # release, well within it
  STATUS_MODE="type"
  if use_ime && ime_client begin --log-file "$LOGFILE" \
       --focus-wait-until "$(ime_focus_deadline)" -- "(transcribing...)"; then
    STATUS_MODE="ime"
    IME_STATUS="(transcribing...)"
    audit "PREEDIT [(transcribing...)]"
  fi
  sleep_until_us $(( released_us + HOLD_TAIL_MS * 1000 ))
  stop_recording
  rm -f "$PRESS_TAIL" "$STATUS_MODE_FILE"
  audit "HOLD stopped recording $(( ($(date +%s%6N) - released_us) / 1000 ))ms after the release"
  RECORDING_STATUS_TYPED=""
  finish_dictation
}

# When the microphone's audio begins, measured from xhisper's start, and
# from which microphone: one log line per dictation, e.g.
#   REC audio from 152ms after xhisper started (in the file at 178ms): C922 Pro Stream Webcam
# "audio from" is when the first recorded sample was captured: the time the
# audio was seen in the file, less its length. A microphone that starts
# pinned at full scale adds "; first Nms stuck at full scale": the built-in
# HDA microphone here gave 0.5-0.6s of -32768 after 20s+ idle, then a DC
# offset decaying for ~0.3s more. Runs in the background, never delaying
# the dictation; gives up 2s after the start. $1: the source to name
# (default: the default source, which pw-record records).
log_first_audio() {
  python3 - "$RECORDING" "$SCRIPT_START_US" "$LOGFILE" "${1:-@DEFAULT_AUDIO_SOURCE@}" <<'EOF' 2>/dev/null
import array, os, subprocess, sys, time

path, start_us, logfile, source = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
RATE, FULL_SCALE = 16000, 32000


def now_us():
    return time.time_ns() // 1000


def data_offset(head):
    if head[:4] != b"RIFF" or head[8:12] != b"WAVE":
        return None
    pos = 12
    while pos + 8 <= len(head):
        size = int.from_bytes(head[pos + 4:pos + 8], "little")
        if head[pos:pos + 4] == b"data":
            return pos + 8
        pos += 8 + size + (size & 1)
    return None


def source_name():
    try:
        out = subprocess.run(["wpctl", "inspect", source], capture_output=True,
                             text=True, timeout=1).stdout
        for key in ("node.description", "node.nick", "node.name"):
            for line in out.splitlines():
                name, _, value = line.strip(" *").partition(" = ")
                if name == key:
                    return value.strip('"')
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        return subprocess.run(["pactl", "get-default-source"], capture_output=True,
                              text=True, timeout=1).stdout.strip() or "?"
    except (OSError, subprocess.SubprocessError):
        return "?"


def log(message):
    now = time.time()
    stamp = time.strftime("%H:%M:%S", time.localtime(now)) + f".{int(now % 1 * 1000):03d}"
    with open(logfile, "a") as f:
        f.write(f"[{stamp}] {message}\n")


f = offset = seen = None
size = 0
give_up = start_us + 2_000_000
while now_us() < give_up:
    try:
        if f is None:
            f = open(path, "rb")
        if offset is None:
            f.seek(0)
            offset = data_offset(f.read(4096))
        if offset is not None:
            size = os.fstat(f.fileno()).st_size - offset
            if size >= 2:
                seen = now_us()
                break
    except FileNotFoundError:
        pass
    time.sleep(0.005)
if seen is None:
    log(f"REC no audio within 2s of xhisper's start: {source_name()}")
    sys.exit()

# A stuck start: the samples from the first one on at full scale, read
# until the run ends, 1s of audio is in, or the recording stops growing
f.seek(offset)
data, stuck, ended = b"", 0, False
quiet_since = now_us()
while True:
    chunk = f.read()
    if chunk:
        data += chunk
        quiet_since = now_us()
    samples = array.array("h", data[:len(data) // 2 * 2])
    while stuck < len(samples) and abs(samples[stuck]) >= FULL_SCALE:
        stuck += 1
    ended = stuck < len(samples)
    if ended or len(samples) >= RATE or now_us() - quiet_since > 300_000:
        break
    time.sleep(0.02)

audio_from = seen - size * 1_000_000 // (2 * RATE)
line = (f"REC audio from {(audio_from - start_us) // 1000}ms after xhisper started "
        f"(in the file at {(seen - start_us) // 1000}ms): {source_name()}")
if stuck * 1000 // RATE >= 10:
    line += f"; first {'' if ended else 'at least '}{stuck * 1000 // RATE}ms stuck at full scale"
log(line)
EOF
}

# True if process $1 exits within ~0.3s (15 polls, 20ms apart)
exits_within_status_grace() {
  local i
  for ((i = 0; i < 15; i++)); do
    kill -0 "$1" 2>/dev/null || return 0
    sleep 0.02
  done
  return 1
}

# Stop pw-record and wait for it to exit. It finishes the WAV (the header's
# sizes) as it exits, ~5ms after SIGTERM, so this replaces a fixed 0.2s
# "buffer for flush". Gives up after 2s so a stuck recorder can't hang.
stop_recording() {
  local pids pid i
  pids=$(pgrep -f "$PROCESS_PATTERN")
  pkill -f "$PROCESS_PATTERN"
  for pid in $pids; do
    for ((i = 0; i < 200; i++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.01
    done
  done
  # Sound and media back on, in the background, while transcribing
  [ -e "$MEDIA_STATE" ] && { restore_media > /dev/null 2>> "$LOGFILE" & }
  return 0
}

# Input method (insert-method ibus) — see xhisper_ime.py
use_ime() {
  [ -n "$IME_SCRIPT" ]
}

# The server sends each streaming pass's text to the IBus service, which
# shows it while a tap dictation records (see xhisper_ime.py, --progress)
use_streaming_preedit() {
  use_streaming && use_ime && [ "$streaming_preedit" = "on" ]
}

# Run the input-method client. It needs only the standard library, so the
# python3 that runs transcription works; it starts the IBus service under a
# Python that has PyGObject. Its errors and the service's log go to the log.
ime_client() {
  python3 "$IME_SCRIPT" "$@" 2>>"$LOGFILE"
}

# Once the hotkey's keys are up, the shortcut's key grab ends and IBus moves
# the focus back to the text field, ~30ms later on X11 (measured). Allow
# more before deciding that no IBus text field has focus.
IME_FOCUS_GRACE_US=150000

ime_focus_deadline() {
  echo $(( $(date +%s%6N) + IME_FOCUS_GRACE_US ))
}

# Replace the status message with preedit text: shown at the cursor but
# never part of the document, so there is nothing to delete afterwards and
# no hotkey modifiers to wait for. Skipped if it is already showing:
# IME_STATUS is the status shown last, by this or by "begin" (a hold begins
# with "(transcribing...)", which finish_dictation then sets again).
IME_STATUS=""
ime_status() {
  [ "$1" = "$IME_STATUS" ] && return 0
  audit "PREEDIT [$1]"
  ime_client status -- "$1" && IME_STATUS="$1"
}

# Insert the final text at the cursor. With the input method, commit it as
# one string; type it key by key where no IBus text field has focus (the
# desktop, apps without IBus support such as the VS Code snap) or if the
# input method is unavailable.
#
# If the statuses were typed, type the text too, even if a text field has
# focus by now. The backspaces erasing the typed status reach the app later
# than a commit would (uinput, X and the IBus key handling, vs IBus alone),
# so the commit would land inside the status and the remaining backspaces
# would delete the end of the dictation.
insert_text() {
  local text="$1"
  # Kept for xhisper --last before inserting: also when the insert fails
  clip_dir_ok && printf '%s' "$text" > "$CLIP_DIR/last"
  if use_ime && [ "$STATUS_MODE" = "ime" ]; then
    local -a fit=()
    [ "$smart_insert" = "off" ] && fit=(--no-fit)
    # The text can be ready while the stop press's keys are still down, and
    # until they are up the shortcut holds the focus (see the start press)
    wait_for_key_release
    ime_client finish --focus-wait-until "$(ime_focus_deadline)" "${fit[@]}" -- "$text"
    case $? in
      0) audit "COMMIT [${text:0:70}]"; return ;;
      5) audit "COMMIT outcome unknown; not typing it again: [${text:0:70}]"; return ;;
      3) audit "no IBus text field has focus; typing instead" ;;
      *) audit "input method unavailable; typing instead" ;;
    esac
  fi
  wait_for_key_release
  type_text "$text"
}

# Keep the finished recording as the latest one, once nothing reads it any
# more: so a dictation that came out wrong can be checked against its audio
# (xhisper --last-recording). Only the latest is kept, in the private
# runtime directory, not in /tmp. Only this dictation's file: a dictation
# started meanwhile records a new one at the same path. finish_dictation
# opens it at the stop (recording_fd), so its inode can't be reused while
# it is compared.
recording_fd=""
keep_recording() {
  [ -n "$recording_fd" ] || return 0
  if [ "$RECORDING" -ef "/dev/fd/$recording_fd" ]; then
    if clip_dir_ok && mv -f "$RECORDING" "$LAST_RECORDING" 2>/dev/null; then
      chmod 600 "$LAST_RECORDING" 2>/dev/null
    else
      rm -f "$RECORDING"
    fi
  fi
  exec {recording_fd}<&-
  recording_fd=""
}

# Transcribe the stopped recording and insert the text. STATUS_MODE says how
# statuses are shown (ime: preedit, type: typed); RECORDING_STATUS_TYPED
# whether a typed "(recording...)" is at the cursor, to delete first.
finish_dictation() {
  recording_fd=""
  [ -f "$RECORDING" ] && { exec {recording_fd}< "$RECORDING"; } 2>/dev/null
  # Check if recording is silent
  if is_silent "$RECORDING"; then
    if [ "$STATUS_MODE" = "ime" ]; then
      ime_status "(no sound detected)"
      sleep 0.6
      ime_client end
    else
      wait_for_key_release
      [ -n "$RECORDING_STATUS_TYPED" ] && delete_n_chars 14 # "(recording...)"
      type_text "(no sound detected)"
      sleep 0.6
      delete_n_chars 19 # "(no sound detected)"
    fi
    keep_recording
    exit 0
  fi

  # Transcribe in the background while the hotkey is released
  TRANSCRIPTION_FILE=$(mktemp)
  transcribe "$RECORDING" > "$TRANSCRIPTION_FILE" &
  transcribe_pid=$!
  if [ "$STATUS_MODE" = "ime" ]; then
    # A preedit status costs no keystrokes: show it right away
    ime_status "(transcribing...)"
    wait "$transcribe_pid"
    TRANSCRIBE_STATUS=$?
  else
    # Show "(transcribing...)" only if it outlasts a grace period as long as
    # typing and deleting the status takes on screen (~0.3s): for a short
    # dictation it would only delay the text.
    wait_for_key_release
    [ -n "$RECORDING_STATUS_TYPED" ] && delete_n_chars 14 # "(recording...)"
    if exits_within_status_grace "$transcribe_pid"; then
      wait "$transcribe_pid"
      TRANSCRIBE_STATUS=$?
    else
      type_text "(transcribing...)"
      wait "$transcribe_pid"
      TRANSCRIBE_STATUS=$?
      delete_n_chars 17 # "(transcribing...)"
    fi
  fi
  TRANSCRIPTION=$(< "$TRANSCRIPTION_FILE")
  rm -f "$TRANSCRIPTION_FILE"
  keep_recording  # transcribed: the rest needs only the text

  # ASR mishear fixups (see apply_corrections) — applied before mode
  # detection and cleanup, so everything downstream sees corrected text
  CORRECTED=$(apply_corrections "$TRANSCRIPTION")
  if [ -n "$TRANSCRIPTION" ] && [ "$CORRECTED" != "$TRANSCRIPTION" ]; then
    echo "Corrections applied: [$TRANSCRIPTION] -> [$CORRECTED]" >> "$LOGFILE"
    TRANSCRIPTION="$CORRECTED"
  fi

  # No text. Either the engine failed (e.g. onnx-asr missing, model error;
  # the errors are in the log), or it ran and heard no words: a recording
  # with a click or background noise passes the silence check above.
  if [ -z "$TRANSCRIPTION" ]; then
    if [ "$TRANSCRIBE_STATUS" -eq 0 ]; then
      message="(no speech detected)" shown_for=0.6 exit_code=0
    else
      message="(transcription failed - see xhisper --log)" shown_for=1.5 exit_code=1
    fi
    if [ "$STATUS_MODE" = "ime" ]; then
      ime_status "$message"
      sleep "$shown_for"
      ime_client end
    else
      type_text "$message"
      sleep "$shown_for"
      delete_n_chars "${#message}"
    fi
    exit "$exit_code"
  fi

  # Post-process with AI if configured. Skip the whole "(formatting...)"
  # round trip when the pass would no-op anyway: standard text needs the
  # cleanup or instruct model (and the standard skip to allow it), while
  # command/email text needs the instruct model.
  effective_mode=""
  [ -n "$TRANSCRIPTION" ] && effective_mode=$(detect_mode "$TRANSCRIPTION" "$post_process_mode")

  FINAL_TEXT="$TRANSCRIPTION"
  if [ -n "$effective_mode" ] && formatting_applies "$effective_mode" && \
     ! skip_standard_formatting "$effective_mode"; then
    if [ "$STATUS_MODE" = "ime" ]; then
      ime_status "(formatting...)"
      FORMATTED=$(post_process "$TRANSCRIPTION")
    else
      type_text "(formatting...)"
      FORMATTED=$(post_process "$TRANSCRIPTION")
      delete_n_chars 15 # "(formatting...)"
    fi
    # Only use the formatted text if we got a result
    [ -n "$FORMATTED" ] && FINAL_TEXT="$FORMATTED"
  fi
  insert_text "$FINAL_TEXT"
}

# xhisper --cancel: stop the recording and discard it, typing nothing; a
# typed "(recording...)" is deleted, a preedit one ended. The streaming
# server follows the recording until its file is gone, then ends the session
# without transcribing it ("recording abandoned" in the log). Not for a hold,
# which ends at its release: in its release tail the hold would go on to
# transcribe the deleted file.
cancel_dictation() {
  local mode
  if ! pgrep -f "$PROCESS_PATTERN" > /dev/null; then
    echo "Not recording: nothing to cancel" >&2
    return 1
  fi
  if [ "$(cat "$STATUS_MODE_FILE" 2>/dev/null)" = "hold" ]; then
    audit "CANCEL ignored: a held dictation ends at its release"
    echo "A held dictation ends when you let go: not cancelled" >&2
    return 1
  fi
  stop_recording
  rm -f "$RECORDING"
  # Read after the stop: a start press writes it before showing its status,
  # and one that finds the recorder stopped shows none (see the start press)
  mode=$(cat "$STATUS_MODE_FILE" 2>/dev/null)
  rm -f "$STATUS_MODE_FILE"
  audit "CANCEL: recording discarded $(( ($(date +%s%6N) - SCRIPT_START_US) / 1000 ))ms after xhisper started"
  case "$mode" in
    type) wait_for_key_release
          delete_n_chars 14 ;;  # "(recording...)"
    ime) ime_client end ;;
    # The start press is still deciding: it may have shown the preedit just
    # before the stop, and ends one it shows after
    *) use_ime && ime_client end ;;
  esac
  return 0
}

# Main

if [ "$CANCEL_MODE" -eq 1 ]; then
  cancel_dictation
  exit
fi

# Find recording process, if so then stop it
if pgrep -f "$PROCESS_PATTERN" > /dev/null; then
  stop_recording
  # The stop press records on until here: a tail of its own (cf. HOLD_TAIL_MS)
  audit "STOP: recording stopped $(( ($(date +%s%6N) - SCRIPT_START_US) / 1000 ))ms after xhisper started"

  # How the start press showed "(recording...)". No file: the start press is
  # still deciding (a very quick second press), so nothing was typed yet;
  # "hold": a held dictation shows no status until its release.
  STATUS_MODE=$(cat "$STATUS_MODE_FILE" 2>/dev/null)
  rm -f "$STATUS_MODE_FILE"
  RECORDING_STATUS_TYPED=""
  case "$STATUS_MODE" in
    type) RECORDING_STATUS_TYPED=1 ;;
    ime) ;;
    *) use_ime && STATUS_MODE="ime" || STATUS_MODE="type" ;;
  esac
  finish_dictation
else
  # No recording running, so start
  rm -f "$STATUS_MODE_FILE"

  # Nothing is recording, so a file left here is from an interrupted run;
  # streaming must not mistake it for the new recording
  rm -f "$RECORDING"

  # Load the transcription model while the user speaks, so it is ready (or
  # nearly) when recording stops; a no-op if the server is already up. With
  # streaming, the server also starts following the recording.
  if use_transcription_server; then
    stream_args=()
    use_streaming && stream_args=(--watch "$RECORDING")
    use_streaming_preedit && stream_args+=(--watch-progress)
    python3 "$TRANSCRIPT_SCRIPT" --start-server --parakeet-model "$parakeet_model" \
      --parakeet-quantization "$parakeet_quantization" \
      --device "$model_device" --idle-minutes "$transcription_server_idle" \
      --log-file "$LOGFILE" "${stream_args[@]}" 2>>"$LOGFILE" &
  fi
  preload_post_process_model &

  # Record first: speech must not wait for the input method's service to
  # start, for a status to be typed or for the press to show it is a hold
  pw-record --channels=1 --rate=16000 "$RECORDING" &
  record_pid=$!
  log_first_audio &
  # Left by a run killed while recording; nothing is recording now
  restore_media
  # Until the hotkey's keys are up, the shortcut's key grab keeps the focus
  # off the text field and IBus reports no field: decide after the release.
  # Meanwhile, start the input method's service if it isn't running (~0.1s).
  use_ime && ime_client start --log-file "$LOGFILE" &

  if press_is_hold; then
    hold_dictation
    exit
  fi
  [ "$media_while_dictating" != "off" ] && quiet_media > /dev/null 2>> "$LOGFILE" &

  if use_ime; then
    wait_for_key_release
    progress=()
    use_streaming_preedit && progress=(--progress)
    if ime_client begin --log-file "$LOGFILE" --focus-wait-until "$(ime_focus_deadline)" \
         "${progress[@]}" -- "(recording...)"; then
      STATUS_MODE="ime"
      IME_STATUS="(recording...)"
      audit "PREEDIT [(recording...)]"
    else
      STATUS_MODE="type"  # no IBus text field has focus
    fi
    if ! kill -0 "$record_pid" 2>/dev/null; then
      # The second press already stopped the recording while the input method
      # was starting, and has finished the dictation: show no status (a typed
      # one would stay in the document), and clear the preedit one
      [ "$STATUS_MODE" = "ime" ] && ime_client end
      exit 0
    fi
    echo "$STATUS_MODE" > "$STATUS_MODE_FILE"
    if [ "$STATUS_MODE" = "type" ]; then
      wait_for_key_release
      type_text "(recording...)"
    fi
    wait "$record_pid"
  else
    wait_for_key_release
    # As above: a second press may already have stopped it, with no status
    kill -0 "$record_pid" 2>/dev/null || exit 0
    echo "type" > "$STATUS_MODE_FILE"
    type_text "(recording...)"
    wait "$record_pid"
  fi
  # Stopped by a stop press, which restores media too, or exited on its own
  restore_media
fi
