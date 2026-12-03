#!/usr/bin/env bash
# Tests dependabot-review/run-review.sh with a fake uv that prints what it got.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
script=$PWD/dependabot-review/run-review.sh
fixtures=$(mktemp -d)
trap 'rm -rf "$fixtures"' EXIT
failures=0

check() {
  if "$@"; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    failures=$((failures + 1))
  fi
}

# The fake uv records that it ran in $HOME/uv-ran, then prints its working
# directory, each argument, and its environment.
mkdir -p "$fixtures/bin" "$fixtures/workspace" "$fixtures/input"
# shellcheck disable=SC2016 # The lines are the fake uv's source, not expansions.
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'touch "$HOME/uv-ran"' \
  'echo "pwd=$(pwd -P)"' \
  'printf "arg=%s\n" "$@"' \
  'env | sed "s/^/env=/"' \
  > "$fixtures/bin/uv"
chmod +x "$fixtures/bin/uv"
workspace=$(cd "$fixtures/workspace" && pwd -P)
input=$fixtures/input
ran=$fixtures/uv-ran

# run [VAR=value]...: runs the script with the fake uv first on PATH, the
# Bedrock settings, and other credentials that it must not pass on. The
# arguments override the defaults.
run() {
  command rm -f "$ran"
  env PATH="$fixtures/bin:$PATH" HOME="$fixtures" \
    GH_TOKEN=x AWS_ACCESS_KEY_ID=y \
    AWS_BEARER_TOKEN_BEDROCK=key AWS_REGION=us-east-1 BEDROCK_MODEL=model \
    UV_PROJECT_ENVIRONMENT="$fixtures/venv" "$@" \
    "$script" "$workspace" "$input" "$fixtures/prompt.md" "$fixtures/out.json"
}

out=$(run 2>/dev/null)
args=$(grep '^arg=' <<<"$out" | sed 's/^arg=//')

name=drops_other_credentials
check [ -n "$out" ]
check [ "$(grep -cE '^env=(GH_TOKEN|AWS_ACCESS_KEY_ID)=' <<<"$out")" = 0 ]

name=passes_bedrock_env
for want in env=AWS_BEARER_TOKEN_BEDROCK=key env=AWS_REGION=us-east-1 \
  env=BEDROCK_MODEL=model env=AWS_EC2_METADATA_DISABLED=true \
  "env=HOME=$fixtures" "env=UV_PROJECT_ENVIRONMENT=$fixtures/venv"; do
  check grep -qxF -- "$want" <<<"$out"
done

name=runs_in_workspace
check grep -qxF -- "pwd=$workspace" <<<"$out"

name=runs_review_py_frozen
want="run --no-sync --frozen --no-dev --project $PWD/dependabot-review python $PWD/dependabot-review/review.py"
check [ "$(head -n 8 <<<"$args" | tr '\n' ' ')" = "$want " ]

name=passes_paths
want="--workspace $workspace --input $input --prompt $fixtures/prompt.md --output $fixtures/out.json"
check [ "$(tail -n 8 <<<"$args" | tr '\n' ' ')" = "$want " ]

for var in AWS_BEARER_TOKEN_BEDROCK AWS_REGION BEDROCK_MODEL; do
  case $var in
    AWS_BEARER_TOKEN_BEDROCK) name=requires_key ;;
    AWS_REGION) name=requires_region ;;
    BEDROCK_MODEL) name=requires_model ;;
  esac
  if run "$var=" >/dev/null 2>&1; then
    check false
  else
    check [ ! -e "$ran" ]
  fi
done

exit $((failures > 0))
