# Pullfrog への移行 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 16 リポジトリで PR レビュー、CI 修正、Issue のラベル付けを Pullfrog に任せ、public リポジトリでは Dependabot と所有者の PR を Pullfrog の承認で自動マージする。

**Architecture:** `rewse/actions` に Bedrock 用 IAM ユーザーのテンプレート、Pullfrog の設定を CLI で流すスクリプト、custom instructions の本文を置く。各リポジトリには `pullfrog.yml` を置き、public リポジトリからは `dependabot-review.yml` を外す。console でしか設定できない項目と、admin 権限やブラウザーが要る作業は所有者が行う。

**Tech Stack:** GitHub Actions、Pullfrog（`pullfrog/pullfrog` action と `pullfrog` CLI）、AWS CloudFormation、Amazon Bedrock、bash、gh CLI、1Password CLI。

**Spec:** `docs/superpowers/archive/specs/2026-12-05-pullfrog-migration-design.md`

## Global Constraints

- public リポジトリ（14 個）: `actions`、`ansible-playbooks`、`cloudfront-waf`、`continuum-github`、`dotfiles`、`enecoq-data-fetcher`、`gnucash-import-agent`、`gnucash-quick-expense`、`mac-power-monitor-mqtt`、`outlook-to-icloud-calendar`、`rewse-blog`、`textlint-config-rewse`、`textlint-rule-ja-space-around-phrase`、`zenn-content`。`dotfiles` のローカル clone は `~/git/chezmoi`。
- private リポジトリ（2 個）: `security-findings`、`stock-price-fetcher`。`dependabot-review.yml` を残す。
- `uses:` はすべて commit SHA と `# vX.Y.Z` で固定する。`pullfrog/pullfrog` は `3207e8e5d5908a538e44a1ccf36ef9e14002e400  # v0.1.152`（2026-11-29 公開、96 時間以上前）、`actions/checkout` は `3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1`、`astral-sh/setup-uv` は `1db35dd8eee11c5894872e0b383ae6c406cf738d  # v10.4.0`、`rewse/actions/setup-safe-chain` は `50481d31cf947dfb5e1af81cd829c903a33a549e  # v2.0.1`、`actions/setup-node` は `949feb2413d6458794dcd2491c4babbbce0c15c1  # v7.1.0`。
- workflow のトップレベル `permissions` は `contents: read`。それ以上はジョブで与える。`actions/checkout` には `persist-credentials: false`。ジョブには `name` を付ける。
- Bedrock: `AWS_REGION=us-east-1`、`BEDROCK_MODEL_ID=global.anthropic.claude-opus-5-5`、Actions secret 名 `AWS_BEARER_TOKEN_BEDROCK`。キーは Pullfrog の secret store に置かない。
- IAM ユーザー名 `pullfrog`、テンプレート `pullfrog/infra/bedrock-user.yaml`、スタック名 `pullfrog-bedrock-user`。
- pre-commit の共通コマンド: `UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files`。
- 外部への書き込み（`git push`、`gh secret set`、`gh api -X PATCH`、`pullfrog config set`）は、所有者の承認を得てから行う。
- コミットメッセージは Conventional Commits、英語。コードコメントは英語。

## Review Focus

- `pullfrog` CLI が `--repo` で public と private を取り違えると、private で Auto-merge やボットの PR のレビューがオンになり、dependabot-review と二重判定になる。Task 2 のテストで、private 2 個に `auto-merge false` が渡ることを確かめる。
- `security-findings` でラベル付けがオンになると、自動起票の Issue に Pullfrog が触れる。Task 2 のテストで、`security-findings` にだけ `label.enabled false` が渡ることを確かめる。
- pre-push フックに `ubuntu-latest` で動かないコマンドが入ると、Pullfrog の CI 修正が毎回 push できなくなる。Task 6 の実地確認で、各リポジトリのフックを一度ずつ動かす。
- Safe Chain や `UV_EXCLUDE_NEWER` が Pullfrog のサンドボックスに届かないと、pre-commit の環境作成で 96 時間未満のパッケージが入る、または拒否されて失敗する。Task 6 の実地確認でフックのログを見る。
- `pullfrog.yml` の dispatch 入力（`prompt`、`name`）を変えると、Pullfrog のサーバーからの dispatch が失敗する。Task 4 で入力名を Pullfrog の雛形どおりに保つ。

---

### Task 1: Bedrock 用 IAM ユーザーのテンプレート

**Files:**
- Create: `pullfrog/infra/bedrock-user.yaml`

**Interfaces:**
- Produces: スタック `pullfrog-bedrock-user`、IAM ユーザー `pullfrog`、Output `UserName`。

- [ ] **Step 1: `pullfrog/infra/bedrock-user.yaml` を書く**

`dependabot-review/infra/bedrock-user.yaml` と同じ構成で、`UserName: pullfrog`、ポリシー名 `bedrock-invoke`、Statement `InvokeModels`（`bedrock:InvokeModel`、`bedrock:InvokeModelWithResponseStream`、同じ 2 つの Resource）と `CallWithBearerToken` を持たせる。`Description` には Pullfrog が使うキーであることと、`aws iam create-service-specific-credential --user-name pullfrog --service-name bedrock.amazonaws.com` での発行方法を書く。

- [ ] **Step 2: 検証する**

Run: `git add pullfrog && uvx pre-commit run --all-files && for t in tests/test_*.sh; do "$t" || exit 1; done`
Expected: AWS CloudFormation Linter を含む全フックが Passed、全テストが成功（`test_action_paths.sh` と `test_dependabot_coverage.sh` は `action.yml` を持つディレクトリだけを見るので、`pullfrog/` は対象にならない）。

- [ ] **Step 3: Commit**

```bash
git commit -m "feat: add the IAM user that owns the Pullfrog Bedrock API key"
```

### Task 2: Pullfrog の設定スクリプトと instructions

**Files:**
- Create: `pullfrog/configure.sh`
- Create: `pullfrog/review-instructions.md`
- Create: `pullfrog/fix-ci-instructions.md`
- Create: `pullfrog/pre-push/<repo>.sh`（16 個）
- Create: `tests/test_pullfrog_configure.sh`
- Modify: `.github/workflows/test.yml`（`- run: tests/test_pullfrog_configure.sh` を追加）

**Interfaces:**
- Produces: `pullfrog/configure.sh [repo...]`。引数なしなら 16 個すべてに、引数があればその repo 名だけに設定を流す。`PULLFROG` 環境変数で CLI のコマンドを差し替えられる（既定は `npx -y pullfrog@<固定バージョン>`）。

- [ ] **Step 1: 失敗するテストを書く**

`tests/test_pullfrog_configure.sh` は、引数を 1 行ずつ記録するスタブを `PULLFROG` に渡して `configure.sh` を実行し、記録を検証する。既存の `tests/test_check_dry_run.sh` と同じ `expect` 形式で、次を確かめる。

- `--org rewse` に `model bedrock/byok`（Step 3 で `pullfrog config describe model` が示す Bedrock の値に合わせる）と `billing.mode byok` が渡る。
- 16 個すべての `--repo rewse/<repo>` に `review.mode agent`、`review.re-review true`、`review.approve true`、`review.non-collaborators false`、`review.drafts false`、`review.own-prs false`、`fix-ci.own-prs true`、`fix-ci.reviewed-prs true`、`address-reviews.enabled true`、`mention.enabled true`、`mention.non-collaborators false`、`issue.mode none`、`push restricted`、`shell restricted`、`signed-commits true` が渡る。
- public 14 個に `auto-merge true`、private 2 個に `auto-merge false` が渡る。
- `security-findings` に `label.enabled false`、ほかの 15 個に `label.enabled true` が渡る。
- `gnucash-quick-expense` にだけ `env-allowlist GQE_TEST_DATABASE_URL` が渡る。
- `prompts.review` と `prompts.fix-ci` が `--file` で instructions のファイルを渡し、`hooks.pre-push` が `--file pullfrog/pre-push/<repo>.sh` を渡す。
- 引数に `zenn-content` だけを渡すと、`--repo` は `rewse/zenn-content` にしか渡らない。
- 知らない repo 名を渡すと、何も呼ばずに非 0 で終わる。

- [ ] **Step 2: テストが失敗することを確かめる**

Run: `tests/test_pullfrog_configure.sh`
Expected: `configure.sh` がないため FAIL

- [ ] **Step 3: CLI の値を確かめる**

Run: `npx -y pullfrog@latest config describe model` と `npx -y pullfrog@latest --version`
Expected: Bedrock を選ぶ `model` の値と、固定する CLI のバージョン（96 時間以上前の公開）がわかる。値が `bedrock/byok` と違えば、テストと実装をその値にする。

- [ ] **Step 4: instructions を書く**

`review-instructions.md` には、spec の「Review PRs の custom instructions」の 6 項目を英語で書く。`fix-ci-instructions.md` には、テストのアサーションを弱めない、lint や型の指摘を抑止コメントで黙らせない、の 2 点を英語で書く。

- [ ] **Step 5: pre-push フックを書く**

各ファイルは `#!/usr/bin/env bash` と `set -euo pipefail` で始め、次のコマンドを順に実行する。

| repo | コマンド（pre-commit の共通コマンドの前後） |
| --- | --- |
| actions | 後に `for t in tests/test_*.sh; do "$t" \|\| exit 1; done` |
| ansible-playbooks | 後に `uv run --with pytest --with ansible-core pytest tests` |
| cloudfront-waf、continuum-github、security-findings | 後に `uv run pytest -q` |
| dotfiles | 後に `uv run python -m unittest discover -s tests` |
| enecoq-data-fetcher | 後に `uv sync --extra test` と `./tests/run_tests.sh` |
| gnucash-import-agent | 後に `python3 -m unittest discover -s tests` |
| gnucash-quick-expense | 後に `uv sync --extra test` と `uv run --extra test pytest` |
| mac-power-monitor-mqtt、outlook-to-icloud-calendar | pre-commit だけ |
| rewse-blog | 後に `uv run --with pyvips python -m unittest discover -s tests` と `tests/test_update_blowfish.sh` |
| stock-price-fetcher | 後に `uv run --extra test pytest` |
| textlint-config-rewse | 前に `npm ci --safe-chain-skip-minimum-package-age`、後に `npm test` |
| textlint-rule-ja-space-around-phrase | 前に `npm ci --safe-chain-skip-minimum-package-age`、後に `npm run build` と `npm test` |
| zenn-content | 前に `npm ci --safe-chain-skip-minimum-package-age` |

- [ ] **Step 6: `pullfrog/configure.sh` を実装する**

repo 一覧、public と private の区別、例外（`security-findings`、`gnucash-quick-expense`）をスクリプト冒頭の配列に持ち、Step 1 の値を `"$PULLFROG" config set <key> <value> --repo rewse/<repo>` で流す。ファイルを渡す値は `--file` を使う。Include PRs opened by bots は CLI にキーがないので、実行の最後に、console で public 14 個にオンにするよう標準エラーに出す。

- [ ] **Step 7: テストを通す**

Run: `tests/test_pullfrog_configure.sh && git add pullfrog tests .github && uvx pre-commit run --all-files`
Expected: 全項目 ok、全フックが Passed（shellcheck を含む）

- [ ] **Step 8: Commit**

```bash
git commit -m "feat: add the script that applies the rewse Pullfrog settings"
```

### Task 3: README とドキュメント

**Files:**
- Modify: `README.md`（`## dependabot-review` の節）
- Modify: `~/git/chezmoi/dot_agents/skills/github-config/SKILL.md`

**Interfaces:**
- Consumes: Task 1 のスタック名、Task 2 の `pullfrog/configure.sh`。

- [ ] **Step 1: README を直す**

`## dependabot-review` の節の冒頭に、rewse では private リポジトリだけで使っていること、public リポジトリは Pullfrog に移ったこと、public リポジトリを戻す手順（`dependabot-review.yml` を削除したコミットを revert し、`pullfrog config set review.approve false` と `auto-merge false` を流す）を書く。`## Development` の前に `## pullfrog` の節を足し、`pullfrog/` は action ではなく rewse の Pullfrog 設定（IAM テンプレート、`configure.sh`、instructions、pre-push フック）であることと、新しいリポジトリへの適用方法を書く。

- [ ] **Step 2: 検証して commit する**

Run: `uvx pre-commit run --all-files`
Expected: Passed

```bash
git add README.md && git commit -m "docs: describe the Pullfrog setup and the way back to dependabot-review"
```

- [ ] **Step 3: github-config スキルを直す（`~/git/chezmoi` で `git pull` し、ブランチ `pullfrog-migration` を作ってから）**

「New repository setup」の手順 3 と 4 を、全リポジトリ向けの Pullfrog の手順（Pullfrog App のインストール、`op read` から `gh secret set AWS_BEARER_TOKEN_BEDROCK` への登録、`rewse/actions` の `pullfrog/configure.sh <repo>`、public では console での Include PRs opened by bots と `allow_auto_merge=true`）に替える。private リポジトリだけに、3 つの Dependabot secrets（`DEPENDABOT_APP_CLIENT_ID`、`DEPENDABOT_APP_PRIVATE_KEY`、`BEDROCK_API_KEY`）と `rewse-dependabot-review` App を求める。`KIRO_API_KEY` の記述はなくす。「Specific workflows」では、全リポジトリに `pullfrog.yml` を、private だけに `dependabot-review.yml` を求める。新しい configure 対象 repo は `configure.sh` の配列に足すことも書く。

- [ ] **Step 4: 検証して commit する（push は Task 5 でまとめて承認を得る）**

Run: `uvx pre-commit run --all-files && uv run python -m unittest discover -s tests`（`~/git/chezmoi` で）
Expected: Passed

```bash
git add dot_agents/skills/github-config/SKILL.md && git commit -m "docs(github-config): require Pullfrog and keep dependabot-review for private repositories"
```

### Task 4: 各リポジトリの `pullfrog.yml`

**Files:**
- Create: 16 リポジトリそれぞれの `.github/workflows/pullfrog.yml`
- Delete: public 14 個の `.github/workflows/dependabot-review.yml`

`rewse/actions` の分は `pullfrog-migration` ブランチに commit し、Task 7 の PR で入れる。`dotfiles`（`~/git/chezmoi`）の分は Task 3 と同じ `pullfrog-migration` ブランチに commit する。ほかの 14 個は default branch に 1 コミットで入れる。

**Interfaces:**
- Consumes: Actions secret `AWS_BEARER_TOKEN_BEDROCK`（Task 5 で登録）、Task 2 の pre-push フック。

- [ ] **Step 1: 雛形を書く**

Pullfrog の手動セットアップの雛形（`name: Pullfrog`、`run-name: ${{ inputs.name || github.workflow }}`、`workflow_dispatch` の入力 `prompt` と `name`、ジョブ `pullfrog` の `permissions: id-token: write, contents: read`）を元に、ジョブに `name: Pullfrog` を付け、`uses:` を Global Constraints の SHA に固定する。ステップは順に Checkout（`fetch-depth: 1`、`persist-credentials: false`）、Install uv、Setup Aikido Safe Chain、Run agent（`prompt: ${{ inputs.prompt }}`、`env:` に `AWS_REGION`、`BEDROCK_MODEL_ID`、`AWS_BEARER_TOKEN_BEDROCK: ${{ secrets.AWS_BEARER_TOKEN_BEDROCK }}`）。npm を使う 3 個（`textlint-config-rewse`、`textlint-rule-ja-space-around-phrase`、`zenn-content`）は Install uv の後に Setup Node.js（`node-version: '24'`、`check-latest: true`）を入れる。`gnucash-quick-expense` には、`test.yml` の `services.postgres` をそのまま写し、ジョブの `env:` に `GQE_TEST_DATABASE_URL: postgresql://postgres:test@127.0.0.1:5432/postgres` を足す。

- [ ] **Step 2: 各リポジトリで `git pull` し、ファイルを置いて検証する**

Run（各リポジトリで）: `git pull && git add .github && uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files`
Expected: actionlint と zizmor を含む全フックが Passed。zizmor の指摘は抑止せずに直す。

- [ ] **Step 3: 各リポジトリで commit する**

public 14 個:

```bash
git rm .github/workflows/dependabot-review.yml
git commit -m "ci: move PR review and Dependabot merges to Pullfrog"
```

private 2 個:

```bash
git commit -m "ci: add Pullfrog for PR review"
```

### Task 5: 所有者の作業と外部への反映

**Interfaces:**
- Consumes: Task 1 から 4 の成果物。
- Produces: 動いている Pullfrog。

- [ ] **Step 1: 所有者に手作業を頼む**

次を依頼し、終わるまで待つ。

1. `aws cloudformation deploy --template-file pullfrog/infra/bedrock-user.yaml --stack-name pullfrog-bedrock-user --capabilities CAPABILITY_NAMED_IAM` を admin 権限で実行する。
2. `aws iam create-service-specific-credential --user-name pullfrog --service-name bedrock.amazonaws.com` でキーを発行し、`ServiceCredentialSecret` を 1Password に保存して、item の参照を伝える。
3. Pullfrog の console に GitHub でサインインし、GitHub App を 16 リポジトリにインストールし、billing mode を Bring your own key にする。

- [ ] **Step 2: 承認を得て Actions secret を登録する**

Run（16 個それぞれ）: `op read -n 'op://<vault>/<item>/<field>' | gh secret set AWS_BEARER_TOKEN_BEDROCK --repo rewse/<repo>`
Expected: `gh secret list --repo rewse/<repo> | cat` に `AWS_BEARER_TOKEN_BEDROCK` が出る。

- [ ] **Step 3: 承認を得て Pullfrog の設定を流す**

Run: `pullfrog/configure.sh`
Expected: 成功。続けて `npx -y pullfrog@<固定バージョン> config list --repo rewse/security-findings` で `auto-merge false` と `label.enabled false` を、`--repo rewse/zenn-content` で `auto-merge true` を確かめる。

- [ ] **Step 4: 所有者に console の設定を頼む**

public 14 個の Review PRs で Include PRs opened by bots をオンにし、private 2 個ではオフのままにしてもらう。

- [ ] **Step 5: 承認を得て push と Allow auto-merge を反映する**

Task 4 の 14 個（`actions` と `dotfiles` を除く）を各 default branch に push する（1 コミットの変更なので直接 push）。`~/git/chezmoi`（`dotfiles`）は Task 3 と Task 4 の 2 コミットになるので、ブランチ `pullfrog-migration` で PR を開き、squash マージしてから `chezmoi apply` を実行する。public 14 個で `gh api -X PATCH repos/rewse/<repo> -F allow_auto_merge=true` を実行する。
Expected: `gh api repos/rewse/<repo> --jq .allow_auto_merge` が public 14 個で `true`。

### Task 6: 実地確認

- [ ] **Step 1: 人の PR で確かめる（`rewse/zenn-content`）**

README の誤字程度の変更で PR を開く。Pullfrog がレビューし、承認し、required checks の後に squash マージされることを確かめる。

- [ ] **Step 2: CI 修正と pre-push フックで確かめる（`rewse/continuum-github`）**

ruff の指摘が出る変更で PR を開き、Pullfrog が修正を push すること、そのコミットが Verified であること、pre-push フックのログで pre-commit とテストが動き、Safe Chain が使われていることを確かめる。確かめたら PR を閉じる。

- [ ] **Step 3: 各リポジトリの pre-push フックを一度ずつ動かす**

`actions` を除く残り 13 個で、`@pullfrog run the pre-push hook script and report its result without pushing` のようにメンションして、フックが `ubuntu-latest` で通ることを確かめる。通らないコマンドがあれば Task 2 のフックから外し、`configure.sh <repo>` を流し直す。`gnucash-quick-expense` では PostgreSQL のテストが動くことを見る。

- [ ] **Step 4: Dependabot の PR を待って確かめる**

次の週次更新で、public では Pullfrog が判定して自動マージし、private では dependabot-review が判定して Pullfrog がレビューしないことを確かめる。

### Task 7: マージと後片付け

- [ ] **Step 1: 承認を得て `rewse/actions` の PR を開き、squash マージする**

PR のタイトルは `feat: move rewse PR review and Dependabot merges to Pullfrog`。マージのコミットに含めて、spec と plan を `docs/superpowers/archive/specs/` と `docs/superpowers/archive/plans/` に移す。

- [ ] **Step 2: `rewse/actions` で確かめる**

マージ後、`@pullfrog run the pre-push hook script and report its result without pushing` とメンションして、`actions` の pre-push フックが通ることを確かめる。
