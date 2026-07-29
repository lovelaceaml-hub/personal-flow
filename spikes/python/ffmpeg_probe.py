"""Phase 0A ffmpeg proof — simulates the LaunchAgent context.

parakeet-mlx (parakeet_mlx/audio.py:54) and mlx-whisper both shell out to a binary
literally named `ffmpeg` found via PATH. imageio-ffmpeg 0.6.0 ships its binary as
`ffmpeg-macos-aarch64-v7.1` — the NAME DOES NOT MATCH, so putting the raw binaries
directory on PATH is NOT enough. The fix proven here: a symlink shim
`daemon/.venv/bin/ffmpeg -> .../imageio_ffmpeg/binaries/ffmpeg-macos-aarch64-v7.1`,
and the LaunchAgent prepends the venv bin dir to PATH.

Run (stripped env, no user PATH — the LaunchAgent simulation):

    env -i HOME=$HOME PATH=/usr/bin:/bin \
        daemon/.venv/bin/python spikes/python/ffmpeg_probe.py

Expected: raw-binaries-dir attempt FAILS with the parakeet RuntimeError; shim-dir
attempt transcribes BOTH the WAV and the m4a.
"""

import os
import shutil
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
VENV_BIN = REPO / "daemon" / ".venv" / "bin"
WAV = REPO / "bench" / "synthetic" / "SYNTHETIC-short.wav"
M4A = REPO / "bench" / "synthetic" / "SYNTHETIC-short.m4a"

os.environ["HF_HUB_OFFLINE"] = "1"  # daemon runtime rule: never touch the network

import imageio_ffmpeg  # noqa: E402

raw_binary = Path(imageio_ffmpeg.get_ffmpeg_exe())
print(f"imageio-ffmpeg real binary : {raw_binary}")
print(f"starting PATH              : {os.environ.get('PATH')}")

# --- Attempt 1: raw imageio binaries dir on PATH (must FAIL: name mismatch) ---
os.environ["PATH"] = f"{raw_binary.parent}:{os.environ['PATH']}"
found = shutil.which("ffmpeg")
print(f"\n[1] raw binaries dir prepended -> shutil.which('ffmpeg') = {found}")
if found is not None:
    print("    UNEXPECTED: raw dir satisfied the lookup (did someone add a symlink there?)")

# --- Attempt 2: venv-bin shim dir on PATH (must SUCCEED) ---
shim = VENV_BIN / "ffmpeg"
if not shim.exists():
    sys.exit(f"FAIL: shim missing at {shim} — create: ln -sf {raw_binary} {shim}")
os.environ["PATH"] = f"{VENV_BIN}:{os.environ['PATH']}"
found = shutil.which("ffmpeg")
print(f"[2] venv bin shim prepended  -> shutil.which('ffmpeg') = {found}")
assert found, "shim dir on PATH but ffmpeg still not found"

from huggingface_hub import snapshot_download  # noqa: E402
from parakeet_mlx import from_pretrained  # noqa: E402

# Pin enforcement: from_pretrained() has no revision arg, so load via the pinned
# snapshot path (offline resolve).
PARAKEET = ("mlx-community/parakeet-tdt-0.6b-v3", "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15")
model_path = snapshot_download(PARAKEET[0], revision=PARAKEET[1])
print(f"\npinned snapshot            : {model_path}")

t0 = time.perf_counter()
model = from_pretrained(model_path)
print(f"model load                 : {(time.perf_counter() - t0) * 1000:.0f} ms")

for clip in (WAV, M4A):
    t0 = time.perf_counter()
    result = model.transcribe(str(clip))
    ms = (time.perf_counter() - t0) * 1000
    print(f"transcribed {clip.name} in {ms:.0f} ms -> {result.text!r}")

print("\nPASS: both WAV and m4a transcribed under the stripped LaunchAgent-style env.")
print(f"ffmpeg used by the daemon  : {shutil.which('ffmpeg')} -> {os.path.realpath(shutil.which('ffmpeg'))}")
