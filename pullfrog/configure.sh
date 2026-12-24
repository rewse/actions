#!/usr/bin/env bash
# Applies the rewse Pullfrog settings with the Pullfrog CLI.
#
# Usage: pullfrog/configure.sh [repo...]
#
# With no arguments, configures every repository below; otherwise only the
# named ones. The account-wide settings are applied on every run. PULLFROG
# overrides the CLI command. Every change passes --yes, and enabling
# auto-merge also --ack-auto-merge, because the CLI otherwise asks for
# confirmation on a terminal. The CLI cannot set "Include PRs opened by bots",
# so that stays a console step for the public repositories.
set -euo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
read -ra pullfrog <<< "${PULLFROG:-npx -y pullfrog@0.1.152}"

# Dependabot PRs in the public repositories merge through Pullfrog, which
# needs the required checks of the "Protect main" ruleset. The repositories
# in private merge their Dependabot PRs with dependabot-review instead, and
# Pullfrog never auto-merges there: the private repositories, which cannot
# have rulesets on GitHub Free, and any public repository moved back to
# dependabot-review.
public=(actions ansible-playbooks cloudfront-waf continuum-github
  cra-github-search-live-folder dotfiles
  enecoq-data-fetcher gnucash-import-agent gnucash-quick-expense
  mac-power-monitor-mqtt outlook-to-icloud-calendar rewse-blog
  textlint-config-rewse textlint-rule-ja-space-around-phrase zenn-content)
private=(security-findings stock-price-fetcher)
# Pullfrog reviews these public repositories but never auto-merges there,
# because its auto-merge squashes and rewse/teslamate merges its upstream
# upgrade pull requests with a merge commit.
review_only=(teslamate)

# is_in <value> <list...> succeeds when <value> is one of <list>.
is_in() {
  local value=$1 item
  shift
  for item in "$@"; do
    [ "$item" = "$value" ] && return 0
  done
  return 1
}

if [ $# -eq 0 ]; then
  repos=("${public[@]}" "${private[@]}" "${review_only[@]}")
else
  repos=("$@")
  for repo in "${repos[@]}"; do
    if ! is_in "$repo" "${public[@]}" "${private[@]}" "${review_only[@]}"; then
      echo "unknown repository: $repo" >&2
      exit 1
    fi
  done
fi

"${pullfrog[@]}" config set model bedrock/byok --org rewse --yes
"${pullfrog[@]}" config set billing.mode byok --org rewse --yes

for repo in "${repos[@]}"; do
  set_repo() {
    "${pullfrog[@]}" config set "$@" --repo "rewse/$repo" --yes
  }
  set_repo review.mode agent
  set_repo review.re-review true
  set_repo review.approve true
  # An approved PR from an outside contributor would merge with no human check.
  set_repo review.non-collaborators false
  set_repo review.drafts false
  # Pullfrog would otherwise approve and merge the PRs it opens itself.
  set_repo review.own-prs false
  set_repo fix-ci.own-prs true
  set_repo fix-ci.reviewed-prs true
  set_repo address-reviews.enabled true
  set_repo mention.enabled true
  set_repo mention.non-collaborators false
  set_repo issue.mode none
  # security-findings files its issues automatically, so Pullfrog stays out.
  if [ "$repo" = security-findings ]; then
    set_repo label.enabled false
  else
    set_repo label.enabled true
  fi
  set_repo push restricted
  set_repo shell restricted
  set_repo signed-commits true
  if is_in "$repo" "${public[@]}"; then
    set_repo auto-merge true --ack-auto-merge
  else
    set_repo auto-merge false
  fi
  set_repo prompts.review --file "$dir/review-instructions.md"
  set_repo prompts.fix-ci --file "$dir/fix-ci-instructions.md"
  set_repo hooks.pre-push --file "$dir/pre-push/$repo.sh"
  # The tests reach the PostgreSQL service in pullfrog.yml through this URL.
  if [ "$repo" = gnucash-quick-expense ]; then
    set_repo env-allowlist GQE_TEST_DATABASE_URL
  fi
done

echo "In the Pullfrog console, turn on Review PRs > Include PRs opened by bots" \
  "for the public repositories: ${public[*]}" >&2
