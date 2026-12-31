# actions

GitHub Actions shared by the [rewse](https://github.com/rewse) repositories.

## dependabot-review

The rewse repositories use this action only in the private ones, whose Dependabot PRs Pullfrog cannot merge because GitHub Free gives private repositories no rulesets. The public repositories moved to [Pullfrog](#pullfrog). To move a public repository back, revert the commit that deleted its `.github/workflows/dependabot-review.yml`, which still finds the Dependabot secrets and the App installation. Then move the repository from the `public` to the `private` list in `pullfrog/configure.sh` and run `pullfrog/configure.sh <repo>`, which turns off Pullfrog's auto-merge for it and keeps it off on later runs, and turn off Review PRs > Include PRs opened by bots in the Pullfrog console, so the two do not both judge its Dependabot PRs.

Rates the risk of a Dependabot PR with a model on [Amazon Bedrock](https://aws.amazon.com/bedrock/), run as a [Strands Agents](https://strandsagents.com/) agent, and squash-merges the PR when every condition holds:

- Every updated dependency is a patch or minor update, or a Docker image whose tag stays the same and whose digest changes, which the diff must confirm. A major update or an unknown update type anywhere in a grouped PR rates the whole PR high without asking the model.
- The model rates the risk low after reading the changelog, the diff, and how the repository uses the dependency.
- Every check outside the calling workflow passes within 30 minutes.

Each run posts its rating as a new PR comment, which it updates with the merge outcome, so the PR keeps the history of earlier ratings. The action also labels the PR `risk:low`, `risk:medium`, or `risk:high`. The PR body and diff come from upstream, so the agent gets three read-only tools, `read_file`, `list_directory`, and `grep`, which run no shell and refuse any path outside a copy of the checkout without `.git` and the PR body, diff, and metadata. The review runs under `env -i` with only `PATH`, `HOME`, the Bedrock API key, the Region, the model ID, and `AWS_EC2_METADATA_DISABLED=true`, so it holds no credential besides the Bedrock API key and cannot fetch the runner's instance credentials. The model returns its verdict as Strands structured output, a tool call with a fixed schema, so text in the PR body or diff that looks like a verdict is never parsed as one. The action then checks the types, caps the length of what it posts, and discards a verdict whose text holds the API key, even split up or encoded in base64 or hex, or anything shaped like a GitHub token or a PEM block. The merge uses a GitHub App token so that the push to the default branch starts its workflows, which a merge with `GITHUB_TOKEN` would not. GitHub credits the PR author as the author of a squash commit, so the merged commit stays attributed to `dependabot[bot]`. The calling repository must allow squash merging. When GitHub refuses the merge because the base branch moved, as it does when several Dependabot PRs in one repository merge at the same moment, the action tries again up to three more times, 15 seconds apart.

```yaml
name: Dependabot Review

on:
  pull_request:
    types: [opened, synchronize, reopened]

permissions:
  contents: read

concurrency:
  group: dependabot-review-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  review:
    name: Review
    if: github.event.pull_request.user.login == 'dependabot[bot]'
    runs-on: ubuntu-latest
    timeout-minutes: 50
    permissions:
      actions: read
      checks: read
      contents: read
      issues: write
      pull-requests: write
      statuses: read
    steps:
      - name: Review the Dependabot PR
        uses: rewse/actions/dependabot-review@<commit SHA>  # vX.Y.Z
        with:
          app-client-id: ${{ secrets.DEPENDABOT_APP_CLIENT_ID }}
          app-private-key: ${{ secrets.DEPENDABOT_APP_PRIVATE_KEY }}
          bedrock-api-key: ${{ secrets.BEDROCK_API_KEY }}
```

| Input | Default | Description |
|---|---|---|
| `app-client-id` | | Client ID of the GitHub App that merges the PR |
| `app-private-key` | | Private key of the GitHub App that merges the PR |
| `aws-region` | `us-east-1` | AWS Region of the Bedrock endpoint |
| `bedrock-api-key` | | Amazon Bedrock API key |
| `bedrock-model` | `global.anthropic.claude-sonnet-5-5` | Bedrock model ID or system-defined inference profile ID, such as a `global.` or `us.` cross-Region profile, to rate the risk with. The IAM policy in `bedrock-user.yaml` does not allow application inference profiles |
| `dry-run` | `false` | When `true`, rate and comment but never merge; any value other than `true` or `false` fails the run |

| Output | Description |
|---|---|
| `outcome` | What happened to the PR, as written in the comment |
| `risk` | The risk rating: `low`, `medium`, or `high`, or `skipped` when someone other than Dependabot started the run |

Workflows started by Dependabot read only Dependabot secrets, so register `DEPENDABOT_APP_CLIENT_ID`, `DEPENDABOT_APP_PRIVATE_KEY`, and `BEDROCK_API_KEY` under Settings → Secrets and variables → Dependabot in each repository. The App needs Contents: Read and write, Pull requests: Read and write, and Metadata: Read-only, and must be installed on the repository.

The Bedrock API key belongs to an IAM user named `dependabot-review` that may only invoke models. Create the user and its key with credentials that can deploy CloudFormation stacks and manage IAM in the AWS account:

1. Deploy the user: `aws cloudformation deploy --template-file dependabot-review/infra/bedrock-user.yaml --stack-name dependabot-review --capabilities CAPABILITY_NAMED_IAM`
2. Issue the key: `aws iam create-service-specific-credential --user-name dependabot-review --service-name bedrock.amazonaws.com`. Without `--credential-age-days`, the key never expires.
3. Register the `ServiceCredentialSecret` from the output as the Dependabot secret `BEDROCK_API_KEY`.

Access to the model in `bedrock-model` must also be enabled in the account, in the Region in `aws-region`. A cross-Region inference profile such as a `global.` one can serve a request from any of several Regions, which is why the IAM policy in `bedrock-user.yaml` allows every Region, and an Anthropic model may first need a one-time use case submission and AWS Marketplace subscription in the account.

The action rates and merges only when Dependabot opened the PR and started the run, whatever the caller's job condition says. A push by anyone else to a Dependabot PR, or a PR that someone else opened, makes the action skip the model, remove the risk labels, post `Risk: skipped`, and leave the PR for manual review without failing. An empty key in a run that Dependabot started is a misconfiguration and fails the job.

The App private key and the Bedrock API key have no expiry. Rotate them when someone who could read them leaves or when a leak is suspected. For the App, generate a new private key, update the Dependabot secret in every repository, and delete the old key in the App settings. For Bedrock, issue a new key with the command in step 2, update `BEDROCK_API_KEY` in every repository, and then delete the old key with `aws iam delete-service-specific-credential --user-name dependabot-review --service-specific-credential-id <ID>`, taking the ID from `aws iam list-service-specific-credentials --user-name dependabot-review --service-name bedrock.amazonaws.com`.

To move a caller from v1, which used Kiro CLI, to v2, register `BEDROCK_API_KEY` as above, replace the `kiro-api-key` input with `bedrock-api-key` and drop `kiro-model` (use `bedrock-model` to pick a model), and then delete the `KIRO_API_KEY` Dependabot secret.

## pullfrog

`pullfrog/` holds the action that runs [Pullfrog](https://pullfrog.com/) and the settings that Pullfrog uses in the rewse repositories, where it reviews pull requests, fixes failing CI on them, and labels new issues. Pullfrog does not start a CI fix when the failing commit is by a bot, so on a Dependabot PR ask for one with `@pullfrog fix the failing check`. In the public repositories it also approves Dependabot PRs and the owner's own PRs, and GitHub auto-merge squash-merges them once the required checks of the `Protect main` ruleset pass.

- `pullfrog/configure.sh [repo...]` applies the settings with the Pullfrog CLI to every listed repository, or only to the named ones. It sets every value except Review PRs > Include PRs opened by bots, which the CLI cannot set; turn that on in the Pullfrog console for each public repository.
- `pullfrog/review-instructions.md` and `pullfrog/fix-ci-instructions.md` are the custom instructions for reviews and CI fixes.
- `pullfrog/pre-push/<repo>.sh` is each repository's pre-push hook, which runs the checks in its `AGENTS.md` that work on `ubuntu-latest`.
- `pullfrog/infra/bedrock-user.yaml` defines the IAM user `pullfrog`, which owns the Amazon Bedrock API key that each repository holds as the Actions secret `AWS_BEARER_TOKEN_BEDROCK`. Deploy it with `aws cloudformation deploy --template-file pullfrog/infra/bedrock-user.yaml --stack-name pullfrog-bedrock-user --capabilities CAPABILITY_NAMED_IAM`, then issue the key with `aws iam create-service-specific-credential --user-name pullfrog --service-name bedrock.amazonaws.com`.

To add a repository, add it to the `public`, `private`, or `review_only` list in `configure.sh` and add its pre-push hook; `review_only` holds public repositories where Pullfrog reviews but never auto-merges. Then push its `.github/workflows/pullfrog.yml` to the default branch, which makes the repository active in Pullfrog, and run `pullfrog/configure.sh <repo>`; the CLI rejects a repository that is not active yet. Until the script runs, Pullfrog uses its defaults, which never approve or merge.

`pullfrog/action.yml` runs the Pullfrog agent at the release it pins by commit SHA, so every repository runs the same release. Each repository's `.github/workflows/pullfrog.yml` calls it with the prompt that the Pullfrog server dispatches and passes the Bedrock settings in the step's `env`:

```yaml
- name: Run agent
  uses: rewse/actions/pullfrog@vX.Y.Z
  with:
    prompt: ${{ inputs.prompt }}
  env:
    AWS_BEARER_TOKEN_BEDROCK: ${{ secrets.AWS_BEARER_TOKEN_BEDROCK }}
    AWS_REGION: us-east-1
    BEDROCK_MODEL_ID: global.openai.gpt-6.2-sol
```

The caller workflow keeps the `workflow_dispatch` inputs `prompt` and `name` and the job permission `id-token: write`, because Pullfrog's server dispatches the workflow with those inputs and authenticates the run with an OIDC token.

Dependabot updates the pin in `rewse/actions` in a pull request of its own, which Pullfrog reviews by the same rules as any other update, except that it holds a release that makes approval or merging less strict. Once the merged update passes the gate described in `AGENTS.md`, which requires that Pullfrog approved the pull request at its head or the owner merged it, and that the Pullfrog release is immutable and was published at least 96 hours earlier, it is tagged as a patch release automatically, and the repositories pick it up through their own Dependabot updates of this action, whose reviews do not judge that Pullfrog release again.

Pullfrog's review holds a release that makes approval or merging less strict. Pullfrog's releases are cumulative, so every later release would be held too, and staying on an older release is not an option. To adopt a held release, first add a rule to `pullfrog/review-instructions.md` or a setting to `pullfrog/configure.sh` that cancels the less strict behavior, then merge the update. Do not stop the updates with `ignore` in `.github/dependabot.yml`, because that also blocks the bug fixes and the stricter checks in later releases.

## setup-safe-chain

Installs [Aikido Safe Chain](https://github.com/AikidoSec/safe-chain) from the newest release that is published, stable, immutable, and at least `cooldown-hours` old. The installer comes from that release's assets, so the binary is checked against the SHA256 embedded in it, and a new Safe Chain release is picked up on its own once the cooldown passes.

```yaml
- name: Setup Aikido Safe Chain
  uses: rewse/actions/setup-safe-chain@<commit SHA>  # vX.Y.Z
```

| Input | Default | Description |
|---|---|---|
| `cooldown-hours` | `96` | Minimum age in hours of the release to install |

| Output | Description |
|---|---|
| `version` | The installed Safe Chain version |

The step fails when no release meets the conditions or when the GitHub API cannot be reached.

## trufflehog

Scans the whole history of `main` for secrets with the [TruffleHog](https://github.com/trufflesecurity/trufflehog) image pinned by tag and digest in `trufflehog/Dockerfile`. Dependabot updates the tag and the digest together, and an image update with nothing else to release is tagged as a patch release automatically once the upstream release is 96 hours old, so callers follow new TruffleHog releases through their own Dependabot updates of this action. The action runs `trufflehog git` with `--branch refs/remotes/origin/remotes/origin/main --fail --fail-on-scan-errors --no-update --github-actions` and fails when it finds a secret or cannot scan. Check out the full history first with `fetch-depth: 0`, which also fetches `origin/main` when the run is on another branch or a pull request. The action scans `main` in that case too, not the branch that is checked out.

```yaml
- uses: actions/checkout@<commit SHA>  # vX.Y.Z
  with:
    fetch-depth: 0
    persist-credentials: false

- uses: rewse/actions/trufflehog@<commit SHA>  # vX.Y.Z
  with:
    extra-args: --exclude-detectors=lob --results=verified,unknown
```

| Input | Default | Description |
|---|---|---|
| `extra-args` | `""` | Extra TruffleHog arguments, separated by spaces |

## Development

Run the unit tests with `for t in tests/test_*.sh; do "$t" || exit 1; done`. Tag releases as `vX.Y.Z` so Dependabot can update callers that pin a commit SHA; the tag push publishes the release with notes from git-cliff. `auto-tag.yml` tags a TruffleHog image update or a Pullfrog pin update automatically under the conditions in [AGENTS.md](AGENTS.md#releases).

## License

[MIT](LICENSE)
