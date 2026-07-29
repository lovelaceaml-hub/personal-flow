# HANDOFF — state as of Phase 0A start (2026-07-29)

## State of the machine
- Repo scaffolded at ~/Projects/personal-flow; git initialized on `main`; nothing installed or running yet.
- No Apple signing identity on this Mac yet (`security find-identity` = 0) — Anthony must sign into Xcode (Settings → Accounts) so the free Apple Development certificate exists; the 0A signing spike and everything after depend on it.
- Ports 8825/8826 free; tailnet 8444 free. Wispr Flow still installed and owns Fn.

## Verified working
- Nothing yet — Phase 0A gates in progress. Evidence lands in docs/CREATION-GUIDE.md and bench/RESULTS-0A.md.

## Contracts
- CONTRACTS.md v1 frozen 2026-07-29 with golden fixtures in contracts/fixtures/.

## Deviations from plan
- None yet.

## Gotchas for the next session
- **ffmpeg shim**: imageio-ffmpeg's binary is named `ffmpeg-macos-aarch64-v7.1`; parakeet does `shutil.which("ffmpeg")`, so a PATH entry alone never works. Proven fix: symlink `daemon/.venv/bin/ffmpeg` → that binary; LaunchAgent prepends `daemon/.venv/bin` to PATH. install-daemon.sh MUST recreate the symlink (pip won't).
- **`mx.clear_cache()` after every inference job** or MLX's buffer cache balloons (seen: 4.3 GB, warm 40 s clips degrading 950 ms → 19–27 s). Non-negotiable in the daemon's queue consumer.
- **Memory checks must use `mlx.core.get_active_memory()`** — psutil RSS showed 25 MB while a 1.3 GB model was resident (Metal memory is invisible to RSS).
- Polish prompt needs a few-shot example for numeric self-corrections ("three hundred no wait three thousand") — no model resolved it zero-shot; also add deterministic stripping of quote-wrapping/meta-prefixes and the contract's `too_short` skip.
- qwen3-4b reload after unload costs ~8.4 s → tune `idle_unload_seconds` (default 300 may be too aggressive for the 4B tier).
- First-EVER cold run pays ~14 s (Metal kernel compile); typical cold restart 3.4–4.7 s.
- llama-1b DISQUALIFIED for polish (hallucinated rewrites, meta-text); short tier = Qwen2.5-1.5B-Instruct-4bit.
- Mac spike app runs under the FINAL bundle id `com.anthony.personal-flow-menubar` + Apple Development signature ON PURPOSE, so TCC grants carry into the real Phase 1 app. Delete "Personal Flow Spike.app" from /Applications when the real app installs.

## Next phase entry
- Current: Phase 0A. DO-NOT-TOUCH: nothing exists yet outside scaffold; `docs/`, `PLAN.md`, `README.md`, `contracts/` are main-session single-writer.
