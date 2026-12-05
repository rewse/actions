# Pullfrog への移行

## 目的

rewse の各リポジトリで、PR レビュー全般と CI 失敗の修正を [Pullfrog](https://pullfrog.com/) に任せ、public リポジトリでの `rewse/actions/dependabot-review` の利用をやめる。今は Dependabot PR のリスク判定と自動マージだけを自前の action が担っていて、人が開いた PR のレビューと CI 修正は手作業になっている。Pullfrog に寄せれば、public リポジトリではこれらを 1 つの仕組みで扱える。private リポジトリは ruleset を作れず Pullfrog の auto-merge が効かないため、Dependabot の PR には dependabot-review を使い続ける。

## ゴールと非ゴール

- ゴール: public リポジトリ 14 個では、Pullfrog が PR をレビューし、承認した PR は required checks が通ったあと自動で squash マージされる。対象は Dependabot の PR と所有者自身の PR である。
- ゴール: private リポジトリ 2 個では、Dependabot の PR はこれまでどおり dependabot-review が判定して自動マージし、所有者の PR は Pullfrog がレビューする。
- ゴール: 同じ 16 リポジトリで、Pullfrog がレビューした PR の CI 失敗を直して PR ブランチに push する。
- ゴール: `security-findings` を除く 15 リポジトリで、Pullfrog が新しい Issue に既存のラベルを付ける。
- ゴール: 各リポジトリの workflow ファイルを戻し、設定を切り替えれば dependabot-review に戻せる状態を保つ。
- 非ゴール: ラベル付け以外の Issue の自動処理（調査と返信、重複の確認、実装計画、実装）。`security-findings` は Issue を自動で起票する運用なので、ラベル付けも含めて Pullfrog に Issue を触らせない。
- 非ゴール: `rewse/actions` からの `dependabot-review` の削除。コード、テスト、README、リリースタグは残す。
- アンチゴール: 外部コントリビューターの PR が人の確認なしでマージされること。
- アンチゴール: Pullfrog が default branch に直接 push したり、タグを作ったりできること。

## 対象リポジトリ

`actions`、`ansible-playbooks`、`cloudfront-waf`、`continuum-github`、`enecoq-data-fetcher`、`gnucash-import-agent`、`gnucash-quick-expense`、`mac-power-monitor-mqtt`、`outlook-to-icloud-calendar`、`rewse-blog`、`security-findings`、`stock-price-fetcher`、`textlint-config-rewse`、`textlint-rule-ja-space-around-phrase`、`zenn-content` の 15 個と、`dotfiles`（ローカルの clone は `~/git/chezmoi`）である。このうち `security-findings` と `stock-price-fetcher` が private で、残りは public である。

## 制約

- Pullfrog の auto-merge は experimental で、Pullfrog が承認した PR に GitHub ネイティブの auto-merge を設定する仕組みである。base branch に required status check が 1 つ以上ないとマージせず、コメントでそう伝えるだけになる。リポジトリ設定の **Allow auto-merge** も必要で、今は全リポジトリでオフになっている。
- auto-merge は Pullfrog が承認したすべての PR に効き、PR の作成者で絞れない。
- public リポジトリには ruleset `Protect main` があり、`test.yml` と `lint.yml` のジョブを required checks にしている。private リポジトリは GitHub Free なので ruleset を作れない。
- Pullfrog の実行は、Pullfrog の GitHub App が default branch に対して `pullfrog.yml` を dispatch する形で始まる。Dependabot が起動した workflow ではないので、シークレットは Dependabot secrets ではなく Actions secrets（または Pullfrog の secret store）から読まれる。
- Pullfrog は Bedrock を BYOK で使える。workflow の `env:` に `AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL_ID` を渡す。
- 設定は console のほか `pullfrog` CLI（`pullfrog config set <key> <value> --repo <owner/repo>`、個人アカウント共通の値は `--org rewse`）で読み書きできる。CLI は `gh auth token` で認証する。
- `.github` 配下の変更は github-config スキルの規則に従う（`uses:` は commit SHA と `# vX.Y.Z` で固定、トップレベルの `permissions` は `contents: read`、`actions/checkout` に `persist-credentials: false`、ジョブに `name` を付ける）。
- `rewse/actions` の `trufflehog-auto-tag.yml` は、前回のタグ以降のコミットがすべて Dependabot によるもので、変更されたパスが許可リストに収まるときに自動でパッチリリースを切る。squash コミットの author は PR の作成者になるので、Pullfrog が Dependabot の PR に CI 修正を push しても、マージ後のコミットは Dependabot のものとして扱われる。許可リストは利用者が実行しないファイルに限られているため、この判定は変えない。
- Bedrock の API キーは利用者ごとに分け、個別に失効させられるようにする。
- Pullfrog では、write 権限のない人が始めた実行はシェルが常に `restricted` になり、push もできない。fork からの PR の CI 修正やメンションもこの制限の中で動くので、外部コントリビューター向けの別の対策は設けない。
- Pullfrog は、失敗したコミットが Dependabot などのボットによるものだと CI 修正を始めない。Dependabot の PR の CI 失敗は自動では直らず、所有者が `@pullfrog fix the failing check` とメンションして頼む。
- default branch への push とタグの作成は、public リポジトリでは GitHub 側でも止まる。`Protect main` は admin ロール以外に required checks を求め、`release.yml` を持つリポジトリには `Protect release tags` がある。Pullfrog の App はどちらの bypass にも加えない。private リポジトリ 2 個には ruleset がないので、Pullfrog 側の `push: restricted` だけが頼りになる。これは、contents の write 権限を持つ `rewse-dependabot-review` App を今入れている状態と同程度のリスクとして受け入れる（ビルダーの判断）。
- Pullfrog の料金は、個人アカウントでは private リポジトリを含めて無料である。モデルの利用料は Bedrock の請求として AWS アカウントにかかる。利用料の上限やアラートは設けず、所有者が毎月の請求を見て判断する。

## 検討した案

### 人の確認なしでマージする範囲

- A. Dependabot の PR だけ。Pullfrog の設定だけでは実現できず、承認を切ったうえで別の仕組みで auto-merge を有効にする必要がある。
- B. Pullfrog が承認した PR すべて（採用）。設定がもっとも単純になる。所有者自身の PR も LLM の判断と CI だけでマージされることを受け入れる。
- C. すべて手でマージする。もっとも安全だが、Dependabot PR を手でマージする手間が戻る。

### private リポジトリ

- A. 手でマージする。Pullfrog は承認とレビューコメントまで行い、所有者が Merge ボタンを押す。
- B. GitHub Pro にして ruleset を作る。全リポジトリが同じ運用になるが、月 $4 かかる。
- C. Dependabot の PR は今の dependabot-review に任せ、所有者の PR は A と同じく手でマージする（採用）。dependabot-review は ruleset がなくても、呼び出し元以外のチェックが通るのを待ってマージする。保守をやめる対象は public リポジトリでの利用に限られ、dependabot-review のコード、App、Bedrock キーは引き続き使われる。

### 切り替え方

- A. 1 リポジトリで dependabot-review と並走させて判定を比べてから広げる。安全だが時間がかかる。
- B. 16 リポジトリを一度に切り替える（採用）。早く終わる。問題が出たときは全リポジトリで同時に出るので、戻せる状態を残すことで補う。
- C. レビューと CI 修正だけ先に入れ、Dependabot のマージはしばらく dependabot-review に任せる。マージを 2 つの仕組みが担う期間はないが、その間は保守対象が 2 つになる。

## 設計

### Pullfrog の設定

個人アカウント共通の値として次を設定し、リポジトリ単位でしか持てない値は 16 リポジトリそれぞれに設定する。

| 項目 | 値 | 理由 |
| --- | --- | --- |
| Review PRs | オン、新しいコミットで再レビュー | PR レビュー全般を任せる |
| Include PRs opened by bots | オン | Dependabot の PR をレビューする |
| Include PRs from external contributors | オフ | 外部コントリビューターの PR が承認されて自動マージされるのを防ぐ（アンチゴール）。外部の PR は所有者が見る |
| Allow Pullfrog to approve PRs | オン | auto-merge の前提 |
| Auto-merge approved PRs | オン | Dependabot と所有者の PR を自動マージする |
| Fix CI failures（Pullfrog の PR、それ以外の PR） | 両方オン | CI 修正を任せる |
| Address reviews | オン | Pullfrog が開いた PR へのレビューに対応させる |
| Mentions | オン、非コラボレーターからのメンションはオフ | 所有者が `@pullfrog` で頼めるようにする |
| Enrich issues | オフ（`issue.mode` を `none`） | 調査と返信は非ゴール |
| Label issues | オン。`security-findings` だけオフ | 新しい Issue に既存のラベルを付ける |
| push | `restricted` | PR ブランチへの push だけを許し、default branch への push、ブランチ削除、タグの push を禁じる |
| 署名付きコミット（`signed-commits`） | オン | Pullfrog が PR ブランチに push するコミットを Verified にする |
| pre-push フック（`hooks.pre-push`） | リポジトリごとに設定 | push の前に、`lint.yml` と同じ pre-commit の全フックと、そのリポジトリの `AGENTS.md` が定めるテストを走らせる。失敗するとエージェントに出力が返り、直してから push する。macOS や Xcode が要るものなど、`ubuntu-latest` で動かないテストは入れない |
| shell | `restricted` | シークレットをシェルに渡さない |
| モデル | Amazon Bedrock、`BEDROCK_MODEL_ID=global.anthropic.claude-opus-5-5`、`AWS_REGION=us-east-1` | 所有者が Opus 5.5 を指定した。リージョンは dependabot-review と同じ |

private リポジトリ 2 個では、Dependabot の PR を dependabot-review に任せる（[private リポジトリ](#private-リポジトリ)）。この 2 個では次をリポジトリ単位で変える（ビルダーの判断）。

- Include PRs opened by bots をオフにする。dependabot-review と Pullfrog が同じ PR を二重に判定して、食い違う結論を出すのを防ぐ。Fix CI failures の「それ以外の PR」は Pullfrog がレビューした PR だけが対象なので、Dependabot の PR に Pullfrog が push することもなくなる。
- Auto-merge approved PRs をオフにする。required check がないとマージされず、承認するたびに「マージしない」というコメントが付くだけになるためである。所有者の PR は、Pullfrog の承認を見て手でマージする。

Review PRs の custom instructions には、Dependabot の PR について次を書く。dependabot-review の `agent/prompt.md` にある判定基準を移したもので、承認は low に、request changes は medium と high に当たる（ビルダーの判断）。

- 更新される依存関係に major 更新、または更新種別が判断できないものが 1 つでも含まれる PR は承認せず、変更点と利用箇所への影響を書いて request changes にする。
- Docker イメージの更新は、タグが同じで digest だけが変わる場合を patch 相当として扱う。
- 承認してよいのは、changelog に破壊的変更、非推奨 API の削除、文書化された挙動の変更がなく、リポジトリが使う API に影響しない patch または minor 更新に限る。
- リポジトリが使う API が変わる更新、実行環境の要件や `engines` が変わる更新、セキュリティに関わる挙動の変更、メンテナーやソース URL の変更などサプライチェーン上の兆候がある更新は承認しない。
- `AGENTS.md` や変更行の近くのコメントが、バージョンと一緒に動かすべき値を定めているのに PR がそれを変えていない場合は承認せず、取り残された値を挙げる。
- 迷ったら承認しない。

Fix CI failures の custom instructions には、テストのアサーションを弱めたり、lint や型の指摘を抑止コメントで黙らせたりして CI を通さないことを書く。

### workflow とシークレット

各リポジトリに `.github/workflows/pullfrog.yml` を追加する。public リポジトリ 14 個では、同じコミットで `.github/workflows/dependabot-review.yml` を削除する。private リポジトリ 2 個では `dependabot-review.yml` を残す。`pullfrog.yml` は Pullfrog が要求する形（`pullfrog init` が生成する内容）を github-config スキルの規則に合わせて書き直したものとし、Bedrock の 3 つの値を `env:` で渡す。`ubuntu-latest` には uv が入っていないので、pre-push フックのために、Pullfrog のステップの前で `astral-sh/setup-uv` を実行する。

`gnucash-quick-expense` のテストは PostgreSQL 16 を必要とする。このリポジトリの `pullfrog.yml` にだけ、`test.yml` と同じ `postgres:16` の service（digest とヘルスチェックも同じ）を足し、`env:` で `GQE_TEST_DATABASE_URL=postgresql://postgres:test@127.0.0.1:5432/postgres` を渡す。Pullfrog のシェルは許可リストにない環境変数を通さないので、`env-allowlist` に `GQE_TEST_DATABASE_URL` を加える。値は使い捨てのテスト用 DB の接続先であり、シェルに見えてよい。Docker を `hooks.setup` から起動する方法は、Pullfrog のサンドボックスで Docker が使えるかが確かめられていないので採らない。

Include PRs opened by bots は `pullfrog` CLI にキーがないので、console で設定する。ほかの設定は CLI で流す。

Bedrock の API キーは Pullfrog 専用に分ける。`bedrock:InvokeModel`、`bedrock:InvokeModelWithResponseStream`、`bedrock:CallWithBearerToken` だけを許す IAM ユーザー `pullfrog` を CloudFormation で作る。テンプレートは `rewse/actions` の `pullfrog/infra/bedrock-user.yaml` に置き、`dependabot-review/infra/bedrock-user.yaml` と同じ形で書く。`pullfrog/` には Pullfrog の設定に関わるファイル（設定スクリプト、custom instructions、pre-push フック）もまとめ、`dependabot-review/` と同じく 1 つの仕組みのファイルを 1 つのディレクトリに収める。`pullfrog/` は `action.yml` を持たない設定のディレクトリであり、README にそう書いて action と取り違えないようにする。発行したキーは各リポジトリの Actions secret `AWS_BEARER_TOKEN_BEDROCK` に登録する。キーは Pullfrog の secret store には置かない。キーに有効期限は付けず、dependabot-review のキーと同じく、漏洩が疑われたときに発行し直して 16 リポジトリの secret を更新する（ビルダーの判断）。

public リポジトリ 14 個で **Allow auto-merge** をオンにする。

### 戻せる状態の維持

次のものは残す。

- `rewse/actions` の `dependabot-review` のコード、テスト、README、リリースタグ。`rewse/actions` の Dependabot 更新とテストもこれまでどおり続ける。
- `rewse-dependabot-review` GitHub App とそのインストール。
- IAM スタック `dependabot-review` と、その Bedrock API キー。
- 各リポジトリの Dependabot secrets（`DEPENDABOT_APP_CLIENT_ID`、`DEPENDABOT_APP_PRIVATE_KEY`、`BEDROCK_API_KEY`）。

戻すときは、public リポジトリで `dependabot-review.yml` を削除したコミットを revert し、`pullfrog/configure.sh` でそのリポジトリを `public` から `private` の一覧に移して流し直し、console で Include PRs opened by bots をオフにする。一覧を移さずに Auto-merge だけをオフにすると、次に `configure.sh` を全リポジトリに流したときにオンに戻る。

### ドキュメント

- github-config スキル（`~/git/chezmoi` で管理）の「New repository setup」と「Specific workflows」を Pullfrog 前提に書き換える。全リポジトリに必須の workflow を `pullfrog.yml` にし、`dependabot-review.yml` と 3 つの Dependabot secrets は private リポジトリだけに求める。新しいリポジトリでの手順（Pullfrog App のインストール、`pullfrog config set`、Actions secret の登録、public リポジトリでの Allow auto-merge）を載せる。public リポジトリを dependabot-review に戻す手順への参照も残す。今のスキルが `KIRO_API_KEY` と書いているずれも、この書き換えで解消する。
- `rewse/actions` の README の dependabot-review の節に、rewse では private リポジトリだけで使っていることと、public リポジトリを戻すときの手順を書く。

## 所有者が手で行う作業

- Pullfrog への GitHub ログインと、Pullfrog GitHub App の 16 リポジトリへのインストール（ブラウザー操作）。
- IAM ユーザー `pullfrog` のデプロイと API キーの発行（admin 権限が要る）。
- Bedrock の API キーを 1Password に保存する。

## ビルダーに任せること

- `pullfrog.yml` の具体的な内容（Pullfrog が要求する trigger、`id-token: write` などジョブに必要な権限）。
- 個人アカウント共通で持てる値とリポジトリ単位で持つ値の振り分け。`pullfrog config keys` と `pullfrog config describe` で確かめる。
- 16 リポジトリへの変更の配り方（1 コミットずつ直接 push するか、PR にするか）。各リポジトリの `AGENTS.md` の規則に従う。
