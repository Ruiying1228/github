#!/bin/sh
set -eu
# Reload the user's chosen credential for every invocation. Never echo it.
. "$HOME/.codex/imagegen/env"
export OPENAI_BASE_URL='https://api-hk.aihge.com/v1'
exec "${IMAGE_GEN_PYTHON:-$HOME/.codex/imagegen/venv/bin/python}" "$(dirname "$0")/image_runner.py" "$@"
