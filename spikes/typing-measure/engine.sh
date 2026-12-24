#!/bin/bash
# Today's engine on the prepared taps. $1 = simulator, $2 = output folder.
set -u; U=$1; O=$2; T=scripts/typing-simulation.py; mkdir -p "$O"
one() { n=$1; shift; echo "== $n: $*"; python3 $T run "$@" > "$O/$n.txt" 2> "$O/$n.err" || { echo FAILED; tail -20 "$O/$n.err"; }; cat "$O/$n.txt"; }
one phone-balanced-tune --simulator "$U" --misses 150
one phone-balanced-heldout --simulator "$U" --set heldout
for l in conservative aggressive; do one phone-$l-tune --simulator "$U" --level $l; one phone-$l-heldout --simulator "$U" --level $l --set heldout; done
for r in 0.005 0.06; do one phone-spaces-$r-heldout --simulator "$U" --speed normal --missed-spaces $r --set heldout; done
one mac-balanced-tune; one own-words-only-tune --no-checker
