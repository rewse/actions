# dependabot-review のフォルダー構成

## 目的

`dependabot-review/` の直下には 22 個のファイルが並んでいて、目当てのファイルが探しにくい。役割ごとにサブフォルダーへ分けて、どこを見ればよいかを名前で分かるようにする。

## ゴールと非ゴール

- ゴール: 直下に置くものを `action.yml` とサブフォルダーだけにし、Python とプロンプトを直すなら `agent/`、手順のシェルスクリプトを直すなら `scripts/`、利用者がデプロイするテンプレートなら `infra/` と分かる構成にする。
- 非ゴール: スクリプトやプロンプトの中身、action の入出力、挙動は変えない。ファイル名も変えない。
- アンチゴール: 利用側の `uses: rewse/actions/dependabot-review@v2` が壊れること。`action.yml` は直下から動かさない。

## 制約

- 利用側は `dependabot-review/action.yml` を参照するため、その位置は固定である。action のファイルは同じタグから取得されるので、それ以外の移動は利用側にとって破壊的変更にならない。
- AGENTS.md の自動タグ条件により、この変更は手動リリースになる。
- setup-uv は action のディレクトリで実行し、PR head の uv 設定を読まないようにしている。移動後も Python プロジェクトのディレクトリ（action 内）で実行する。

## 検討した案

- A. 役割ごとに分ける（採用）。`agent/`、`scripts/`、`infra/` の 3 つに分ける。境目がはっきりしていて、Python プロジェクトが 1 フォルダーに収まるため、uv と Dependabot の設定もそのフォルダーを指すだけで済む。
- B. action.yml の流れ（gate、review、comment、merge）ごとに分ける。`render-comment.sh` と `post-comment.sh` は 2 か所で使うため置き場所が曖昧になり、フォルダーと修正箇所が A より多い。
- C. 移動せず、action.yml の冒頭にファイル一覧のコメントを書く。修正は少ないが、22 個が並ぶ状態が残り、探しにくさはほとんど解消しない。

## 構成

```
dependabot-review/
  action.yml
  agent/
    .python-version  prompt-end.md  prompt.md  pyproject.toml
    review.py  review_tools.py  uv.lock
  infra/
    bedrock-user.yaml
  scripts/
    build-prompt.sh  check-dry-run.sh  check-status.sh  copy-checkout.sh
    digest-updates.jq  digest-updates.sh  merge-pr.sh  parse-verdict.sh
    post-comment.sh  render-comment.sh  run-review.sh  semver-gate.sh
    wait-checks.sh
```

`infra/` は利用者の指定による。リポジトリ直下ではなく `dependabot-review/` の下に置くのは、テンプレートがこの action 専用だからである（実装側の判断）。

## 合わせて直す箇所

- `dependabot-review/action.yml`: `$GITHUB_ACTION_PATH/<script>` を `$GITHUB_ACTION_PATH/scripts/<script>` に、`uv sync --project` と setup-uv の `working-directory` を `agent/` に向ける。
- `scripts/build-prompt.sh` と `scripts/run-review.sh`: プロンプトと `review.py` を `../agent/` から読む。
- `.github/dependabot.yml`: uv の `directory` を `/dependabot-review/agent` にする。github-actions の `/dependabot-review` は action.yml の位置なので変えない。
- `.pre-commit-config.yaml`: `bedrock-user.yaml` を対象にする `files:` を新しいパスにする。
- `tests/`: 各テストのスクリプトパス、`tests/python/conftest.py` の import パス、`test_run_review.sh` の期待値、そのほかのコメント。
- `README.md` の `--template-file` と、AGENTS.md の `uv lock --project` と `dependabot-review/pyproject.toml` などのパス。
- `.github/workflows/` などにほかの参照があれば、それも直す。

## 実装側に任せること

- `git mv` でファイルを移し、履歴を追えるようにする。
- コミットの分け方とリリース番号。挙動を変えない `refactor:` なので patch リリースを想定する。
- 検証は AGENTS.md の pre-commit とテストスクリプトの実行で行う。加えて `agent/` で `uv sync --frozen` が通ることを確かめる。
