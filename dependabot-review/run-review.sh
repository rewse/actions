#!/usr/bin/env bash
# Runs review.py in <workspace> with an empty environment that holds only
# PATH, HOME, the Bedrock settings, and UV_PROJECT_ENVIRONMENT, so the review
# gets no credential other than the Bedrock API key. AWS_EC2_METADATA_DISABLED
# keeps the AWS SDK from fetching runner instance credentials. uv runs the
# environment that an earlier uv sync built, without syncing it again.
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
if [ -n "${UV_PROJECT_ENVIRONMENT:-}" ]; then
  vars+=(UV_PROJECT_ENVIRONMENT="$UV_PROJECT_ENVIRONMENT")
fi
cd "$1"
exec env -i "${vars[@]}" \
  uv run --no-sync --frozen --no-dev --project "$dir" \
  python "$dir/review.py" --workspace "$1" --input "$2" --prompt "$3" --output "$4"
