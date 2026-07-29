"""Pinned model registry — Phase 0A draft.

Model KEYS are referenced by settings; PINS live here in code so a settings edit can
never unpin a revision (see docs/CONTRACTS.md "Settings keys").

Loading rule: neither parakeet_mlx.from_pretrained nor mlx_lm.load takes a revision
argument, so ALWAYS resolve the pinned snapshot path first and load from that path:

    from huggingface_hub import snapshot_download
    repo, sha = MODELS[key]
    path = snapshot_download(repo, revision=sha)   # offline-resolves under HF_HUB_OFFLINE=1
    # parakeet: from_pretrained(path) / whisper: transcribe(..., path_or_hf_repo=path)
    # mlx-lm:  load(path)

Runtime rule: HF_HUB_OFFLINE=1 (models fetched only by scripts/fetch-models.sh, which
must carry these same SHAs). /api/health cross-checks resolved revisions against this
registry.

Revisions = each repo's `main` on 2026-07-29, validated on this machine by
bench/bench_asr.py and bench/bench_polish.py (results: bench/RESULTS-0A.md).
"""

MODELS: dict[str, tuple[str, str]] = {
    # ASR
    "parakeet-v3": ("mlx-community/parakeet-tdt-0.6b-v3", "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15"),
    "whisper-turbo": ("mlx-community/whisper-large-v3-turbo", "a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb"),
    # Polish — long tier
    "qwen-long": ("mlx-community/Qwen3-4B-Instruct-2507-4bit", "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b"),
    # Polish — short tier. Phase 0A recommendation: qwen-short (faithful on every
    # quality sample, all gates pass with ~4x headroom). llama-short is faster but
    # hallucinated rewrites and emitted meta-text ("Here is the cleaned text:") in
    # bench/polish-samples.md — kept pinned only as the tested alternate.
    "qwen-short": ("mlx-community/Qwen2.5-1.5B-Instruct-4bit", "8b403126fc14f14cfc99bb4cfa72ecbc129ea677"),
    "llama-short": ("mlx-community/Llama-3.2-1B-Instruct-4bit", "08231374eeacb049a0eade7922910865b8fce912"),
}
