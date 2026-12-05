#!/usr/bin/env bash
# Runs review.py in <workspace> with the python of the virtual environment in
# UV_PROJECT_ENVIRONMENT, which an earlier uv sync built, and an empty
# environment that holds only PATH, HOME, and the Bedrock settings, so the
# review gets no credential other than the Bedrock API key.
# AWS_EC2_METADATA_DISABLED keeps the AWS SDK from fetching runner instance
# credentials. The script execs python itself, so a signal sent to the
# script's process, such as SIGTERM from timeout, reaches python.
#
# Usage: run-review.sh <workspace> <input-dir> <prompt> <output>
set -euo pipefail

for var in AWS_BEARER_TOKEN_BEDROCK AWS_REGION BEDROCK_MODEL UV_PROJECT_ENVIRONMENT; do
  if [ -z "${!var:-}" ]; then
    echo "$var is empty" >&2
    exit 1
  fi
done

agent=$(cd "$(dirname "$0")/../agent" && pwd)
cd "$1"
exec env -i \
  AWS_BEARER_TOKEN_BEDROCK="$AWS_BEARER_TOKEN_BEDROCK" \
  AWS_EC2_METADATA_DISABLED=true \
  AWS_REGION="$AWS_REGION" \
  BEDROCK_MODEL="$BEDROCK_MODEL" \
  HOME="$HOME" \
  PATH="$PATH" \
  "$UV_PROJECT_ENVIRONMENT/bin/python" "$agent/review.py" \
  --workspace "$1" --input "$2" --prompt "$3" --output "$4"
