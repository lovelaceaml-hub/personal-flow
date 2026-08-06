"""Audio decoding — everything reaching the models is 16 kHz mono PCM16 WAV.

Why we decode ourselves instead of handing the original file to parakeet-mlx: it shells
out to ffmpeg anyway (Phase 0A finding), and doing the conversion here gives us one place
to (a) tell `unsupported_audio` from `audio_corrupt`, (b) measure duration honestly for
the `max_audio_seconds` cap, and (c) prove which ffmpeg binary is in play for /api/health.
"""

from __future__ import annotations

import subprocess
import wave
from pathlib import Path

from .config import resolve_ffmpeg
from .errors import PFError

TARGET_RATE = 16000
# Anything shorter than this after a salvage attempt is damage, not speech.
MIN_SALVAGE_SECONDS = 0.2


def wav_duration_seconds(path: Path) -> float | None:
    try:
        with wave.open(str(path), "rb") as handle:
            rate = handle.getframerate()
            return handle.getnframes() / rate if rate else None
    except (wave.Error, OSError, EOFError):
        return None


def is_target_wav(path: Path) -> bool:
    """True when the file is already exactly what the models want (the Mac app's format).

    This also verifies the audio the header PROMISES is actually present. A WAV truncated
    by a crash keeps a valid-looking header advertising frames that were never written,
    and without this check it sails past every validation straight into the model. When it
    fails here the file is routed through ffmpeg instead, which salvages the intact frames
    and writes an honest header — better than losing the dictation.
    """
    try:
        with wave.open(str(path), "rb") as handle:
            if not (
                handle.getnchannels() == 1
                and handle.getframerate() == TARGET_RATE
                and handle.getsampwidth() == 2
            ):
                return False
            declared = handle.getnframes() * handle.getnchannels() * handle.getsampwidth()
            return len(handle.readframes(handle.getnframes())) >= declared
    except (wave.Error, OSError, EOFError):
        return False


def decode_to_wav16k(src: Path, dest: Path, *, request_id: str | None = None) -> Path:
    """Return a 16 kHz mono PCM16 WAV, converting only when needed.

    The Mac app already records in the target format, so its dictations skip ffmpeg
    entirely — that is the hot path. Phone/web uploads (.m4a, .webm) go through ffmpeg.
    """
    if not src.exists() or src.stat().st_size == 0:
        raise PFError("audio_corrupt", request_id=request_id)
    if is_target_wav(src):
        return src

    ffmpeg = resolve_ffmpeg()
    if not ffmpeg or not Path(ffmpeg).exists():
        raise PFError("ffmpeg_missing", request_id=request_id)

    dest.parent.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        [ffmpeg, "-nostdin", "-y", "-i", str(src), "-ac", "1", "-ar", str(TARGET_RATE),
         "-c:a", "pcm_s16le", str(dest)],
        capture_output=True,
        timeout=120,
    )
    if proc.returncode != 0 or not dest.exists() or dest.stat().st_size == 0:
        # ffmpeg does not distinguish "format I don't know" from "file is damaged" in its
        # exit code, so we look at what it said — but we never log the audio itself.
        stderr = proc.stderr.decode("utf-8", "replace").lower()
        code = "unsupported_audio" if "invalid data" in stderr or "no such" in stderr else "audio_corrupt"
        raise PFError(code, request_id=request_id)

    # ffmpeg happily produces a near-empty file from a badly damaged input and exits 0.
    # Below this floor there is no speech to recognise and saying so is more useful than
    # returning an empty transcript.
    if (wav_duration_seconds(dest) or 0.0) < MIN_SALVAGE_SECONDS:
        raise PFError("audio_corrupt", request_id=request_id)
    return dest
