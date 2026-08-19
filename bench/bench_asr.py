"""Phase 0A ASR benchmark — parakeet-tdt-0.6b-v3 vs whisper-large-v3-turbo (MLX).

Measures, per fixture (SYNTHETIC short/medium/long):
  COLD  — fresh python process via subprocess: model load + one transcription.
  WARM  — model resident: 1 warm-up, then 5 timed runs -> P50 / P95, with
          mx.clear_cache() after every run (the daemon MUST do the same between
          jobs: without it the MLX buffer cache grows unbounded — measured 4.3 GB
          after a few 40 s clips — and long-clip latency degrades ~20x on 16 GB).
  MEMORY — psutil RSS does NOT see Metal unified memory, so we report
          mx.get_active_memory()/get_peak_memory()/get_cache_memory() too; the
          resident gate is judged on MLX active memory.

Gates (judged on the PRIMARY model, parakeet-v3; whisper reported for reference):
  warm short-clip ASR P50 <= 1200 ms
  warm medium-clip ASR P50 <= 2000 ms
  parakeet resident RSS "reasonable" — threshold used here: <= 3072 MB on 16 GB RAM

Run everything:
    cd /Users/anthony/Projects/personal-flow
    daemon/.venv/bin/python bench/bench_asr.py

Internal modes (used by the orchestrator itself):
    bench_asr.py --cold  <model_key> <fixture>   one fresh-process cold run, JSON out
    bench_asr.py --warm  <model_key>             resident warm bench, JSON out

Also writes bench/synthetic/SYNTHETIC-transcripts.json (parakeet transcripts,
consumed by bench_polish.py).
"""

import json
import os
import resource
import statistics
import subprocess
import sys
import time
from pathlib import Path

def require_rule15():
    if os.environ.get("PF_RULE15_MAINTENANCE_APPROVED") != "1":
        print("REFUSED: model benchmarks need PF_RULE15_MAINTENANCE_APPROVED=1 and a booted-out production LaunchAgent (plan Rule 15)", file=sys.stderr)
        sys.exit(3)
    probe = subprocess.run(
        ["launchctl", "print", f"gui/{os.getuid()}/com.anthony.personal-flow"],
        capture_output=True,
    )
    if probe.returncode == 0:
        print("REFUSED: model benchmarks need PF_RULE15_MAINTENANCE_APPROVED=1 and a booted-out production LaunchAgent (plan Rule 15)", file=sys.stderr)
        sys.exit(3)

require_rule15()

REPO = Path(__file__).resolve().parents[1]
VENV_BIN = REPO / "daemon" / ".venv" / "bin"
SYN = REPO / "bench" / "synthetic"

# Runtime rules: offline models, ffmpeg shim on PATH (see spikes/python/ffmpeg_probe.py).
os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["PATH"] = f"{VENV_BIN}:{os.environ.get('PATH', '/usr/bin:/bin')}"

MODELS = {
    "parakeet-v3": ("mlx-community/parakeet-tdt-0.6b-v3", "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15"),
    "whisper-turbo": ("mlx-community/whisper-large-v3-turbo", "a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb"),
}

FIXTURES = {
    "short": SYN / "SYNTHETIC-short.wav",
    "medium": SYN / "SYNTHETIC-medium.wav",
    "long": SYN / "SYNTHETIC-long.wav",
}

WARM_RUNS = 5

GATES_MS = {"short": 1200, "medium": 2000}
RSS_GATE_MB = 3072  # judgment call: 0.6B bf16 ASR resident on a 16 GB machine


def snapshot_path(model_key: str) -> str:
    from huggingface_hub import snapshot_download

    repo, sha = MODELS[model_key]
    return snapshot_download(repo, revision=sha)


def rss_mb() -> float:
    import psutil

    return psutil.Process().memory_info().rss / 1e6


def peak_rss_mb() -> float:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6  # bytes on macOS


def mlx_mem() -> dict:
    import mlx.core as mx

    return {
        "mlx_active_mb": round(mx.get_active_memory() / 1e6),
        "mlx_peak_mb": round(mx.get_peak_memory() / 1e6),
        "mlx_cache_mb": round(mx.get_cache_memory() / 1e6),
    }


def make_transcriber(model_key: str):
    """Returns (load_ms, transcribe_fn(path) -> text)."""
    path = snapshot_path(model_key)
    t0 = time.perf_counter()
    if model_key == "parakeet-v3":
        from parakeet_mlx import from_pretrained

        model = from_pretrained(path)
        load_ms = (time.perf_counter() - t0) * 1000

        def run(audio: str) -> str:
            return model.transcribe(audio).text

    else:
        import mlx_whisper

        # mlx_whisper loads (and caches) the model inside transcribe();
        # its load cost is folded into the first call, so load_ms ~ 0 here.
        load_ms = (time.perf_counter() - t0) * 1000

        def run(audio: str) -> str:
            return mlx_whisper.transcribe(audio, path_or_hf_repo=path)["text"]

    return load_ms, run


def mode_cold(model_key: str, fixture: str) -> None:
    t_start = time.perf_counter()
    load_ms, run = make_transcriber(model_key)
    t0 = time.perf_counter()
    text = run(str(FIXTURES[fixture]))
    transcribe_ms = (time.perf_counter() - t0) * 1000
    total_ms = (time.perf_counter() - t_start) * 1000
    print(json.dumps({
        "model": model_key, "fixture": fixture,
        "load_ms": round(load_ms), "transcribe_ms": round(transcribe_ms),
        "total_cold_ms": round(total_ms), "peak_rss_mb": round(peak_rss_mb()),
        **mlx_mem(),
        "text": text.strip(),
    }))


def mode_warm(model_key: str) -> None:
    import mlx.core as mx

    load_ms, run = make_transcriber(model_key)
    run(str(FIXTURES["short"]))  # warm-up: first inference compiles/caches kernels
    mx.clear_cache()
    out: dict = {"model": model_key, "load_ms": round(load_ms), "fixtures": {}}
    for name, path in FIXTURES.items():
        times = []
        text = ""
        for _ in range(WARM_RUNS):
            t0 = time.perf_counter()
            text = run(str(path))
            times.append((time.perf_counter() - t0) * 1000)
            # Daemon behavior: MLX buffer cache is cleared between jobs (outside
            # the latency path). Without this, cache grows unbounded and long
            # clips degrade ~20x on this 16 GB machine.
            mx.clear_cache()
        out["fixtures"][name] = {
            "p50_ms": round(statistics.median(times)),
            # Audit fix 2026-07-29: with only 5 runs, quantile extrapolation
            # invented tail values larger than any observed run. Report the
            # honest observed max instead.
            "max_ms": round(max(times)),
            "runs_ms": [round(t) for t in times],
            "text": text.strip(),
        }
    out["resident_rss_mb"] = round(rss_mb())
    out["peak_rss_mb"] = round(peak_rss_mb())
    out.update(mlx_mem())
    print(json.dumps(out))


def orchestrate() -> None:
    py = str(VENV_BIN / "python")
    me = str(Path(__file__).resolve())
    for f in FIXTURES.values():
        assert f.exists(), f"fixture missing: {f} (run bench/make-synthetic-fixtures.sh)"

    cold: dict = {}
    for mk in MODELS:
        for fx in FIXTURES:
            r = subprocess.run([py, me, "--cold", mk, fx], capture_output=True, text=True, timeout=600)
            if r.returncode != 0:
                sys.exit(f"cold run failed ({mk}/{fx}):\n{r.stderr[-2000:]}")
            cold[(mk, fx)] = json.loads(r.stdout.strip().splitlines()[-1])

    warm: dict = {}
    for mk in MODELS:
        r = subprocess.run([py, me, "--warm", mk], capture_output=True, text=True, timeout=1200)
        if r.returncode != 0:
            sys.exit(f"warm run failed ({mk}):\n{r.stderr[-2000:]}")
        warm[mk] = json.loads(r.stdout.strip().splitlines()[-1])

    # Save parakeet transcripts for bench_polish.py.
    transcripts = {fx: warm["parakeet-v3"]["fixtures"][fx]["text"] for fx in FIXTURES}
    (SYN / "SYNTHETIC-transcripts.json").write_text(json.dumps(transcripts, indent=2))

    print("\n== COLD (fresh process; load + 1 transcription; ms) ==")
    print(f"{'model':<14}{'fixture':<9}{'load':>7}{'transcribe':>11}{'TOTAL':>8}{'peakRSS MB':>12}{'mlxPeak MB':>12}")
    for (mk, fx), r in cold.items():
        print(f"{mk:<14}{fx:<9}{r['load_ms']:>7}{r['transcribe_ms']:>11}{r['total_cold_ms']:>8}{r['peak_rss_mb']:>12}{r['mlx_peak_mb']:>12}")

    print(f"\n== WARM (resident model; {WARM_RUNS} runs; mx.clear_cache between runs; ms) ==")
    print(f"{'model':<14}{'fixture':<9}{'P50':>7}{'P95':>7}{'mlxActive MB':>14}{'mlxPeak MB':>12}")
    for mk, w in warm.items():
        for fx, s in w["fixtures"].items():
            print(f"{mk:<14}{fx:<9}{s['p50_ms']:>7}{s['p95_ms']:>7}{w['mlx_active_mb']:>14}{w['mlx_peak_mb']:>12}")

    print("\n== GATES (primary = parakeet-v3, warm P50) ==")
    ok = True
    for fx, gate in GATES_MS.items():
        p50 = warm["parakeet-v3"]["fixtures"][fx]["p50_ms"]
        good = p50 <= gate
        ok &= good
        print(f"  warm {fx:<7} {p50:>6} ms  <= {gate} ms   {'PASS' if good else 'FAIL'}")
    mem = warm["parakeet-v3"]["mlx_active_mb"]
    good = mem <= RSS_GATE_MB
    ok &= good
    print(f"  parakeet resident memory (MLX active) {mem} MB  <= {RSS_GATE_MB} MB   {'PASS' if good else 'FAIL'}")
    print(f"\nOVERALL: {'PASS' if ok else 'FAIL'}")

    print("\nRe-run commands:")
    print("  daemon/.venv/bin/python bench/bench_asr.py")
    print("  daemon/.venv/bin/python bench/bench_asr.py --cold parakeet-v3 short")
    print("  daemon/.venv/bin/python bench/bench_asr.py --warm parakeet-v3")

    (REPO / "bench" / "results-asr.json").write_text(json.dumps(
        {"cold": {f"{mk}/{fx}": v for (mk, fx), v in cold.items()}, "warm": warm}, indent=2))


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--cold":
        mode_cold(sys.argv[2], sys.argv[3])
    elif len(sys.argv) >= 3 and sys.argv[1] == "--warm":
        mode_warm(sys.argv[2])
    else:
        orchestrate()
