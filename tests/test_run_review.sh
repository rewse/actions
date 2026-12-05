#!/usr/bin/env bash
# Tests dependabot-review/scripts/run-review.sh with a fake venv python that
# prints what it got.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
script=$PWD/dependabot-review/scripts/run-review.sh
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

# The fake python records that it ran in $HOME/python-ran, then prints its
# working directory, each argument, and its environment.
venv=$fixtures/venv
mkdir -p "$venv/bin" "$fixtures/workspace" "$fixtures/input"
# shellcheck disable=SC2016 # The lines are the fake python's source, not expansions.
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'touch "$HOME/python-ran"' \
  'echo "pwd=$(pwd -P)"' \
  'printf "arg=%s\n" "$@"' \
  'env | sed "s/^/env=/"' \
  > "$venv/bin/python"
chmod +x "$venv/bin/python"
workspace=$(cd "$fixtures/workspace" && pwd -P)
input=$fixtures/input
ran=$fixtures/python-ran

# run [VAR=value]...: runs the script with the venv, the Bedrock settings,
# and other credentials and uv settings that it must not pass on. The
# arguments override the defaults.
run() {
  command rm -f "$ran"
  env HOME="$fixtures" GH_TOKEN=x AWS_ACCESS_KEY_ID=y \
    UV_CACHE_DIR="$fixtures/cache" UV_PYTHON=3.13 \
    AWS_BEARER_TOKEN_BEDROCK=key AWS_REGION=us-east-1 BEDROCK_MODEL=model \
    UV_PROJECT_ENVIRONMENT="$venv" "$@" \
    "$script" "$workspace" "$input" "$fixtures/prompt.md" "$fixtures/out.json"
}

out=$(run 2>/dev/null)
args=$(grep '^arg=' <<<"$out" | sed 's/^arg=//')

name=drops_other_variables
check [ -n "$out" ]
check [ "$(grep -cE '^env=(GH_TOKEN|AWS_ACCESS_KEY_ID|UV_[A-Z_]*)=' <<<"$out")" = 0 ]
# The fake python must see exactly the allowlist. bash itself sets PWD,
# SHLVL, and _.
names=$(grep '^env=' <<<"$out" | sed 's/^env=//; s/=.*//' |
  grep -vxE 'PWD|SHLVL|_' | LC_ALL=C sort | tr '\n' ' ')
want="AWS_BEARER_TOKEN_BEDROCK AWS_EC2_METADATA_DISABLED AWS_REGION BEDROCK_MODEL HOME PATH "
check [ "$names" = "$want" ]

name=passes_bedrock_env
for want in env=AWS_BEARER_TOKEN_BEDROCK=key env=AWS_REGION=us-east-1 \
  env=BEDROCK_MODEL=model env=AWS_EC2_METADATA_DISABLED=true \
  "env=HOME=$fixtures" "env=PATH=$PATH"; do
  check grep -qxF -- "$want" <<<"$out"
done

name=runs_in_workspace
check grep -qxF -- "pwd=$workspace" <<<"$out"

name=runs_review_py
want="$PWD/dependabot-review/agent/review.py --workspace $workspace --input $input --prompt $fixtures/prompt.md --output $fixtures/out.json"
check [ "$(tr '\n' ' ' <<<"$args")" = "$want " ]

for var in AWS_BEARER_TOKEN_BEDROCK AWS_REGION BEDROCK_MODEL UV_PROJECT_ENVIRONMENT; do
  case $var in
    AWS_BEARER_TOKEN_BEDROCK) name=requires_key ;;
    AWS_REGION) name=requires_region ;;
    BEDROCK_MODEL) name=requires_model ;;
    UV_PROJECT_ENVIRONMENT) name=requires_venv ;;
  esac
  if run "$var=" >/dev/null 2>&1; then
    check false
  else
    check [ ! -e "$ran" ]
  fi
done

exit $((failures > 0))
