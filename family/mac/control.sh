#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PF_FAMILY_PYTHON="__PYTHON__"
exec "__NODE__" ./owner.mjs "$1"
