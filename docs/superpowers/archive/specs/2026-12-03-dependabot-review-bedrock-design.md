# dependabot-review を Strands Agents と Amazon Bedrock に移す

## 目的

`dependabot-review` は、Dependabot の PR のリスク評価を Kiro CLI の headless mode で行っている。Kiro CLI を動かすには API キーが要り、そのキーは Kiro の Pro、Pro+、Power のサブスクリプションでしか発行できない。評価部分を Strands Agents で書いたエージェントに置き換え、Amazon Bedrock を通常の API 従量課金で呼ぶようにする。AWS アカウントがあれば誰でもこの action を使えるようにするのが狙いで、自分のリポジトリでもサブスクリプションへの依存がなくなる。

## ゴール

- リスク評価を Strands Agents と Bedrock で行う。評価の基準、入力、出力の形（`risk`、`summary`、`reasons`）は今と同じにする。
- 呼び出し側の準備は、Bedrock API キーを Dependabot secret に 1 つ登録することだけにする。手間は今の `KIRO_API_KEY` と同じ。
- エージェントのツールは、チェックアウトのコピーと評価の入力を読むことだけに限る。この守りは今の Kiro エージェントと同じ強さを保つ。
- semver ゲート、作成者の確認、ラベル、コメント、CI 待機、App トークンでのマージは変えない。

## 非ゴール

- Kiro CLI を選べる形で残すこと。Kiro 関連のコード、入力、ドキュメント、AGENTS.md のインストーラの例外はすべて削除する。
- OIDC と IAM ロールによる認証。API キーで認証する方式だけを実装する。
- 評価基準やプロンプトの中身の改善。変えるのは、移行で必要になる箇所だけにする。
- 呼び出し元リポジトリの移行。この作業は v2.0.0 のリリースまでとし、各リポジトリでの secret 登録と caller の書き換えは、README に手順を書いたうえで別の作業として行う。このリポジトリ自身の caller（`.github/workflows/dependabot-review.yml`）も、v1 と `KIRO_API_KEY` のまま残し、その移行作業で切り替える。

## アンチゴール

- PR 本文や diff に仕込まれた指示に従って、エージェントがチェックアウトの外を読めたり、書き込みやコマンド実行ができたりすること。
- 評価ステップに Bedrock API キー以外の資格情報が渡ること。
- 判定を取り出せないとき、ツールが失敗したとき、タイムアウトしたときに、`high` 以外の評価になること。今の action と同じく、失敗はすべて `high` として扱いジョブを失敗させる。

## 制約

- この action は composite action で、同梱のスクリプトを `$GITHUB_ACTION_PATH` から呼ぶ。この構成は変えない。
- Dependabot が起動したワークフローが読めるのは Dependabot secrets だけ。
- 依存はすべて固定する。`uses:` はフル SHA と `# vX.Y.Z` で指定し、Python の依存は `uv.lock` のハッシュで固定する。どのエコシステムでも、リリースから 4 日経っていない版は入れない。
- 入力名が変わる破壊的変更なので、v2.0.0 としてリリースする。
- 検証は AGENTS.md の Validation に従う（`uvx pre-commit run --all-files` と `tests/test_*.sh`）。新しいテストスクリプトは `.github/workflows/test.yml` に 1 つずつ `run:` ステップとして加える。

## 検討した作り方

1. 同梱の Python スクリプトと自作ツール（採用）。`dependabot-review/` に `pyproject.toml` と `uv.lock` を置き、`uv run --frozen` で Strands のエージェントを動かす。読み取り用のツールは自作し、読める範囲をツールのコードで絞る。判定は Strands の structured output で受け取る。
2. `strands-agents-tools` の既製ツール。自作するコードは減る。しかし `file_read` は読める範囲を絞れないうえ、シェルを実行するツールが同じパッケージに入っている。upstream が書いた PR 本文と diff を読ませる用途では、今の「読み取り専用で範囲を限定」より守りが弱くなるので採らない。
3. コンテナイメージにまとめる。依存をイメージに焼き込めるが、イメージのビルドと配布の仕組みが増え、起動も遅くなる。composite action の今の構成にも合わないので採らない。

ユーザーは 1 を選んだ。認証は Bedrock API キーだけにすることも、ユーザーが選んだ（API キーと OIDC の両方に対応する案と、OIDC だけにする案もあった）。

## 決まったこと

### action の入力

| 入力 | 既定 | 説明 |
|------|------|------|
| `app-client-id` | 必須 | 変更なし |
| `app-private-key` | 必須 | 変更なし |
| `aws-region` | `us-east-1` | Bedrock を呼ぶリージョン |
| `bedrock-api-key` | 必須 | Bedrock API キー |
| `bedrock-model` | `global.anthropic.claude-sonnet-5-5` | Bedrock のモデル ID または推論プロファイル ID |
| `dry-run` | `"false"` | 変更なし |

`bedrock-model` の既定値 `global.anthropic.claude-sonnet-5-5` は、`us-east-1` の `list-inference-profiles` で ACTIVE と確認した。

`kiro-api-key` と `kiro-model` は削除する。今の `kiro-api-key` の扱いは `bedrock-api-key` がそのまま引き継ぐ。値が空のときの扱いもそのままで、Dependabot 以外が起動した実行なら `Risk: skipped` にし、Dependabot が起動した実行ならエラーにする。`FORBIDDEN_TEXT` に渡す値も `bedrock-api-key` に変わる。

### 実行

- `astral-sh/setup-uv` を SHA で固定して入れる。そのあと、評価のステップで `uv run --frozen --project "$GITHUB_ACTION_PATH"` を実行し、同梱のエージェントスクリプトを動かす。Python のバージョンは `dependabot-review/.python-version` で固定する。
- 評価ステップの環境変数として渡すのは `AWS_BEARER_TOKEN_BEDROCK`（`bedrock-api-key` の値）、リージョン、モデル ID だけ。`GITHUB_TOKEN` と App の秘密鍵は渡さない。
- 全体を `timeout 600` で 10 分に制限する。Bedrock の呼び出しが一時的に失敗したときは、botocore の `total_max_attempts` で回数を限って再試行する。
- 作業ディレクトリは今と同じく、`copy-checkout.sh` で作ったチェックアウトのコピー（`.git` を除く）にする。`.kiro` を除く処理と、Kiro について書いたコメントは削除する。

### エージェントのツール

ツールは `read_file`、`list_directory`、`grep` の 3 つを自作する。どのツールも、渡されたパスの symlink を解決してから判定し、チェックアウトのコピーと入力ディレクトリの外を指していれば拒否する。`grep` はシェルを呼ばず、Python の中で検索する。ファイルを読む量と、返す結果の件数や長さには上限を設け、モデルに返す文脈が際限なく膨らまないようにする。

### 判定の受け取り方

判定は structured output で受け取る。型は Pydantic のモデルで、`risk` は `low`、`medium`、`high` のどれか、`summary` は文字列、`reasons` は文字列の配列とする。エージェントスクリプトは、この判定を JSON ファイルに書き出す。

nonce は廃止する。nonce は、自由記述の出力から最後の行を拾う方式で、PR 本文に仕込まれた判定と本物を見分けるためのものだった。structured output では判定がモデルのツール呼び出しとして返るので、PR 本文に書かれた文字列が判定として拾われることはない。`build-prompt.sh` から nonce を外し、`prompt.md` と `prompt-end.md` の「最終行に JSON を書く」という指示も外す。タグで区切ることとエスケープすることは残す。

`parse-verdict.sh` は、判定の JSON ファイルを検査するスクリプトに作り替える。最終行を拾う処理と nonce の照合は外す。型の検査、文字数の上限、資格情報の漏れの検査（GitHub トークン、PEM、`FORBIDDEN_TEXT` とその分割・base64・hex 形）はそのまま残す。終了コードの意味（1 は判定が不正、2 は漏れ）も変えない。

### 表示

- コメントの見出しを `## Kiro risk review` から `## Dependabot risk review` に、隠しマーカーを `<!-- dependabot-kiro-review -->` から `<!-- dependabot-review -->` に変える。マーカーを探して使う処理はないので、変えても動作に影響はない。
- エラーメッセージと `summary` の文言にある「Kiro」は、Bedrock またはモデルを指す言い方に変える。

### 依存の更新

`.github/dependabot.yml` に `uv` エコシステムのエントリを足す。対象は `/dependabot-review`、`cooldown.default-days` は 5、更新はグループにまとめる。`uv.lock` は 4 日の `exclude-newer` で作る。

### Bedrock API キー

- キーは Bedrock の長期 API キーで、有効期限はなし。今の Kiro キーと同じく dependabot-review 専用の 1 本とし、すべての呼び出し元リポジトリで共有する。
- キーを紐づける IAM ユーザーは、このリポジトリに置く CloudFormation テンプレートで定義する。権限は Bedrock の Invoke 系（`bedrock:InvokeModel` と `bedrock:InvokeModelWithResponseStream`）と `bedrock:CallWithBearerToken` だけにする。`bedrock-model` で別のモデルに切り替えられるよう、すべての推論プロファイルと基盤モデルを対象にする。リポジトリは公開されているので、テンプレートにアカウント ID などの環境固有の値を書かない。
- キーそのものは CloudFormation では発行できない見込みなので、スタックを作ったあと CLI で発行する。実装の最初にこの点を確かめ、発行手順を README に書く。

### ドキュメントと移行

- README の Kiro に関する記述を書き換える。対象は、評価の仕組み、入力の表、IAM ユーザーとキーの用意、secret の登録手順、ローテーション、呼び出し例。
- AGENTS.md の「Kiro CLI Installer」の節を削除する。
- README には、既存の呼び出し元を v1 から v2 に移す手順も書く。`BEDROCK_API_KEY` を Dependabot secret に登録し、caller の入力名を v2 に合わせ、移行し終えたら `KIRO_API_KEY` を削除する、という流れになる。実際の移行は非ゴールに書いたとおり、この作業には含めない。

## 実装者に任せること

- エージェントスクリプトのファイル名とモジュール構成、ツールごとの上限値。
- Python のテストの書き方。ただし CI からは `tests/test_*.sh` の形で呼べるようにする。
- Python 用の pre-commit フック（ruff など）を足すかどうか。
- 環境にある別の AWS 資格情報（インスタンスメタデータなど）を、評価ステップで使わせないようにする方法。
