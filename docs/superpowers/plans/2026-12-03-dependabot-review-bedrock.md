# dependabot-review を Strands Agents と Amazon Bedrock に移す実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `dependabot-review` のリスク評価を Kiro CLI から Strands Agents と Bedrock（API キー認証）に置き換え、v2.0.0 としてリリースする。

**Architecture:** `dependabot-review/` に uv で管理する Python プロジェクトを置き、`review.py` が Strands のエージェントを動かす。読める範囲を絞った自作ツールを `review_tools.py` に置き、判定は structured output で JSON ファイルに書き出す。そのファイルを既存の `parse-verdict.sh` が検査し、後続のラベル、コメント、マージの処理は変えない。

**Tech Stack:** bash、jq、gh CLI、composite action、Python 3.13、uv、Strands Agents（`strands-agents`、確認時点で 1.68.0）、Pydantic、boto3、pytest、ruff、CloudFormation、cfn-lint

**Spec:** `docs/superpowers/specs/2026-12-03-dependabot-review-bedrock-design.md`

## Global Constraints

- 作業ブランチは `feat/dependabot-review-bedrock`。
- `uses:` はフル SHA と `# vX.Y.Z` で固定する。`astral-sh/setup-uv` は `lint.yml` と同じ `1db35dd8eee11c5894872e0b383ae6c406cf738d  # v10.4.0` を使う。
- Python の依存は `uv.lock` で固定する。どのエコシステムでも、リリースから 4 日経っていない版は入れない（uv の `exclude-newer = "4 days"`、Dependabot は `cooldown.default-days: 5`）。
- 入力: `aws-region`（既定 `us-east-1`）、`bedrock-api-key`（必須）、`bedrock-model`（既定 `global.anthropic.claude-sonnet-5-5`）。`kiro-api-key` と `kiro-model` は削除する。
- 評価ステップのプロセスには、Bedrock API キー、リージョン、モデル ID 以外の資格情報を渡さない。
- 判定を得られないときは、どの理由でも `high` とし、ジョブを失敗させる。
- 検証は `uvx pre-commit run --all-files` と `for t in tests/test_*.sh; do "$t" || exit 1; done` で行う。先に新しいファイルを stage する。新しいテストスクリプトは `.github/workflows/test.yml` に 1 つずつ `run:` ステップとして足す。
- コードのコメントとコミットメッセージは英語で書く。コミットは Conventional Commits に従う。
- リポジトリは公開されているので、アカウント ID などの環境固有の値をファイルにもコミットにも書かない。

## Review Focus

- チェックアウトの中の symlink が外（`/etc/passwd`、`~/.ssh` など）を指している場合: どのツールもそのファイルを読まず、一覧にも検索結果にも出さない。Task 1 の `test_symlink_*` で確かめる。
- `..` や絶対パスで範囲の外を指定された場合: エラーを返し、何も読まない。Task 1 の `test_rejects_*` で確かめる。
- モデルが structured output を返さずに終わった場合、または Bedrock の呼び出しが失敗した場合: 判定ファイルを書かずに終了コード 1 で終わり、action は `high` にする。Task 2 の `test_run_raises_without_verdict` と `test_main_*` で確かめる。
- 巨大なファイルやバイナリ、大量に一致する検索の場合: 上限で切り詰め、切り詰めたことを結果に書く。Task 1 の `test_*_caps` で確かめる。
- 呼び出し側ジョブの `env` に `GH_TOKEN` や AWS の資格情報がある場合: 評価プロセスには渡らない。Task 4 の `tests/test_run_review.sh` で確かめる。

---

### Task 1: Python プロジェクトと範囲を絞った読み取りツール

**Files:**
- Create: `dependabot-review/pyproject.toml`、`dependabot-review/.python-version`、`dependabot-review/uv.lock`、`dependabot-review/review_tools.py`、`tests/python/test_review_tools.py`、`tests/test_review_py.sh`、`.gitignore`
- Modify: `.github/workflows/test.yml`、`.github/dependabot.yml`、`.pre-commit-config.yaml`

**Interfaces:**
- Produces: `review_tools.py` に次の関数を置く。
  - `class PathDenied(ValueError)`
  - `resolve_path(path: str, roots: Sequence[Path], base: Path) -> Path`: 相対パスは `base` から解決し、symlink を解決した結果がどの `roots` の中にもなければ `PathDenied` を投げる。存在しないパスも `PathDenied` にする。
  - `read_text(path: str, roots, base, offset: int = 0, limit: int = 400) -> str`: 行番号付きで返す。上限は 400 行と 64 KiB。超えた分は `[truncated: ...]` と書く。
  - `list_entries(path: str, roots, base) -> str`: 1 行に 1 エントリを返し、ディレクトリには末尾に `/` を付ける。上限は 500 件。範囲外を指す symlink は除く。
  - `grep_files(pattern: str, roots, base, path: str = ".", max_results: int = 100) -> str`: `re` で検索し、`relative/path:line: text` の形で返す。1 行は 300 文字までにする。1 MiB を超えるファイルと NUL を含むファイルは飛ばす。`os.walk(followlinks=False)` で辿り、各ファイルを `resolve_path` で確かめる。
  - `make_tools(roots: Sequence[Path], base: Path) -> list`: 上の 3 つを、Strands の `@tool` を付けた `read_file`、`list_directory`、`grep` として返す。docstring にはモデル向けの説明を書く。

- [ ] **Step 1: プロジェクトを作る**

`pyproject.toml` は `name = "dependabot-review"`、`requires-python = ">=3.13"`、`dependencies = ["strands-agents", "pydantic"]`、`[dependency-groups] dev = ["pytest"]`、`[tool.uv] package = false` とする。`.python-version` には `3.13` と書く。`cd dependabot-review && uv lock` を実行し、`uv.lock` の `[options]` に `exclude-newer-span = "P4D"` があることを確かめる。`.gitignore` には `.venv/` と `__pycache__/` を書く。

- [ ] **Step 2: 失敗するテストを書く**

`tests/python/test_review_tools.py` に、`tmp_path` の中に `repo/` と `input/` を作る fixture を置き、次を書く。
- `test_reads_file_in_root`: `read_text("a.txt", ...)` が `1: hello` を含む。
- `test_rejects_parent_traversal`: `../input/../../x` で `PathDenied`。
- `test_rejects_absolute_outside`: `/etc/passwd` で `PathDenied`。
- `test_symlink_outside_denied`: `repo/link -> tmp_path/secret.txt` を作ると、`read_text("link")` は `PathDenied` になり、`list_entries(".")` と `grep_files("SECRET")` の結果に `link` も `SECRET` も出ない。
- `test_symlink_inside_allowed`: `repo/alias -> repo/a.txt` は読める。
- `test_second_root_readable`: `input/diff.patch` を絶対パスで読める。
- `test_read_caps`: 1000 行のファイルを読むと 400 行で切れ、`[truncated` を含む。
- `test_grep_caps`: 一致する行が 500 行あっても結果は 100 行と truncated の注記になる。
- `test_grep_skips_binary_and_large`: NUL を含むファイルと 1 MiB を超えるファイルは一致しない。
- `test_make_tools_names`: `make_tools` が返すツールの名前が `["read_file", "list_directory", "grep"]`。

`tests/test_review_py.sh` は `uv run --frozen --project dependabot-review pytest -q tests/python` を実行し、その終了コードで終わる。

- [ ] **Step 3: テストが失敗することを確かめる**

Run: `tests/test_review_py.sh`
Expected: `ModuleNotFoundError: review_tools` などで FAIL。pytest から `dependabot-review/` を import できるよう、`tests/python/conftest.py` で `sys.path` に追加しておく。

- [ ] **Step 4: `review_tools.py` を実装する**

roots は呼び出し時に一度 `Path.resolve(strict=True)` しておき、判定には `Path.is_relative_to` を使う。

- [ ] **Step 5: テストが通ることを確かめる**

Run: `tests/test_review_py.sh`
Expected: 全件 PASS

- [ ] **Step 6: CI と依存更新を設定する**

`test.yml` の `unit` ジョブで、checkout の直後に `astral-sh/setup-uv`（Global Constraints の SHA、`enable-cache: false`）を入れ、`- run: tests/test_review_py.sh` を足す。`dependabot.yml` に `package-ecosystem: uv`、`directory: /dependabot-review` のエントリを足す。cooldown は既存エントリと同じ 5 日で、zizmor の ignore コメントも同じものを付け、`groups: uv: patterns: ["*"]` でまとめる。`.pre-commit-config.yaml` には `astral-sh/ruff-pre-commit` の `ruff-check` と `ruff-format` を足す。rev はリリースから 4 日以上経った版を SHA で固定する。

- [ ] **Step 7: 検証してコミットする**

Run: `git add -A dependabot-review tests .gitignore .github .pre-commit-config.yaml && uvx pre-commit run --all-files && tests/test_review_py.sh && tests/test_dependabot_coverage.sh`
Expected: すべて成功。ruff が整形したファイルがあれば stage し直す。

```bash
git commit -m "feat(dependabot-review): add read-only file tools scoped to the review inputs"
```

### Task 2: Strands エージェントと判定の書き出し

**Files:**
- Create: `dependabot-review/review.py`、`tests/python/test_review.py`

**Interfaces:**
- Consumes: Task 1 の `make_tools(roots, base)`
- Produces:
  - `class Verdict(BaseModel)`: `risk: Literal["low", "medium", "high"]`、`summary: str`、`reasons: list[str]`
  - `build_agent(model_id: str, region: str, api_key: str, tools: list) -> Agent`: `BedrockModel(model_id=..., region_name=..., api_key=..., boto_client_config=Config(retries={"total_max_attempts": 3, "mode": "standard"}))` を使い、`Agent(model=..., tools=tools, callback_handler=None)` を返す。`callback_handler=None` にするのは、モデルの出力を公開ログに流さないため。
  - `rate(agent, prompt: str) -> Verdict`: `agent(prompt, structured_output_model=Verdict, limits={"turns": 40})` を呼び、`result.structured_output` を返す。None のときは `RuntimeError` を投げる。
  - `main(argv: list[str] | None = None) -> int`: 引数は `--workspace`、`--input`、`--prompt`、`--output`。環境変数 `AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL` を読む。成功すると `--output` に `Verdict.model_dump_json()` の 1 行を書いて 0 を返す。どんな例外でも出力ファイルを書かずに 1 を返し、stderr には例外の型名だけを出す。メッセージにキーが混ざる可能性があるため。
  - `if __name__ == "__main__": sys.exit(main())`

- [ ] **Step 1: 失敗するテストを書く**

`tests/python/test_review.py`:
- `test_verdict_rejects_unknown_risk`: `Verdict(risk="none", ...)` が `ValidationError`。
- `test_rate_returns_structured_output`: `structured_output` に Verdict を持つ結果を返す偽の agent（呼び出し可能なオブジェクト）を渡すと、その Verdict が返る。渡された `structured_output_model` が `Verdict` で、`limits` が `{"turns": 40}` であることも確かめる。
- `test_run_raises_without_verdict`: `structured_output=None` なら `RuntimeError`。
- `test_main_writes_verdict`: `monkeypatch` で `build_agent` を偽の agent に差し替え、環境変数を設定して `main([...])` が 0 を返す。出力ファイルの JSON が `{"risk":"low","summary":"s","reasons":["r"]}` と一致する。
- `test_main_fails_closed`: 偽の agent が `Exception("key=sk-X")` を投げると、`main` は 1 を返し、出力ファイルはなく、`capsys` の stderr に `sk-X` が含まれない。
- `test_main_requires_key`: `AWS_BEARER_TOKEN_BEDROCK` がなければ 1 を返す。

- [ ] **Step 2: テストが失敗することを確かめる**

Run: `tests/test_review_py.sh`
Expected: `review` を import できずに FAIL

- [ ] **Step 3: `review.py` を実装する**

roots は `[workspace, input]`、base は `workspace` にする。プロンプトはファイルから読む。

- [ ] **Step 4: テストが通ることを確かめる**

Run: `tests/test_review_py.sh`
Expected: 全件 PASS

- [ ] **Step 5: 検証してコミットする**

Run: `git add dependabot-review/review.py tests/python/test_review.py && uvx pre-commit run --all-files && tests/test_review_py.sh`

```bash
git commit -m "feat(dependabot-review): rate the risk with a Strands agent on Bedrock"
```

### Task 3: プロンプトと判定の検査から nonce を外す

**Files:**
- Modify: `dependabot-review/build-prompt.sh`、`dependabot-review/prompt.md`、`dependabot-review/prompt-end.md`、`dependabot-review/parse-verdict.sh`、`tests/test_build_prompt.sh`、`tests/test_parse_verdict.sh`

**Interfaces:**
- Produces: `build-prompt.sh <metadata.json> <body.md> <diff.patch>` は `VERDICT_NONCE` を使わない。`parse-verdict.sh` は stdin で判定ファイルの中身（JSON 値 1 つ）を受け取り、`{risk, summary, reasons}` を compact JSON で出力する。終了コードは 0 が成功、1 が不正な判定、2 が漏れ。`FORBIDDEN_TEXT` の扱いは今と同じ。

- [ ] **Step 1: テストを書き換える**

`test_build_prompt.sh` からは、nonce の引数、nonce が出力に入るかの検査、不正な nonce で失敗するかの検査を外す。代わりに `no_nonce_placeholder` を足し、出力に `{{VERDICT_NONCE}}` も `"nonce"` も含まれないことを確かめる。

`test_parse_verdict.sh` では、入力を nonce なしの JSON にする。`takes_last_valid_line`、`ignores_fenced_and_prose`、`rejects_single_line_fence`、`rejects_missing_nonce` は削除する。`rejects_prose` を足し、`'Here: {"risk":"low","summary":"s","reasons":[]}'` が FAIL になることを確かめる。漏れの検査（`rejects_leaked_key` から `rejects_pem_block` まで）、`allows_normal_verdict`、`rejects_two_objects`、`rejects_empty`、`rejects_trailing_text` は残す。

- [ ] **Step 2: テストが失敗することを確かめる**

Run: `tests/test_build_prompt.sh; tests/test_parse_verdict.sh`
Expected: `no_nonce_placeholder` と nonce なしの入力が FAIL

- [ ] **Step 3: スクリプトとプロンプトを直す**

`build-prompt.sh` から nonce の検査と `fill` を外し、`prompt.md` と `prompt-end.md` はそのまま出力する。`parse-verdict.sh` は最終行を拾う処理と nonce の照合を外し、stdin 全体を `jq -s` で読む。ヘッダのコメントは、Kiro と最終行の説明を消し、structured output のファイルを検査するという内容に書き直す。stderr のメッセージは `No valid verdict in the model output` にする。

`prompt.md` では、ツールの説明を「Use the read_file, list_directory, and grep tools」に変える。最後の JSON テンプレートの段落は、次の文に置き換える。
`Return your rating through the structured output: risk as low, medium, or high, summary as one sentence, and reasons as a list of short sentences.`
`prompt-end.md` は 1 段落目だけを残し、2 段落目を上と同じ文にする。

- [ ] **Step 4: テストが通ることを確かめる**

Run: `tests/test_build_prompt.sh && tests/test_parse_verdict.sh`
Expected: 全件 ok

- [ ] **Step 5: コミットする**

```bash
git commit -am "refactor(dependabot-review): read the verdict from structured output without a nonce"
```

### Task 4: action を Bedrock に切り替え、Kiro を取り除く

**Files:**
- Create: `dependabot-review/run-review.sh`、`tests/test_run_review.sh`、`tests/test_copy_checkout.sh`
- Modify: `dependabot-review/action.yml`、`dependabot-review/copy-checkout.sh`、`dependabot-review/render-comment.sh`、`tests/test_render_comment.sh`、`.github/workflows/test.yml`
- Delete: `dependabot-review/kiro-agent.json`、`dependabot-review/render-kiro-agent.sh`、`tests/test_kiro_agent.sh`

**Interfaces:**
- Consumes: Task 2 の `review.py` の引数、Task 3 の `parse-verdict.sh`
- Produces: `run-review.sh <workspace> <input-dir> <prompt> <output>` は `cd <workspace>` してから、`env -i` で環境を空にして `uv run --no-sync --frozen --no-dev --project "$dir" python "$dir/review.py" ...` を exec する。引き継ぐ変数は `PATH`、`HOME`、`AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL`、`UV_PROJECT_ENVIRONMENT` だけで、`AWS_EC2_METADATA_DISABLED=true` を足す。`AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL` のどれかが空なら、uv を呼ばずに終了コード 1 で終わる。

- [ ] **Step 1: 失敗するテストを書く**

`tests/test_run_review.sh` は、引数と `env` を出力する偽の `uv` を `PATH` の先頭に置き、`GH_TOKEN=x AWS_ACCESS_KEY_ID=y` を足して実行する。次を確かめる。
- `drops_other_credentials`: 出力に `GH_TOKEN` と `AWS_ACCESS_KEY_ID` がない。
- `passes_bedrock_env`: `AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL`、`AWS_EC2_METADATA_DISABLED=true` がある。
- `runs_in_workspace`: 偽の `uv` が出力する `pwd` が workspace と一致する。
- `passes_paths`: 引数に `--workspace`、`--input`、`--prompt`、`--output` とそれぞれの値が含まれる。
- `requires_key`: キーが空なら失敗し、偽の `uv` は呼ばれない。

`tests/test_copy_checkout.sh` には、`test_kiro_agent.sh` の copy-checkout の検査を移す。`.kiro` を除く検査は、`.kiro` が残ることを確かめる検査に置き換える。`test_render_comment.sh` の期待値は、1 行目を `<!-- dependabot-review -->`、見出しを `## Dependabot risk review` に変える。

- [ ] **Step 2: テストが失敗することを確かめる**

Run: `tests/test_run_review.sh; tests/test_copy_checkout.sh; tests/test_render_comment.sh`
Expected: `run-review.sh` がないことと、マーカーの不一致で FAIL

- [ ] **Step 3: スクリプトを直す**

`run-review.sh` を書く。`copy-checkout.sh` から `.kiro` の削除と Kiro の説明を外し、ツールが `.git` を読まないようにするためのコピーだと書く。`render-comment.sh` のマーカーと見出しを変える。Kiro 用のファイル 3 つを削除する。

- [ ] **Step 4: `action.yml` を書き換える**

- `description` を Bedrock を使う内容に変え、入力を Global Constraints のとおりにする。
- 「Install Kiro CLI」は「Install uv」に置き換える。条件は今と同じで、キーの判定は `inputs.bedrock-api-key != ''` にする。setup-uv（`enable-cache: false`）のあと、`UV_PROJECT_ENVIRONMENT=$RUNNER_TEMP/review-venv` で `uv sync --frozen --no-dev --project "$GITHUB_ACTION_PATH"` を実行し、その値を `GITHUB_ENV` に書く。依存のダウンロードは、キーが env にない、このステップで済ませておく。
- 「Build the prompt」からは nonce を外す。出力 `nonce` もなくす。
- 「Rate the risk with Kiro」は「Rate the risk with Bedrock」に変える。env に渡すのは `AWS_BEARER_TOKEN_BEDROCK: inputs.bedrock-api-key`、`AWS_REGION: inputs.aws-region`、`BEDROCK_MODEL: inputs.bedrock-model` だけ。`copy-checkout.sh` でコピーを作り、`timeout 600 "$GITHUB_ACTION_PATH/run-review.sh" "$workspace" "$RUNNER_TEMP/review-input" "$RUNNER_TEMP/prompt.md" "$RUNNER_TEMP/verdict-raw.json"` を実行する。失敗したら `::warning::The risk review failed or timed out` を出し、`verdict-raw.json` を消す。入力ディレクトリ名は `kiro-input` から `review-input` に変える。
- 「Decide the risk」は `verdict-raw.json` を `parse-verdict.sh` に渡す。`FORBIDDEN_TEXT` は `inputs.bedrock-api-key` にし、`VERDICT_NONCE` は外す。`KEY_SET` は `inputs.bedrock-api-key != ''` にする。文言を次に置き換える。
  - skipped: `The model did not rate this PR: \($actor) started this run on a PR opened by \($author), and only runs that Dependabot starts on its own PRs are rated.`
  - キーが空: `::error::The bedrock-api-key input is empty; register BEDROCK_API_KEY as a Dependabot secret` と、summary の `The model could not evaluate this PR: no Bedrock API key.`
  - 漏れ: `::error::Discarded the model's verdict because its text looked like it held the Bedrock API key or another credential` と、summary の `The model's verdict was discarded because it contained text that looked like a credential.`
  - 判定なし: summary の `The model could not evaluate this PR.`
- 「Fail on errors」のメッセージは `::error::The model could not evaluate this PR` にする。
- ステップの上にあるコメントは、Kiro の V3 エンジン、`KIRO_HOME`、`--trust-tools` の説明を消し、今の仕組みの説明に書き直す。書くのは、ツールが読み取り専用で範囲が限られていること、`env -i` でキー以外の資格情報を渡さないこと、依存は前のステップで同期済みであること。

- [ ] **Step 5: テストを通す**

`test.yml` から `tests/test_kiro_agent.sh` を外し、`tests/test_run_review.sh` と `tests/test_copy_checkout.sh` をそれぞれ 1 つの `run:` ステップとして足す。

Run: `git add -A dependabot-review tests .github && uvx pre-commit run --all-files && for t in tests/test_*.sh; do "$t" || exit 1; done`
Expected: すべて成功。actionlint と zizmor も通る。`rg -n -i kiro dependabot-review tests .github` で一致するのは `.github/workflows/dependabot-review.yml`（このリポジトリの caller で、移行するまで残す）だけになる。

- [ ] **Step 6: コミットする**

```bash
git commit -m "feat(dependabot-review)!: rate the risk with Bedrock instead of Kiro CLI"
```

コミット本文に `BREAKING CHANGE: the kiro-api-key and kiro-model inputs are replaced by bedrock-api-key, bedrock-model, and aws-region.` と書く。

### Task 5: Bedrock API キー用の IAM ユーザーのテンプレート

**Files:**
- Create: `dependabot-review/bedrock-user.yaml`
- Modify: `.pre-commit-config.yaml`

**Interfaces:**
- Produces: CloudFormation テンプレート。リソースは `AWS::IAM::User`（`UserName: dependabot-review-bedrock`）とインラインポリシー 1 つ。`bedrock:InvokeModel` と `bedrock:InvokeModelWithResponseStream` の対象は、`arn:${AWS::Partition}:bedrock:*:${AWS::AccountId}:inference-profile/*` と `arn:${AWS::Partition}:bedrock:*::foundation-model/*`。`bedrock:CallWithBearerToken` の対象は `*`。Output は `UserName`。

- [ ] **Step 1: テンプレートを書き、cfn-lint のフックを足す**

`.pre-commit-config.yaml` に `aws-cloudformation/cfn-lint` の `cfn-lint` フックを足す。対象は `files: ^dependabot-review/bedrock-user\.yaml$` で、rev はリリースから 4 日以上経った版を SHA で固定する。

- [ ] **Step 2: 検証する**

Run: `git add dependabot-review/bedrock-user.yaml .pre-commit-config.yaml && uvx pre-commit run --all-files && aws cloudformation validate-template --template-body file://dependabot-review/bedrock-user.yaml | cat`
Expected: cfn-lint が通り、`validate-template` が `Parameters` と `Capabilities: CAPABILITY_NAMED_IAM` を返す。

- [ ] **Step 3: コミットする**

```bash
git commit -m "feat(dependabot-review): add the IAM user template for the Bedrock API key"
```

### Task 6: ドキュメント

**Files:**
- Modify: `README.md`、`AGENTS.md`

- [ ] **Step 1: README を書き換える**

`dependabot-review` の節を書き換える。
- 評価の仕組みの段落: Strands Agents と Bedrock を使うこと、ツールが 3 つで読み取り専用、範囲はチェックアウトのコピー（`.git` なし）と入力に限ること、`env -i` でキー以外の資格情報を渡さないこと。nonce の説明は structured output の説明に置き換え、漏れの検査と文字数の上限の説明は残す。
- 呼び出し例: `bedrock-api-key: ${{ secrets.BEDROCK_API_KEY }}` にする。
- 入力の表: Global Constraints の 3 つの入力に差し替え、アルファベット順に並べる。
- 用意の手順:
  1. `aws cloudformation deploy --template-file dependabot-review/bedrock-user.yaml --stack-name dependabot-review-bedrock --capabilities CAPABILITY_NAMED_IAM`
  2. `aws iam create-service-specific-credential --user-name dependabot-review-bedrock --service-name bedrock.amazonaws.com`（`--credential-age-days` を付けなければ期限なし）
  3. 出力の `ServiceApiKeyValue` を Dependabot secret `BEDROCK_API_KEY` に登録する。
  あわせて、使うモデルへのアクセスをアカウントで有効にしておく必要があると書く。
- ローテーション: 新しいキーを発行し、secret を更新してから、`aws iam delete-service-specific-credential` で古いキーを消す。
- v1 からの移行: secret を登録し、caller の入力を書き換え、`KIRO_API_KEY` を消す。
- Kiro のサブスクリプションに触れている文は削除する。

- [ ] **Step 2: AGENTS.md を直す**

「Kiro CLI Installer」の節を削除する。

- [ ] **Step 3: humanizer で確かめてコミットする**

`~/.agents/skills/humanizer/SKILL.md` を読み、書き換えた README の段落から、そこに挙がっているパターンを取り除く。

```bash
git commit -am "docs(dependabot-review): document the Bedrock setup and the v2 migration"
```

### Task 7: キーを発行して手元で実際に評価する

この Task は AWS への書き込みと課金を伴う。各ステップの前にユーザーの了承を得る。

- [ ] **Step 1: スタックを作り、キーを発行する（ユーザーが admin 権限で実行する）**

Task 6 の手順 1 と 2 をユーザーに実行してもらう。キーは 1Password に保存してもらい、その参照（`op://...`）を受け取る。

- [ ] **Step 2: 過去の Dependabot PR で評価を動かす**

このリポジトリでマージ済みの Dependabot PR（例: trufflehog のバンプ）を 1 つ選ぶ。`mktemp -d /tmp/dependabot-review-smoke.XXXXXX` で作業ディレクトリを作り、そこに `gh pr diff`、`gh pr view --json body`、`digest-updates.sh` の出力を置く。`build-prompt.sh` でプロンプトを作り、`AWS_BEARER_TOKEN_BEDROCK=$(op read ...)`、`AWS_REGION=us-east-1`、`BEDROCK_MODEL=global.anthropic.claude-sonnet-5-5` を設定して、`run-review.sh` を実行する。最後に `parse-verdict.sh` に通す。

Expected: `parse-verdict.sh` が `{"risk":...,"summary":...,"reasons":[...]}` を出し、終了コードが 0。

- [ ] **Step 3: 判定の失敗を確かめる**

`BEDROCK_MODEL=global.anthropic.does-not-exist` にして、Step 2 と同じ手順を実行する。

Expected: `run-review.sh` が 1 で終わり、判定ファイルは作られない。

### Task 8: PR、マージ、リリース

- [ ] **Step 1: spec と plan を移す**

`git mv` で spec と plan を `docs/superpowers/archive/specs/` と `docs/superpowers/archive/plans/` に移し、コミットする。

- [ ] **Step 2: push して PR を作る（ユーザーの了承を得てから）**

PR のタイトルは `feat(dependabot-review)!: rate the risk with Bedrock instead of Kiro CLI` にする。CI がすべて通ることを確かめる。

- [ ] **Step 3: squash merge して v2.0.0 のタグを打つ（ユーザーの了承を得てから）**

Run: `git switch main && git pull && git tag v2.0.0 && git push origin v2.0.0`
Expected: `release.yml` が GitHub Release を作る。
