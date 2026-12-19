#!/usr/bin/env bash
# Prints the next patch tag when everything since the latest release tag is a
# Dependabot update of the TruffleHog image to a newer upstream release that is
# at least 96 hours old, through a pull request merged at least 96 hours ago,
# a Dependabot update that only moves the pullfrog/pullfrog/pinned pin in
# pullfrog/action.yml to a newer immutable
# release that is at least 96 hours old through a pull request that
# pullfrog[bot] approved or the owner merged, or both, plus Dependabot changes
# to paths that callers never run. Otherwise prints why not and exits 1.
set -euo pipefail

rev=${1:-HEAD}
dockerfile=trufflehog/Dockerfile
repository=trufflesecurity/trufflehog
pullfrog_action=pullfrog/action.yml
pullfrog_repository=pullfrog/pullfrog
self_repository=rewse/actions
owner=rewse
reviewer='pullfrog[bot]'
bot='dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
# The whole Dockerfile, capturing the version and the digest.
pin_re='^FROM ghcr\.io/trufflesecurity/trufflehog:([0-9]+\.[0-9]+\.[0-9]+)@(sha256:[0-9a-f]{64})$'
# The pin line in pullfrog/action.yml, capturing the commit and the version.
pullfrog_pin_re='^      uses: pullfrog/pullfrog/pinned@([0-9a-f]{40})  # v([0-9]+\.[0-9]+\.[0-9]+)$'
sha_re='^[0-9a-f]{40}$'
min_age_hours=96

skip() {
  printf '%s\n' "${1:0:500}"
  exit 1
}

# Dependabot's github-actions updates touch the workflows and nothing else
# under .github/. The workflow runs this script from the latest release tag,
# so .github/scripts/ stays outside: an automatic release that changed the
# script would replace the gate for the next one. Callers run
# pullfrog/action.yml, so the checks below hold it to the pin line alone.
allowed() {
  case $1 in
    "$dockerfile" | "$pullfrog_action" | .pre-commit-config.yaml | .github/dependabot.yml | .github/workflows/* | tests/* | docs/*) return 0 ;;
    *) return 1 ;;
  esac
}

# newer <a> <b>: succeeds when version a is newer than version b.
newer() {
  local a b i
  IFS=. read -r -a a <<<"$1"
  IFS=. read -r -a b <<<"$2"
  for i in 0 1 2; do
    if [ "$((10#${a[i]}))" -ne "$((10#${b[i]}))" ]; then
      return "$((10#${a[i]} > 10#${b[i]} ? 0 : 1))"
    fi
  done
  return 1
}

# github_api <path>: prints the GitHub API response for the path under
# /repos/. The repositories are public, but runners share IP addresses, so the
# anonymous rate limit of 60 requests an hour per address can run out at any
# time. A GITHUB_TOKEN in the environment raises the limit to that of the
# workflow's token.
github_api() {
  local auth=()
  [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl --fail --silent --show-error --max-time 30 \
    -H 'Accept: application/vnd.github+json' ${auth[@]+"${auth[@]}"} \
    "https://api.github.com/repos/$1"
}

# registry_digest <version>: prints the digest that ghcr.io serves for the
# version tag. The Accept header lists the index types first, so a
# multi-platform tag yields the index digest that Dependabot pins.
registry_digest() {
  local token headers
  token=$(curl --fail --silent --show-error --max-time 30 \
    "https://ghcr.io/token?scope=repository:$repository:pull" | jq -r '.token // empty') || return 1
  [ -n "$token" ] || return 1
  headers=$(curl --fail --silent --show-error --max-time 30 --head \
    -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/$repository/manifests/$1") || return 1
  tr -d '\r' <<<"$headers" | awk 'tolower($1) == "docker-content-digest:" { print $2 }'
}

# release_published <repository> <version>: prints when the GitHub Release of
# the version was published, as GitHub records it, in UTC ISO 8601.
release_published() {
  github_api "$1/releases/tags/v$2" | jq -r '.published_at // empty'
}

# old_enough <time>: succeeds when the time is a UTC ISO 8601 time at least
# min_age_hours ago. Returns 1 for a later time and 2 for anything that is not
# such a time, such as the empty result of a failed lookup.
old_enough() {
  local epoch
  if ! [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] ||
    ! epoch=$(jq -nr --arg t "$1" '$t | fromdateiso8601'); then
    return 2
  fi
  [ "$(($(date +%s) - epoch))" -ge "$((min_age_hours * 3600))" ] || return 1
}

# check_age <name> <version> <published>: stops unless the publication time is
# a UTC ISO 8601 time at least min_age_hours ago. An empty time, as from a
# failed lookup, stops too.
check_age() {
  local status=0
  old_enough "$3" || status=$?
  [ "$status" -ne 2 ] || skip "Could not get the publication time of $1 $2 from GitHub"
  [ "$status" -eq 0 ] || skip "$1 $2 was published at $3, less than $min_age_hours hours ago"
}

# require_age <name> <repository> <version>: stops unless the GitHub Release of
# the version was published at least min_age_hours ago. A failed lookup stops
# too.
require_age() {
  local published
  published=$(release_published "$2" "$3") || published=''
  check_age "$1" "$3" "$published"
}

# require_immutable_age <name> <repository> <version>: stops unless the GitHub
# Release of the version is immutable and was published at least
# min_age_hours ago, reading both from one lookup. A failed lookup stops too.
require_immutable_age() {
  local release published immutable
  release=$(github_api "$2/releases/tags/v$3" |
    jq -r 'if type == "object" then "\(.immutable == true) \(.published_at // "")" else error("unexpected response") end') ||
    skip "Could not get the publication time of $1 $3 from GitHub"
  read -r immutable published <<<"$release"
  check_age "$1" "$3" "$published"
  [ "$immutable" = true ] || skip "$1 $3 has no immutable GitHub Release"
}

# read_pullfrog_pin <ref>: sets pullfrog_sha and pullfrog_version from the pin
# line of pullfrog/action.yml at the ref, and pullfrog_rest to the file with
# that line replaced. Fails unless exactly one line is a pin.
read_pullfrog_pin() {
  local line count=0
  pullfrog_rest=''
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line =~ $pullfrog_pin_re ]]; then
      count=$((count + 1))
      pullfrog_sha=${BASH_REMATCH[1]}
      pullfrog_version=${BASH_REMATCH[2]}
      line='<pin>'
    fi
    pullfrog_rest+=$line$'\n'
  done < <(git show "$1:$pullfrog_action" 2>/dev/null || true)
  [ "$count" -eq 1 ]
}

# git_object <path>: prints the type and SHA of the object that the git API
# response for the path points at.
git_object() {
  github_api "$pullfrog_repository/$1" |
    jq -r 'if (.object | type) == "object" then "\(.object.type) \(.object.sha)" else error("unexpected response") end'
}

# pullfrog_commit <version>: prints the commit that the Pullfrog tag of the
# version points at, following one annotated tag object.
pullfrog_commit() {
  local object type sha
  object=$(git_object "git/ref/tags/v$1") || return 1
  read -r type sha <<<"$object"
  if [ "$type" = tag ] && [[ $sha =~ $sha_re ]]; then
    object=$(git_object "git/tags/$sha") || return 1
    read -r type sha <<<"$object"
  fi
  [ "$type" = commit ] && [[ $sha =~ $sha_re ]] || return 1
  echo "$sha"
}

# merged_pull <sha>: sets pull_number and pull_merged_at, as GitHub records
# it, from the one merged pull request whose merge commit is the commit. Stops
# when there is no such pull request, or on any API error or unexpected
# response.
merged_pull() {
  local short pulls
  short=$(git rev-parse --short "$1")
  pulls=$(github_api "$self_repository/commits/$1/pulls" |
    jq -r --arg sha "$1" 'if type == "array" then [.[] | select(.merged_at != null and .merge_commit_sha == $sha)] else error("unexpected response") end | if length == 1 then "\(.[0].number) \(.[0].merged_at)" else "" end') ||
    skip "Could not get the pull request of $short from GitHub"
  [[ $pulls =~ ^([1-9][0-9]*)\ (.*)$ ]] || skip "$short did not come from a merged pull request"
  pull_number=${BASH_REMATCH[1]}
  pull_merged_at=${BASH_REMATCH[2]}
}

# approved_pull <sha>: stops unless the commit is the merge commit of a merged
# pull request that pullfrog[bot] approved at its head or the owner merged.
# Any API error or unexpected response stops too.
approved_pull() {
  local short number pull head merged_by approved
  short=$(git rev-parse --short "$1")
  merged_pull "$1"
  number=$pull_number
  pull=$(github_api "$self_repository/pulls/$number" |
    jq -r 'if (.head.sha | type) == "string" and (.head.sha | length) > 0 then "\(.head.sha) \(.merged_by.login // "")" else error("unexpected response") end') ||
    skip "Could not get the pull request of $short from GitHub"
  read -r head merged_by <<<"$pull"
  # GitHub lists reviews oldest first, and the latest approval, change request,
  # or dismissal by pullfrog[bot] at the head decides, as it does for the pull
  # request's review state. Comments and pending reviews decide nothing. One
  # page holds 100 reviews, so a full page could hide a newer one and stops.
  approved=$(github_api "$self_repository/pulls/$number/reviews?per_page=100" |
    jq -r --arg login "$reviewer" --arg head "$head" 'if type != "array" then error("unexpected response") elif length >= 100 then "many" else [.[] | select(.user.login == $login and .commit_id == $head and (.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED"))] | (last.state // "") == "APPROVED" end') ||
    skip "Could not get the pull request of $short from GitHub"
  [ "$approved" != many ] || skip "Pull request #$number has too many reviews to judge"
  [ "$approved" = true ] || [ "$merged_by" = "$owner" ] ||
    skip "Pull request #$number was neither approved by $reviewer at its head nor merged by $owner"
}

tag=$(git tag --merged "$rev" --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 || true)
[ -n "$tag" ] || skip 'No release tag found'

[ -n "$(git rev-list "$tag..$rev")" ] || skip "No commits since $tag"

# --no-renames lists both sides of a rename, so moving code out of an action
# directory cannot hide behind an allowed destination.
changed=$(git diff --name-only --no-renames "$tag" "$rev")
trufflehog_changed=false
pullfrog_changed=false
! grep -Fxq "$dockerfile" <<<"$changed" || trufflehog_changed=true
! grep -Fxq "$pullfrog_action" <<<"$changed" || pullfrog_changed=true
[ "$trufflehog_changed" = true ] || [ "$pullfrog_changed" = true ] ||
  skip "Neither $dockerfile nor $pullfrog_action changed since $tag"

# Anyone who can push to main can forge git author metadata, so the image
# itself must be an upstream TruffleHog release: pinned by digest, newer than
# the one in the latest tag, and served by ghcr.io under that version tag.
if [ "$trufflehog_changed" = true ]; then
  from=$(git show "$rev:$dockerfile" 2>/dev/null || true)
  [[ $from =~ $pin_re ]] ||
    skip "$dockerfile does not pin a ghcr.io/trufflesecurity/trufflehog version by digest"
  version=${BASH_REMATCH[1]}
  digest=${BASH_REMATCH[2]}
fi

outside=()
while IFS= read -r path; do
  allowed "$path" || outside+=("$path")
done <<<"$changed"
[ "${#outside[@]}" -eq 0 ] || skip "Changed outside the allowed paths since $tag: ${outside[*]}"

others=()
while IFS=' ' read -r sha author; do
  [ "$author" = "$bot" ] || others+=("$sha")
done < <(git log --format='%h %an <%ae>' "$tag..$rev")
[ "${#others[@]}" -eq 0 ] || skip "Commits by someone other than Dependabot since $tag: ${others[*]}"

if [ "$trufflehog_changed" = true ]; then
  released=$(git show "$tag:$dockerfile" 2>/dev/null || true)
  [[ $released =~ $pin_re ]] ||
    skip "$dockerfile in $tag does not pin a ghcr.io/trufflesecurity/trufflehog version by digest"
  released_version=${BASH_REMATCH[1]}
  newer "$version" "$released_version" ||
    skip "TruffleHog $version in $dockerfile is not newer than $released_version in $tag"

  # The lookup fails closed: no answer from ghcr.io means no tag.
  served=$(registry_digest "$version") && [ -n "$served" ] ||
    skip "Could not get the digest of trufflehog:$version from ghcr.io"
  [ "$served" = "$digest" ] ||
    skip "ghcr.io serves $served for trufflehog:$version, but $dockerfile pins $digest"

  # ghcr.io gives Dependabot no publication date, so its cooldown never holds
  # back an image update. Wait out the minimum package age here instead, which
  # leaves time for a compromised upstream release to be found and pulled
  # before callers receive it. The workflow's daily run tags the image once it
  # is old enough. This lookup fails closed too.
  require_age TruffleHog "$repository" "$version"

  # Whoever can push to the image repository can move the version tag to a
  # new digest after the upstream release, and Dependabot then pins that
  # digest, so the release's age says nothing about how long the pinned
  # digest has been out. The pull request that last changed the Dockerfile
  # brought in the digest, and GitHub's merge time, which git metadata cannot
  # forge, must be min_age_hours old too. This lookup fails closed as well.
  dockerfile_commit=$(git log -1 --format=%H "$tag..$rev" -- "$dockerfile")
  [ -n "$dockerfile_commit" ] || skip "No commit changed $dockerfile since $tag"
  merged_pull "$dockerfile_commit"
  status=0
  old_enough "$pull_merged_at" || status=$?
  [ "$status" -ne 2 ] ||
    skip "Could not get the pull request of $(git rev-parse --short "$dockerfile_commit") from GitHub"
  [ "$status" -eq 0 ] ||
    skip "Pull request #$pull_number that last changed $dockerfile was merged at $pull_merged_at, less than $min_age_hours hours ago"
fi

# As with the image, the pin itself must be an upstream Pullfrog release: the
# only change to pullfrog/action.yml, newer than the one in the latest tag,
# the commit of that release tag, immutable, and at least 96 hours old.
if [ "$pullfrog_changed" = true ]; then
  read_pullfrog_pin "$rev" ||
    skip "$pullfrog_action does not pin $pullfrog_repository/pinned by commit SHA"
  sha=$pullfrog_sha
  version=$pullfrog_version
  rest=$pullfrog_rest
  read_pullfrog_pin "$tag" ||
    skip "$pullfrog_action in $tag does not pin $pullfrog_repository/pinned by commit SHA"
  [ "$rest" = "$pullfrog_rest" ] ||
    skip "$pullfrog_action changed outside the $pullfrog_repository/pinned pin since $tag"
  newer "$version" "$pullfrog_version" ||
    skip "Pullfrog $version in $pullfrog_action is not newer than $pullfrog_version in $tag"

  # Every lookup below fails closed.
  commit=$(pullfrog_commit "$version") ||
    skip "Could not get the commit of $pullfrog_repository v$version from GitHub"
  [ "$commit" = "$sha" ] ||
    skip "$pullfrog_repository v$version is $commit, but $pullfrog_action pins $sha"

  # An immutable release keeps its tag on the commit checked above.
  require_immutable_age Pullfrog "$pullfrog_repository" "$version"

  # A genuine upstream release can still loosen what the Pullfrog review
  # approves, and neither the pin nor git author metadata, which anyone who
  # can push to main can forge, shows whether it does. The review of the
  # Dependabot pull request is that judgment, so each commit that touched the
  # file must come from a merged pull request that pullfrog[bot] approved at
  # its head commit or that the owner merged after reviewing it.
  pullfrog_commits=()
  while IFS= read -r commit_sha; do
    pullfrog_commits+=("$commit_sha")
  done < <(git log --format=%H "$tag..$rev" -- "$pullfrog_action")
  [ "${#pullfrog_commits[@]}" -gt 0 ] ||
    skip "No commit changed $pullfrog_action since $tag"
  for commit_sha in "${pullfrog_commits[@]}"; do
    approved_pull "$commit_sha"
  done
fi

IFS=. read -r major minor patch <<<"${tag#v}"
echo "v$major.$minor.$((patch + 1))"
