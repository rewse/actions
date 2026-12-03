#!/usr/bin/env bash
# Runs review.py in <workspace> with an empty environment that holds only
# PATH, HOME, the Bedrock settings, and the uv settings, so the review gets no
# credential other than the Bedrock API key. AWS_EC2_METADATA_DISABLED keeps
# the AWS SDK from fetching runner instance credentials. uv runs the
# environment that an earlier uv sync built, without syncing it again. The uv
# settings are UV_PROJECT_ENVIRONMENT and the cache, Python, and tool paths
# that astral-sh/setup-uv exports, passed on only when set, so uv finds the
# same cache and interpreter that uv sync used. They hold paths and versions,
# not credentials.
#
# Usage: run-review.sh <workspace> <input-dir> <prompt> <output>
set -euo pipefail

for var in AWS_BEARER_TOKEN_BEDROCK AWS_REGION BEDROCK_MODEL; do
  if [ -z "${!var:-}" ]; then
    echo "$var is empty" >&2
    exit 1
  fi
done

dir=$(cd "$(dirname "$0")" && pwd)
vars=(
  AWS_BEARER_TOKEN_BEDROCK="$AWS_BEARER_TOKEN_BEDROCK"
  AWS_EC2_METADATA_DISABLED=true
  AWS_REGION="$AWS_REGION"
  BEDROCK_MODEL="$BEDROCK_MODEL"
  HOME="$HOME"
  PATH="$PATH"
)
for var in UV_CACHE_DIR UV_PROJECT_ENVIRONMENT UV_PYTHON UV_PYTHON_ARCH \
  UV_PYTHON_INSTALL_DIR UV_TOOL_BIN_DIR UV_TOOL_DIR; do
  if [ -n "${!var:-}" ]; then
    vars+=("$var=${!var}")
  fi
done
cd "$1"
exec env -i "${vars[@]}" \
  uv run --no-sync --frozen --no-dev --project "$dir" \
  python "$dir/review.py" --workspace "$1" --input "$2" --prompt "$3" --output "$4"
