"""Phase 0A polish benchmark — local LLM dictation cleanup via mlx-lm.

Models (pinned; loaded from the offline HF cache via snapshot path):
  long tier   : Qwen3-4B-Instruct-2507-4bit
  short cand A: Llama-3.2-1B-Instruct-4bit
  short cand B: Qwen2.5-1.5B-Instruct-4bit

Per model (own subprocess so RSS is honest): load time, then for each transcript
(short/medium/long, real parakeet output from bench_asr.py, plus 2 extra realistic
dictations for the quality eyeball): generation wall time, tokens/sec, RSS.

Gates:
  short-tier polish of the SHORT transcript, warm P50 <= 1200 ms
  combined resident RSS (parakeet + Qwen3-4B both loaded)  <= 6144 MB
  combined warm pipeline (ASR short clip + short polish)   <= 2500 ms end-to-end

Run everything:
    cd /Users/anthony/Projects/personal-flow
    daemon/.venv/bin/python bench/bench_polish.py

Internal modes:
    bench_polish.py --model <key>      one model's bench, JSON out
    bench_polish.py --combined <key>   parakeet + <short model> pipeline + RSS, JSON out

Writes bench/polish-samples.md (cleaned outputs for Anthony's quality eyeball)
and bench/results-polish.json.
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

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["PATH"] = f"{VENV_BIN}:{os.environ.get('PATH', '/usr/bin:/bin')}"

MODELS = {
    "qwen3-4b": ("mlx-community/Qwen3-4B-Instruct-2507-4bit", "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b"),
    "llama-1b": ("mlx-community/Llama-3.2-1B-Instruct-4bit", "08231374eeacb049a0eade7922910865b8fce912"),
    "qwen25-1.5b": ("mlx-community/Qwen2.5-1.5B-Instruct-4bit", "8b403126fc14f14cfc99bb4cfa72ecbc129ea677"),
}
PARAKEET = ("mlx-community/parakeet-tdt-0.6b-v3", "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15")
SHORT_CANDIDATES = ["llama-1b", "qwen25-1.5b"]

TIMED_RUNS = 5  # warm runs per transcript (after 1 warm-up generation)

# Extra realistic raw dictations (text-only; for the quality eyeball, 5 samples total).
EXTRA_TRANSCRIPTS = {
    "extra-email": (
        "hey um can you send me the the updated invoice for for the johnson account "
        "i think the total was wrong it said three hundred no wait three thousand and "
        "fifty dollars and it should be three thousand five hundred thanks"
    ),
    "extra-note": (
        "note to self um pick up the dry cleaning tomorrow before work and uh also "
        "need to call the dentist to move my appointment from tuesday to to thursday "
        "afternoon because the team meeting got moved"
    ),
}

SYSTEM_PROMPT = (
    "You clean up dictated text. Fix punctuation and capitalization, remove filler "
    "words like um and uh, remove stutters and repeated words, and resolve "
    "self-corrections by keeping only what the speaker corrected themselves to. "
    "Preserve the meaning, every fact, name, and number. Do not add anything new. "
    "Output ONLY the cleaned text, nothing else."
)

GATE_SHORT_POLISH_MS = 1200
GATE_COMBINED_RSS_MB = 6144
GATE_PIPELINE_MS = 2500


def snapshot(repo_sha) -> str:
    from huggingface_hub import snapshot_download

    return snapshot_download(repo_sha[0], revision=repo_sha[1])


def rss_mb() -> float:
    import psutil

    return psutil.Process().memory_info().rss / 1e6


def mlx_mem() -> dict:
    import mlx.core as mx

    return {
        "mlx_active_mb": round(mx.get_active_memory() / 1e6),
        "mlx_peak_mb": round(mx.get_peak_memory() / 1e6),
        "mlx_cache_mb": round(mx.get_cache_memory() / 1e6),
    }


def load_transcripts() -> dict:
    p = SYN / "SYNTHETIC-transcripts.json"
    assert p.exists(), "run bench/bench_asr.py first (it writes SYNTHETIC-transcripts.json)"
    t = json.loads(p.read_text())
    return {"short": t["short"], "medium": t["medium"], "long": t["long"], **EXTRA_TRANSCRIPTS}


def max_tokens_for(name: str, text: str) -> int:
    # Contract settings: polish_max_tokens_short=400, _long=1200 (tier by length, 250 chars).
    return 1200 if len(text) > 250 else 400


def polish_fn(model_key: str):
    """Returns (load_ms, polish(text, max_tokens) -> (text, gen_ms, tps))."""
    from mlx_lm import load
    from mlx_lm.generate import stream_generate

    path = snapshot(MODELS[model_key])
    t0 = time.perf_counter()
    model, tokenizer = load(path)
    load_ms = (time.perf_counter() - t0) * 1000

    def polish(text: str, max_tokens: int):
        messages = [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": text},
        ]
        prompt = tokenizer.apply_chat_template(
            messages, add_generation_prompt=True, enable_thinking=False
        )
        t0 = time.perf_counter()
        out = []
        tps = 0.0
        for resp in stream_generate(model, tokenizer, prompt, max_tokens=max_tokens):
            out.append(resp.text)
            tps = resp.generation_tps
        gen_ms = (time.perf_counter() - t0) * 1000
        return "".join(out).strip(), gen_ms, tps

    return load_ms, polish


def mode_model(model_key: str) -> None:
    import mlx.core as mx

    transcripts = load_transcripts()
    load_ms, polish = polish_fn(model_key)
    polish("Warm up run, please clean this.", 50)  # kernel warm-up
    mx.clear_cache()
    out: dict = {"model": model_key, "load_ms": round(load_ms), "transcripts": {}}
    for name, text in transcripts.items():
        cap = max_tokens_for(name, text)
        runs, cleaned, tps = [], "", 0.0
        n_runs = TIMED_RUNS if name in ("short", "medium", "long") else 1
        for _ in range(n_runs):
            cleaned, gen_ms, tps = polish(text, cap)
            runs.append(gen_ms)
            mx.clear_cache()  # daemon clears the MLX buffer cache between jobs
        out["transcripts"][name] = {
            "p50_ms": round(statistics.median(runs)),
            "max_ms": round(max(runs)),
            "runs_ms": [round(r) for r in runs],
            "tokens_per_sec": round(tps, 1),
            "max_tokens_cap": cap,
            "cleaned": cleaned,
        }
    out["resident_rss_mb"] = round(rss_mb())
    out["peak_rss_mb"] = round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6)
    out.update(mlx_mem())
    print(json.dumps(out))


def mode_combined(short_key: str) -> None:
    """End-to-end pipeline gate (ASR short clip + short-tier polish) with
    parakeet + <short_key> both resident."""
    import mlx.core as mx
    from parakeet_mlx import from_pretrained

    asr = from_pretrained(snapshot(PARAKEET))
    wav = str(SYN / "SYNTHETIC-short.wav")
    asr.transcribe(wav)  # warm-up

    load_ms, polish = polish_fn(short_key)
    polish("Warm up run, please clean this.", 50)
    mx.clear_cache()

    pipeline_runs = []
    raw = polished = ""
    for _ in range(TIMED_RUNS):
        t0 = time.perf_counter()
        raw = asr.transcribe(wav).text
        t_raw = time.perf_counter()
        polished, _, _ = polish(raw, 400)
        t_end = time.perf_counter()
        pipeline_runs.append({
            "asr_ms": round((t_raw - t0) * 1000),
            "polish_ms": round((t_end - t_raw) * 1000),
            "total_ms": round((t_end - t0) * 1000),
        })
        mx.clear_cache()  # between dictations, outside the latency path
    print(json.dumps({
        "short_model": short_key,
        "pipeline_runs": pipeline_runs,
        "pipeline_p50_total_ms": round(statistics.median(r["total_ms"] for r in pipeline_runs)),
        "resident_rss_mb_parakeet_plus_short": round(rss_mb()),
        **mlx_mem(),
        "raw": raw.strip(), "polished": polished,
    }))


def mode_rss_4b() -> None:
    """The stated memory gate: parakeet + the 4B model BOTH resident, after real
    work on each (judged on MLX active memory; psutil RSS misses Metal memory)."""
    import mlx.core as mx
    from parakeet_mlx import from_pretrained

    asr = from_pretrained(snapshot(PARAKEET))
    asr.transcribe(str(SYN / "SYNTHETIC-short.wav"))
    _, polish = polish_fn("qwen3-4b")
    text, _, _ = polish("Warm up run, um, please clean this this text.", 100)
    mx.clear_cache()
    print(json.dumps({
        "resident_rss_mb_parakeet_plus_4b": round(rss_mb()),
        **mlx_mem(),
        "sample": text,
    }))


def orchestrate() -> None:
    py, me = str(VENV_BIN / "python"), str(Path(__file__).resolve())

    results: dict = {}
    for mk in MODELS:
        r = subprocess.run([py, me, "--model", mk], capture_output=True, text=True, timeout=1800)
        if r.returncode != 0:
            sys.exit(f"model bench failed ({mk}):\n{r.stderr[-3000:]}")
        results[mk] = json.loads(r.stdout.strip().splitlines()[-1])

    combined: dict = {}
    for sk in SHORT_CANDIDATES:
        r = subprocess.run([py, me, "--combined", sk], capture_output=True, text=True, timeout=1800)
        if r.returncode != 0:
            sys.exit(f"combined bench failed ({sk}):\n{r.stderr[-3000:]}")
        combined[sk] = json.loads(r.stdout.strip().splitlines()[-1])

    r = subprocess.run([py, me, "--rss-4b"], capture_output=True, text=True, timeout=1800)
    if r.returncode != 0:
        sys.exit(f"rss-4b bench failed:\n{r.stderr[-3000:]}")
    rss4b = json.loads(r.stdout.strip().splitlines()[-1])

    print("\n== POLISH (warm; ms; tokens/sec) ==")
    print(f"{'model':<13}{'load ms':>9}{'transcript':<13}{'P50':>7}{'max':>7}{'tok/s':>8}{'RSS MB':>8}")
    for mk, res in results.items():
        for name in ("short", "medium", "long"):
            s = res["transcripts"][name]
            print(f"{mk:<13}{res['load_ms']:>9}{name:<13}{s['p50_ms']:>7}{s['max_ms']:>7}{s['tokens_per_sec']:>8}{res['resident_rss_mb']:>8}")

    print("\n== COMBINED PIPELINE (parakeet + short model resident; short clip; ms) ==")
    for sk, c in combined.items():
        runs = c["pipeline_runs"]
        print(f"  parakeet + {sk:<12} P50 total {c['pipeline_p50_total_ms']} ms  "
              f"(runs: {[r['total_ms'] for r in runs]}), MLX active {c['mlx_active_mb']} MB")

    print(f"\n  parakeet + qwen3-4b resident: MLX active {rss4b['mlx_active_mb']} MB, "
          f"MLX peak {rss4b['mlx_peak_mb']} MB, RSS {rss4b['resident_rss_mb_parakeet_plus_4b']} MB")

    print("\n== GATES ==")
    # Gates are judged on the RECOMMENDED short-tier model (audit fix 2026-07-29:
    # previously judged the fastest candidate, which could pass while the shipped
    # model failed). llama-1b is speed-only reference — disqualified on quality.
    RECOMMENDED_SHORT = "qwen25-1.5b"
    ok = True
    for sk in SHORT_CANDIDATES:
        p50 = results[sk]["transcripts"]["short"]["p50_ms"]
        good = p50 <= GATE_SHORT_POLISH_MS
        judged = " (gate)" if sk == RECOMMENDED_SHORT else " (info only)"
        print(f"  short polish warm P50 ({sk}) {p50} ms <= {GATE_SHORT_POLISH_MS} ms   {'PASS' if good else 'FAIL'}{judged}")
        if sk == RECOMMENDED_SHORT:
            ok &= good

    mem = rss4b["mlx_active_mb"]
    good = mem <= GATE_COMBINED_RSS_MB
    ok &= good
    print(f"  parakeet + 4B resident memory (MLX active) {mem} MB <= {GATE_COMBINED_RSS_MB} MB   {'PASS' if good else 'FAIL'}")

    for sk, c in combined.items():
        good = c["pipeline_p50_total_ms"] <= GATE_PIPELINE_MS
        judged = " (gate)" if sk == RECOMMENDED_SHORT else " (info only)"
        print(f"  end-to-end P50 (parakeet + {sk}) {c['pipeline_p50_total_ms']} ms <= {GATE_PIPELINE_MS} ms   {'PASS' if good else 'FAIL'}{judged}")
        if sk == RECOMMENDED_SHORT:
            ok &= good
    print(f"\nOVERALL: {'PASS' if ok else 'FAIL'}")

    # Quality eyeball file: 5 transcripts, every model's cleanup.
    transcripts = load_transcripts()
    lines = ["# Polish quality samples (SYNTHETIC + text-only transcripts)", "",
             "Cleanup of raw dictation transcripts by each candidate model. For Anthony:",
             "read the five RAW blocks, then judge whether each model's cleanup kept the",
             "meaning, dropped the fillers, and resolved the self-corrections.", ""]
    for name, raw in transcripts.items():
        lines += [f"## {name}", "", f"**RAW:** {raw}", ""]
        for mk, res in results.items():
            lines += [f"**{mk}:** {res['transcripts'][name]['cleaned']}", ""]
    (REPO / "bench" / "polish-samples.md").write_text("\n".join(lines))

    (REPO / "bench" / "results-polish.json").write_text(json.dumps(
        {"models": results, "combined_pipeline": combined, "rss_parakeet_plus_4b": rss4b}, indent=2))

    print("\nRe-run commands:")
    print("  daemon/.venv/bin/python bench/bench_polish.py")
    print("  daemon/.venv/bin/python bench/bench_polish.py --model llama-1b")
    print("  daemon/.venv/bin/python bench/bench_polish.py --combined qwen25-1.5b")
    print("  daemon/.venv/bin/python bench/bench_polish.py --rss-4b")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--model":
        mode_model(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "--combined":
        mode_combined(sys.argv[2])
    elif len(sys.argv) >= 2 and sys.argv[1] == "--rss-4b":
        mode_rss_4b()
    else:
        orchestrate()
