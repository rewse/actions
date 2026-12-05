# dependabot-review フォルダー構成 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `dependabot-review/` の直下にあるファイルを `agent/`、`infra/`、`scripts/` に分け、挙動を変えずに参照をすべて新しいパスへ合わせる。

**Architecture:** `git mv` で移動し、action.yml、スクリプト間の参照、tests、CI と Dependabot と pre-commit の設定、README と AGENTS.md のパスを直す。action.yml が参照するパスはどのテストも実行しないので、その存在を確かめるテストを 1 本足す。`scripts/` と `agent/` は互いを参照するので 1 つのタスクで移す。

**Tech Stack:** Bash、GitHub composite action、uv、pytest、pre-commit

**Spec:** `docs/superpowers/archive/specs/2026-12-05-dependabot-review-layout-design.md`

## Global Constraints

- `dependabot-review/action.yml` は動かさない。
- ファイル名と、パス以外のスクリプト・プロンプトの中身は変えない。移動は `git mv` で行う。
- setup-uv は action 内の `agent/` で実行し、PR head の uv 設定を読まない。
- コミットメッセージは英語の Conventional Commits。
- push 前に `uvx pre-commit run --all-files` と `for t in tests/test_*.sh; do "$t" || exit 1; done` を実行する。新しいテストは `.github/workflows/test.yml` に独立した `run:` ステップとして加える。

## Review Focus

- action.yml の `$GITHUB_ACTION_PATH/...` や `${{ github.action_path }}/...` の書き間違い。既存テストはスクリプトを直接呼ぶので、実際の実行まで気づけない。Task 1 の `tests/test_action_paths.sh` で検出する。
- `run-review.sh` が `review.py` を `scripts/../agent/review.py` のような正規化されていないパスで渡す。Task 1 の `runs_review_py` の期待値で検出する。
- uv の Dependabot `directory` が Python プロジェクトのない場所を指したまま、更新が止まる。Task 1 で `tests/test_dependabot_coverage.sh` に検査を足す。
- setup-uv の `working-directory` が `.python-version` のない場所を指し、別の Python を選ぶ。Task 1 の `test_action_paths.sh` がディレクトリの存在を、`test_dependabot_coverage.sh` の uv 検査が `agent/.python-version` の存在を確かめる。
- pre-commit の cfn-lint が `files:` の不一致で黙って何も検査しなくなる。Task 2 で出力が `Passed` であり `(no files to check)` ではないことを確認する。

---

### Task 1: スクリプトを `scripts/`、Python プロジェクトとプロンプトを `agent/` へ移す

**Files:**
- Create: `tests/test_action_paths.sh`
- Move: `dependabot-review/{build-prompt.sh,check-dry-run.sh,check-status.sh,copy-checkout.sh,digest-updates.jq,digest-updates.sh,merge-pr.sh,parse-verdict.sh,post-comment.sh,render-comment.sh,run-review.sh,semver-gate.sh,wait-checks.sh}` → `dependabot-review/scripts/`
- Move: `dependabot-review/{.python-version,prompt-end.md,prompt.md,pyproject.toml,review.py,review_tools.py,uv.lock}` → `dependabot-review/agent/`
- Modify: `dependabot-review/action.yml`、`dependabot-review/scripts/build-prompt.sh`、`dependabot-review/scripts/run-review.sh`
- Modify: `.github/dependabot.yml`、`.github/workflows/test.yml`、`AGENTS.md`
- Modify: `tests/python/conftest.py`、`tests/python/test_review.py`、`tests/python/test_review_tools.py`、`tests/test_dependabot_coverage.sh`、`tests/test_review_py.sh`、`tests/test_run_review.sh`、そのほか `dependabot-review/<name>.sh` を参照する `tests/test_*.sh`

**Interfaces:**
- Produces: `dependabot-review/scripts/<name>.sh` と `dependabot-review/agent/` の Python プロジェクト。Task 2 はこれに触れない。

- [ ] **Step 1: `tests/test_action_paths.sh` を書き、`.github/workflows/test.yml` の `tests/test_dependabot_coverage.sh` の直前に `- run: tests/test_action_paths.sh` を加える**

  リポジトリ直下へ `cd` し、`git ls-files '*/action.yml'` の各ファイルから `$GITHUB_ACTION_PATH/<path>` と `${{ github.action_path }}/<path>` を抜き出す。`<path>` をその action.yml のディレクトリからの相対パスとして、`.sh` は `-x`、それ以外は `-e` で確かめる。結果は `ok   <action dir>: <path>` か `FAIL <action dir>: <path> missing` と出力し、失敗があれば終了コード 1 にする。`/` が続かない `$GITHUB_ACTION_PATH` と `${{ github.action_path }}` は action のディレクトリそのものなので検査しない。

- [ ] **Step 2: `tests/test_dependabot_coverage.sh` に uv の検査を足す**

  `package-ecosystem: uv` の項目の `directory:` を読み、そのディレクトリに `pyproject.toml`、`uv.lock`、`.python-version` があれば `ok   uv directory <dir> holds the Python project`、なければ `FAIL uv directory <dir> lacks <file>` を出す。

- [ ] **Step 3: 移動前に実行して、どちらも通ることを確認する**

  Run: `tests/test_action_paths.sh && tests/test_dependabot_coverage.sh`
  Expected: すべて `ok`（setup-safe-chain の `resolve-version.sh` と `install.sh` を含む）。終了コード 0。

- [ ] **Step 4: `git mv` で上の 2 つの移動を行い、テストが失敗することを確認する**

  Run: `tests/test_action_paths.sh; tests/test_dependabot_coverage.sh; tests/test_check_status.sh`
  Expected: `FAIL dependabot-review: check-dry-run.sh missing`、`FAIL uv directory /dependabot-review lacks pyproject.toml` などが出て、どれも終了コード 1。

- [ ] **Step 5: 参照を新しいパスに直す**

  - `action.yml`: `"$GITHUB_ACTION_PATH/<name>.sh"` をすべて `"$GITHUB_ACTION_PATH/scripts/<name>.sh"` に。setup-uv を `working-directory: ${{ github.action_path }}/agent`、`uv sync --frozen --no-dev --project "$GITHUB_ACTION_PATH/agent"` に。その上のコメントの「setup-uv runs in the action's directory」を「setup-uv runs in the action's agent directory」に。
  - `scripts/build-prompt.sh`: `cat "$dir/../agent/prompt.md"` と `cat "$dir/../agent/prompt-end.md"`。
  - `scripts/run-review.sh`: `agent=$(cd "$(dirname "$0")/../agent" && pwd)` を置き、`"$agent/review.py"` を渡す。`dir` は使わなくなるので消す。
  - `wait-checks.sh` と `digest-updates.sh` の `$dir` は同じフォルダー内を指すので変えない。
  - `.github/dependabot.yml`: uv の `directory: /dependabot-review/agent`。github-actions の `/dependabot-review` は action.yml の位置なので変えない。
  - `AGENTS.md`: `dependabot-review/agent/uv.lock`、`uv lock --project dependabot-review/agent`、`dependabot-review/agent/pyproject.toml`。
  - `tests/test_*.sh`: `script=` と `copy=` と冒頭コメントを `dependabot-review/scripts/<name>.sh` に。`tests/test_run_review.sh` の `runs_review_py` の期待値は `$PWD/dependabot-review/agent/review.py --workspace ...`。
  - `tests/test_review_py.sh`: `--project dependabot-review/agent` とコメント。`tests/python/conftest.py`: `/ "dependabot-review" / "agent"` と docstring。`tests/python/test_review.py` と `test_review_tools.py`: docstring のパス。

- [ ] **Step 6: テストをすべて実行する**

  Run: `XDG_CONFIG_HOME=$(mktemp -d /tmp/uvcfg.XXXXXX) uv sync --frozen --project dependabot-review/agent && for t in tests/test_*.sh; do "$t" > /dev/null || echo "FAIL $t"; done; git -P diff --stat -- dependabot-review/agent/uv.lock`
  Expected: `uv sync` が成功し、`FAIL` の出力がなく、`uv.lock` の差分が空。

- [ ] **Step 7: Commit**

```bash
git add -A dependabot-review .github/dependabot.yml .github/workflows/test.yml AGENTS.md tests
git commit -m "refactor(dependabot-review): move the scripts and the review agent into subfolders"
```

### Task 2: CloudFormation テンプレートを `infra/` へ移し、全体を検証する

**Files:**
- Move: `dependabot-review/bedrock-user.yaml` → `dependabot-review/infra/bedrock-user.yaml`
- Modify: `.pre-commit-config.yaml`（`files: ^dependabot-review/infra/bedrock-user\.yaml$`）
- Modify: `README.md`（`--template-file dependabot-review/infra/bedrock-user.yaml`。`bedrock-user.yaml` とだけ書いた 2 か所は名前で通じるので変えない）

- [ ] **Step 1: `git mv` で移し、上の 2 ファイルを直す**

- [ ] **Step 2: cfn-lint が新しいパスを検査することを確認する**

  Run: `git add -A dependabot-review && uvx pre-commit run cfn-lint --all-files`
  Expected: `cfn-lint....Passed`（`(no files to check)Skipped` ではない）。

- [ ] **Step 3: 古いパスの参照が残っていないことを確認する**

  Run: `rg -n --hidden -g '!.git' -g '!docs/superpowers' -g '!**/.venv' 'dependabot-review/(bedrock-user|build-prompt|check-|copy-checkout|digest-updates|merge-pr|parse-verdict|post-comment|prompt|pyproject|render-comment|review|run-review|semver-gate|uv\.lock|wait-checks)'`
  Expected: 一致なし。`tests/test_next_auto_tag.sh` の `dependabot-review/action.yml` と `dependabot-review/run.sh` は自動タグ判定用の例なので、このパターンに一致せず、変えない。

- [ ] **Step 4: AGENTS.md の検証をすべて実行する**

  Run: `uvx pre-commit run --all-files && for t in tests/test_*.sh; do "$t" || exit 1; done`
  Expected: すべてのフックが Passed、すべてのテストが終了コード 0。フックが整形したファイルがあればコミットに含める。

- [ ] **Step 5: Commit**

```bash
git add dependabot-review/infra .pre-commit-config.yaml README.md
git commit -m "refactor(dependabot-review): move the Bedrock user template to infra/"
```

## 実装後

- push と PR の作成はユーザーに確認してから行う。PR タイトルは `refactor(dependabot-review): group the action files into agent/, infra/, and scripts/`。
- マージするコミットで spec と plan を `docs/superpowers/archive/` へ移す。
- リリースは手動の patch（`git tag vX.Y.Z && git push origin vX.Y.Z`）。タグを打つ前にもユーザーに確認する。
- ローカルの `dependabot-review/.venv` と `__pycache__` は ignore 済みの残骸なので、残しても動作に影響はない。
