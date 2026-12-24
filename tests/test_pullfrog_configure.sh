#!/usr/bin/env bash
# Tests pullfrog/configure.sh against a stub Pullfrog CLI that records its
# arguments, one call per line.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
script=pullfrog/configure.sh
failures=0

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/pullfrog" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$PULLFROG_LOG"
EOF
chmod +x "$tmp/pullfrog"

public=(actions ansible-playbooks cloudfront-waf continuum-github
  cra-github-search-live-folder dotfiles
  enecoq-data-fetcher gnucash-import-agent gnucash-quick-expense
  mac-power-monitor-mqtt outlook-to-icloud-calendar rewse-blog
  textlint-config-rewse textlint-rule-ja-space-around-phrase zenn-content)
private=(security-findings stock-price-fetcher)
review_only=(teslamate)
all=("${public[@]}" "${private[@]}" "${review_only[@]}")

# run <log> [repo...] runs the script with the stub and sets $status.
run() {
  local log=$1
  shift
  : > "$log"
  PULLFROG="$tmp/pullfrog" PULLFROG_LOG="$log" "$script" "$@" > /dev/null 2>&1
  status=$?
}

# has <name> <log> <line> checks that <log> holds exactly <line>.
has() {
  local name=$1 log=$2 line=$3
  if grep -qxF -- "$line" "$log"; then
    echo "ok   $name"
  else
    echo "FAIL $name: no call '$line'"
    failures=$((failures + 1))
  fi
}

# lacks <name> <log> <text> checks that no line of <log> holds <text>.
lacks() {
  local name=$1 log=$2 text=$3
  if grep -qF -- "$text" "$log"; then
    echo "FAIL $name: unexpected call '$(grep -F -- "$text" "$log" | head -1)'"
    failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

# only <name> <log> <text> <suffix> checks that every line of <log> holding
# <text> ends with <suffix>.
only() {
  local name=$1 log=$2 text=$3 suffix=$4 line
  while IFS= read -r line; do
    if [[ "$line" == *"$text"* && "$line" != *"$suffix" ]]; then
      echo "FAIL $name: unexpected call '$line'"
      failures=$((failures + 1))
      return
    fi
  done < "$log"
  echo "ok   $name"
}

log=$tmp/all.log
run "$log"
if [ "$status" -ne 0 ]; then
  echo "FAIL runs_for_all_repos: exit $status"
  failures=$((failures + 1))
fi

has org_model "$log" "config set model bedrock/byok --org rewse --yes"
has org_billing "$log" "config set billing.mode byok --org rewse --yes"

common=("review.mode agent" "review.re-review true" "review.approve true"
  "review.non-collaborators false" "review.drafts false" "review.own-prs false"
  "fix-ci.own-prs true" "fix-ci.reviewed-prs true"
  "address-reviews.enabled true" "mention.enabled true"
  "mention.non-collaborators false" "issue.mode none" "push restricted"
  "shell restricted" "signed-commits true")
for repo in "${all[@]}"; do
  for setting in "${common[@]}"; do
    has "${repo}_${setting%% *}" "$log" \
      "config set $setting --repo rewse/$repo --yes"
  done
  has "${repo}_review_prompt" "$log" \
    "config set prompts.review --file $PWD/pullfrog/review-instructions.md --repo rewse/$repo --yes"
  has "${repo}_fix_ci_prompt" "$log" \
    "config set prompts.fix-ci --file $PWD/pullfrog/fix-ci-instructions.md --repo rewse/$repo --yes"
  has "${repo}_pre_push" "$log" \
    "config set hooks.pre-push --file $PWD/pullfrog/pre-push/$repo.sh --repo rewse/$repo --yes"
done

for repo in "${public[@]}"; do
  has "${repo}_auto_merge_on" "$log" \
    "config set auto-merge true --ack-auto-merge --repo rewse/$repo --yes"
done
for repo in "${private[@]}" "${review_only[@]}"; do
  has "${repo}_auto_merge_off" "$log" "config set auto-merge false --repo rewse/$repo --yes"
  lacks "${repo}_never_auto_merge_on" "$log" "auto-merge true --ack-auto-merge --repo rewse/$repo --yes"
done
lacks security_findings_never_label_on "$log" \
  "config set label.enabled true --repo rewse/security-findings --yes"

# Every hook resolves uvx and ad hoc uv run --with packages under the 4-day
# cooldown, which Safe Chain enforces and would otherwise fail the hook.
for hook in pullfrog/pre-push/*.sh; do
  if grep -nE '^(uvx|uv run --with)' "$hook" > /dev/null; then
    echo "FAIL $(basename "$hook" .sh)_cooldown: $(grep -nE '^(uvx|uv run --with)' "$hook" | head -1)"
    failures=$((failures + 1))
  else
    echo "ok   $(basename "$hook" .sh)_cooldown"
  fi
done

# On Pullfrog's runner uv, uvx and npm resolve to the hosted toolcache ahead of
# the shims setup-safe-chain installs, so every hook that runs them puts the
# shims first or its installs skip Safe Chain's scan.
for hook in pullfrog/pre-push/*.sh; do
  grep -qE '(^|[[:space:]])(uv|uvx|npm|npx)[[:space:]]' "$hook" || continue
  # shellcheck disable=SC2016 # The patterns are the hook's literal lines, not expansions.
  if grep -qxF 'test -d "$HOME/.safe-chain/shims"' "$hook" &&
    grep -qxF 'export PATH="$HOME/.safe-chain/shims:$PATH"' "$hook"; then
    echo "ok   $(basename "$hook" .sh)_safe_chain_shims"
  else
    echo "FAIL $(basename "$hook" .sh)_safe_chain_shims: the shims are not put first on PATH"
    failures=$((failures + 1))
  fi
done

# These repositories' test and release workflows run npm ci with Safe Chain's
# 96-hour minimum package age, so their hooks must install the same way before
# running the locked packages.
for repo in textlint-config-rewse textlint-rule-ja-space-around-phrase; do
  hook=pullfrog/pre-push/$repo.sh
  if grep -qxF 'SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS=96 npm ci' "$hook" &&
    ! grep -qF -- '--safe-chain-skip-minimum-package-age' "$hook"; then
    echo "ok   ${repo}_npm_ci_package_age"
  else
    echo "FAIL ${repo}_npm_ci_package_age: $(grep -n 'npm ci' "$hook" | head -1)"
    failures=$((failures + 1))
  fi
done

for repo in "${all[@]}"; do
  if [ "$repo" = security-findings ]; then
    has "${repo}_label_off" "$log" "config set label.enabled false --repo rewse/$repo --yes"
  else
    has "${repo}_label_on" "$log" "config set label.enabled true --repo rewse/$repo --yes"
  fi
done

has gnucash_quick_expense_env_allowlist "$log" \
  "config set env-allowlist GQE_TEST_DATABASE_URL --repo rewse/gnucash-quick-expense --yes"
only env_allowlist_only_gnucash_quick_expense "$log" \
  " env-allowlist " "--repo rewse/gnucash-quick-expense --yes"

for repo in "${all[@]}"; do
  if [ ! -f "pullfrog/pre-push/$repo.sh" ]; then
    echo "FAIL ${repo}_pre_push_exists: no pullfrog/pre-push/$repo.sh"
    failures=$((failures + 1))
  elif [ ! -x "pullfrog/pre-push/$repo.sh" ]; then
    echo "FAIL ${repo}_pre_push_executable: pullfrog/pre-push/$repo.sh"
    failures=$((failures + 1))
  fi
done

log=$tmp/one.log
run "$log" zenn-content
if [ "$status" -ne 0 ]; then
  echo "FAIL runs_for_one_repo: exit $status"
  failures=$((failures + 1))
fi
has one_repo_configured "$log" "config set review.mode agent --repo rewse/zenn-content --yes"
only one_repo_only "$log" "--repo " "--repo rewse/zenn-content --yes"

log=$tmp/unknown.log
run "$log" no-such-repo
if [ "$status" -eq 0 ]; then
  echo "FAIL rejects_unknown_repo: exit 0"
  failures=$((failures + 1))
else
  echo "ok   rejects_unknown_repo"
fi
if [ -s "$log" ]; then
  echo "FAIL unknown_repo_calls_nothing: $(head -1 "$log")"
  failures=$((failures + 1))
else
  echo "ok   unknown_repo_calls_nothing"
fi

exit $((failures > 0))
