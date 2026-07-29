#!/bin/bash
# Generate SYNTHETIC bench fixtures (macOS `say` voice, NOT Anthony's voice).
# These test LATENCY and plumbing only — never accuracy. Real fixtures come from
# Anthony's recording session (bench/fixture-script.md).
# Output: bench/synthetic/SYNTHETIC-*.{wav,m4a} — 16 kHz mono PCM16 WAV unless noted.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p synthetic
cd synthetic

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

gen() { # $1=name  $2=text  [$3=rate wpm]
  say ${3:+-r "$3"} -o "$TMP/$1.aiff" "$2"
  afconvert -f WAVE -d LEI16@16000 -c 1 "$TMP/$1.aiff" "$1.wav"
}

# [[slnc]] pads natural leading/trailing silence so the clip lands near 3 s,
# like a real hold-key dictation with breathing room around the words.
gen SYNTHETIC-short "[[slnc 400]] Sounds good, see you at seven. [[slnc 500]]" 110

gen SYNTHETIC-medium "Um, so I was thinking we should, um, move the meeting to Thursday. No wait, actually, let's do Friday morning instead, because, uh, Thursday is already completely packed."

gen SYNTHETIC-long "Okay, so here is the plan for the week. On Monday morning I need to finish the billing report and send it to the team before the ten o'clock meeting. Then in the afternoon I want to review the new claims that came in over the weekend, because some of them looked incomplete. On Tuesday, um, I have the training session with the new hire, so I should prepare the checklist tonight. Wednesday is mostly open, which means I can finally catch up on the documentation I keep postponing. And then on Thursday and Friday I want to focus on the project work, testing the dictation pipeline end to end, and writing down anything that still feels slow or unreliable so we can fix it next week."

# AAC version of the short clip (phone/web upload path).
afconvert -f m4af -d aac -c 1 SYNTHETIC-short.wav SYNTHETIC-short.m4a

# 2 s of pure silence, 16 kHz mono PCM16.
python3 - <<'EOF'
import wave
with wave.open("SYNTHETIC-silence-2s.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
    w.writeframes(b"\x00\x00" * 32000)
EOF

# Truncated/corrupt WAV: header promises more data than exists (cut mid-stream).
BYTES=$(stat -f%z SYNTHETIC-short.wav)
head -c $((BYTES * 2 / 5)) SYNTHETIC-short.wav > SYNTHETIC-corrupt-truncated.wav

ls -l
echo "Durations:"
for f in *.wav *.m4a; do
  d=$(afinfo "$f" 2>/dev/null | awk '/estimated duration/ {print $3}')
  echo "  $f  ${d:-unreadable}s"
done
