"""Real inference on the real fixtures. Marked `slow`; excluded from the precommit tier.

Assertion style is fixed by PLAN.md and is not negotiable:

- ASR is judged by **word overlap against the manifest reference, never exact match**.
  Speech recognition is not deterministic across machine states, and a test that demands
  an exact string is a test that will lie to you later.
- LLM output is judged by **semantic invariants** — facts and names retained, fillers
  gone, no new facts — never by exact wording.

The fixtures are Anthony's own voice, recorded 2026-08-05 (bench/fixture-script.md), with
the reference transcripts in `manifest.json`.

Run: `daemon/.venv/bin/python -m pytest tests/test_inference_slow.py -m slow -q`
"""

from __future__ import annotations

import json
import re

import pytest
from conftest import DAEMON_DIR, FIXTURE_AUDIO

from app.asr import ASREngine
from app.audio import decode_to_wav16k, wav_duration_seconds
from app.errors import PFError
from app.vocab import VocabPair, deterministic_pass

pytestmark = pytest.mark.slow

SYNTHETIC = DAEMON_DIR.parent / "bench" / "synthetic"
MANIFEST = json.loads((FIXTURE_AUDIO / "manifest.json").read_text())

# Phase 0A gate: >= 85% word overlap on clean-condition clips. `noisy` is a KNOWN
# parakeet weakness with a proven whisper fallback (bench/RESULTS-0A.md) — it is asserted
# separately below rather than quietly excluded.
OVERLAP_GATE = 0.85
CLEAN_FIXTURES = ["mac-short", "mac-medium", "mac-long", "list-test", "newline-commands"]


# "See you at 7." and "see you at seven" are the SAME correct transcription; only the
# rendering differs, and which one a model picks is not something we control or care
# about. Without this, a correct transcript scores as a failure (found 2026-08-05 when
# whisper's noisy-clip fallback rendered the numeral).
_NUMBER_WORDS = {
    "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
    "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11",
    "twelve": "12",
}


def words(text: str) -> list[str]:
    return [_NUMBER_WORDS.get(word, word) for word in re.findall(r"[a-z0-9']+", text.lower())]


def overlap(actual: str, reference: str) -> float:
    """Fraction of reference words present in the transcript, order-insensitive.

    The same measure `bench/real_voice_asr.py` used for the Phase 0A gate, so the numbers
    in bench/RESULTS-0A.md and the numbers here mean the same thing.
    """
    expected = words(reference)
    if not expected:
        return 1.0
    got = words(actual)
    remaining = list(got)
    hits = 0
    for word in expected:
        if word in remaining:
            remaining.remove(word)
            hits += 1
    return hits / len(expected)


@pytest.fixture(scope="module")
def engine():
    instance = ASREngine()
    yield instance
    instance.unload()


@pytest.mark.parametrize("name", CLEAN_FIXTURES)
def test_real_voice_transcription_meets_the_overlap_gate(engine, name, tmp_path):
    wav = decode_to_wav16k(FIXTURE_AUDIO / f"{name}.wav", tmp_path / "x.wav")
    text = engine.transcribe(wav, "parakeet-v3")
    score = overlap(text, MANIFEST[name])
    assert score >= OVERLAP_GATE, f"{name}: {score:.0%} overlap\n  got: {text!r}"


def test_silence_produces_essentially_nothing(engine, tmp_path):
    wav = decode_to_wav16k(FIXTURE_AUDIO / "silence.wav", tmp_path / "x.wav")
    assert len(words(engine.transcribe(wav, "parakeet-v3"))) <= 2


def test_the_known_noisy_weakness_is_still_exactly_that(engine, tmp_path):
    """Phase 0A found parakeet scores ~33% on this clip and whisper-turbo scores 100%.

    This test does not demand parakeet pass — it pins the FALLBACK as the answer, so if
    the fallback ever stops working we find out here rather than in Anthony's ear.
    """
    wav = decode_to_wav16k(FIXTURE_AUDIO / "noisy.wav", tmp_path / "x.wav")
    fallback_text = engine.transcribe(wav, "whisper-turbo")
    assert overlap(fallback_text, MANIFEST["noisy"]) >= OVERLAP_GATE, (
        f"the documented noisy-audio fallback regressed: {fallback_text!r}"
    )


def test_vocabulary_pass_fixes_what_asr_gets_wrong_on_real_audio(engine, tmp_path):
    """The end-to-end reason the deterministic pass exists (0A: 88% raw on this clip)."""
    wav = decode_to_wav16k(FIXTURE_AUDIO / "vocab-terms.wav", tmp_path / "x.wav")
    raw = engine.transcribe(wav, "parakeet-v3")
    pairs = [
        VocabPair("anse hong", "Ahnsahnghong"),
        VocabPair("optimal medicine", "OptimuMedicine"),
        VocabPair("optimum medicine", "OptimuMedicine"),
    ]
    corrected = deterministic_pass(raw, pairs)
    assert "Ahnsahnghong" in corrected, f"raw was {raw!r}"
    assert "OptimuMedicine" in corrected, f"raw was {raw!r}"


def test_newline_commands_become_real_breaks_end_to_end(engine, tmp_path):
    wav = decode_to_wav16k(FIXTURE_AUDIO / "newline-commands.wav", tmp_path / "x.wav")
    out = deterministic_pass(engine.transcribe(wav, "parakeet-v3"), [])
    assert "\n" in out
    assert "new line" not in out.lower() and "new paragraph" not in out.lower()


# -- audio handling ---------------------------------------------------------

def test_an_m4a_upload_is_decoded_by_the_bundled_ffmpeg(engine, tmp_path):
    """Proves the ffmpeg shim end-to-end — the Phase 0A LaunchAgent-critical finding."""
    wav = decode_to_wav16k(SYNTHETIC / "SYNTHETIC-short.m4a", tmp_path / "converted.wav")
    assert wav.exists() and wav != SYNTHETIC / "SYNTHETIC-short.m4a"
    assert (wav_duration_seconds(wav) or 0) > 1.0
    assert len(words(engine.transcribe(wav, "parakeet-v3"))) >= 3


def test_a_truncated_wav_is_salvaged_rather_than_lost(tmp_path):
    """A WAV cut short by a crash keeps a header advertising frames that were never
    written. Phase 1 found that such a file sailed past validation into the model; it is
    now routed through ffmpeg, which recovers the intact audio and writes an honest
    header. Salvaging beats discarding — those are Anthony's words."""
    out = decode_to_wav16k(SYNTHETIC / "SYNTHETIC-corrupt-truncated.wav", tmp_path / "out.wav")
    duration = wav_duration_seconds(out) or 0.0
    assert 0.2 <= duration < 2.0, f"expected a partial salvage, got {duration}s"


def test_a_file_that_is_not_audio_at_all_raises_a_contract_error(tmp_path):
    junk = tmp_path / "notaudio.wav"
    junk.write_bytes(b"\x00\x01\x02\x03" * 64)
    with pytest.raises(PFError) as caught:
        decode_to_wav16k(junk, tmp_path / "out.wav")
    assert caught.value.code in {"audio_corrupt", "unsupported_audio"}


def test_an_empty_file_is_audio_corrupt(tmp_path):
    empty = tmp_path / "empty.wav"
    empty.write_bytes(b"")
    with pytest.raises(PFError) as caught:
        decode_to_wav16k(empty, tmp_path / "out.wav")
    assert caught.value.code == "audio_corrupt"


def test_a_16k_mono_wav_skips_conversion_entirely(tmp_path):
    """The Mac app's hot path must not pay for ffmpeg on every dictation."""
    source = FIXTURE_AUDIO / "mac-short.wav"
    assert decode_to_wav16k(source, tmp_path / "unused.wav") == source
    assert not (tmp_path / "unused.wav").exists()


# -- polish, judged as invariants ------------------------------------------

def test_the_prompt_cache_changes_speed_and_nothing_else():
    """The cache reuses the ~500-token system+few-shot prefix across requests.

    A mis-trimmed cache would not crash — it would quietly generate different text, and
    that text gets pasted into Anthony's documents. So the test is byte equality against
    the uncached path, not "looks reasonable".
    """
    from huggingface_hub import snapshot_download

    from app.models import MODELS
    from app.polish_worker import Worker
    from app.prompts import build_messages

    cases = [
        "Um, um so I was thinking we could uh meet on Tuesday. No wait, make that Wednesday.",
        "We need three things. One, the projector. Two, the cables. Three, the schedule.",
        "can you send the invoice to um to mark no sorry send it to rachel instead",
    ]
    repo, revision = MODELS["qwen-short"]
    snapshot_download(repo, revision=revision, local_files_only=True)

    def run(use_cache: bool) -> list[str]:
        worker = Worker()
        worker.ensure(repo, revision)
        out = []
        for case in cases:
            out.append(worker.generate(build_messages(case), 400, use_cache=use_cache))
            worker.clear_cache()
        return out

    assert run(False) == run(True)


def test_polish_removes_fillers_and_keeps_every_fact():
    from app.polish import PolishSupervisor
    from app.prompts import clean_model_output

    raw = MANIFEST["mac-medium"]
    supervisor = PolishSupervisor()
    try:
        result = supervisor.polish(
            job_id="slow-test", text=raw, model_key="qwen-short", max_new_tokens=400
        )
        out = clean_model_output(result.text, fallback=raw)
    finally:
        supervisor.kill()

    lowered = out.lower()
    # Facts survive: the corrected day, and the subject.
    assert "wednesday" in lowered, out
    assert "budget" in lowered, out
    # The self-correction resolves: the day corrected AWAY from is gone.
    assert "tuesday" not in lowered, out
    # Fillers go.
    assert not re.search(r"\b(um|uh)\b", lowered), out
    # No meta-text, no invented content.
    assert "cleaned" not in lowered and "here is" not in lowered, out
    assert len(words(out)) <= len(words(raw)) + 5, f"polish added material: {out!r}"
