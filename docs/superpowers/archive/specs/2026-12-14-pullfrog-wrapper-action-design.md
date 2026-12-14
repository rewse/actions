# Pullfrog ラッパーアクションの設計

## 目的と背景

Pullfrog（`pullfrog/pullfrog`）はほぼ毎日リリースされ、rewse の 16 リポジトリすべてが `pullfrog.yml` で `pullfrog/pullfrog/pinned@vX.Y.Z` を直接使っている。`pullfrog/review-instructions.md` は Pullfrog 自身の更新を常に承認しないので、各リポジトリの `pullfrog` グループの Dependabot PR は毎週 16 本とも人が手でマージしている。

この「人が見る」ルールには、守っているものがほとんどない。

- Pullfrog のレビューは既定ブランチ上の `workflow_dispatch` として動くので、判定するのは採用済みの古い版で、審査される新しい版はレビュー中に一度も実行されない。判定するモデルは利用者の Bedrock のモデルである。
- プロンプトは Pullfrog のサーバーが `prompt` 入力として渡すので、ベンダーが侵害されたときは CLI の版に関係なく任意の PR を承認させられる。CLI の更新を人が見てもこの経路は塞がらない。
- PR の差分は版の文字列と `actions.lock` だけで、npm バンドルの中身を人が毎週読んで悪意を見つけるのは現実的でない。

ルールを入れた spec（`docs/superpowers/archive/specs/2026-12-12-pullfrog-dependabot-tuning-design.md`）と PR #53 にも、「Pullfrog 自身の更新は人が見る」以上の理由は書かれていない。

一方で、Pullfrog が承認やマージの条件を緩めるリリースは、全リポジトリの自動マージの基準を変える。v0.1.140（2026-11-21）から v0.1.183（2026-12-14）までの 44 リリースのうち、v0.1.157（P2 だけなら承認）、v0.1.169（re-review で直った指摘を取り下げ、まれなケースを非ブロッキングにする）、v0.1.177（P1 を主要経路のバグに狭める）の 3 つがこれに当たった。v0.1.183（利用上限で止まった run の `pullfrog` チェックを neutral にする）も緩める変更だが、ruleset `Protect main` が必須にしているのは `pre-commit` だけなので、rewse のリポジトリには届かない。

そこで、Pullfrog の版を `rewse/actions` のラッパーアクション 1 か所に集める。Pullfrog の更新は `rewse/actions` で 1 回だけ審査し、狭い基準で Pullfrog に判定させ、通ったものは自動でタグを付けて各リポジトリに配る。

## ゴール

- 16 リポジトリが Pullfrog の版を直接持たず、`rewse/actions/pullfrog@vX.Y.Z` を使う。
- Pullfrog の版を上げる Dependabot PR は `rewse/actions` にだけ立つ。
- `rewse/actions` で、Pullfrog の更新を他の action と同じルールで審査する。Pullfrog に固有の保留理由は、承認やマージの条件を緩める変更だけにする。
- Pullfrog の更新だけを含む `rewse/actions` の変更には、決定的なゲートを通ったら自動でパッチリリースのタグを付ける。
- 人が判断するのは、保留された Pullfrog の版について `rewse/actions` で 1 回だけにする。

## 非ゴール

- Pullfrog のサーバー側（プロンプト、トークン発行）の信頼モデルは変えない。
- `pullfrog/configure.sh` が設定する Pullfrog のリポジトリ設定（approve、auto-merge、bots の扱いなど）は変えない。
- Pullfrog に渡すモデル、リージョン、pre-push フックなど、呼び出し側の他のステップは変えない。
- `dependabot-review` を使うプライベートリポジトリ（security-findings、stock-price-fetcher）の Dependabot PR の扱いは変えない。この 2 つでは `dependabot-review` がもう Pullfrog の更新を自動でマージしている（stock-price-fetcher #32、#33）。`rewse/actions` の更新に変わっても、手作業は増えない見込みである。

## アンチゴール

- 公開から 96 時間たっていない Pullfrog のリリースが、どの経路からでもリポジトリに届くこと。
- 承認やマージの条件を緩める Pullfrog のリリースが、人の判断を経ずに届くこと。
- ラッパーへの切り替えで、16 リポジトリの Pullfrog の run が同時に止まること。

## 制約

- composite action の中の `uses:` は `actions.lock` の対象外なので、full SHA と `# vX.Y.Z` で固定する（`dependabot-review/action.yml` と同じ）。呼び出し側の `actions.lock` は、`rewse/actions@vX.Y.Z` の `uses` に SHA キーの `pullfrog/pullfrog@<sha>` を持つ。
- `pinned` パスは、コミット SHA が指すリリースの npm パッケージだけをインストールする（v0.1.166 以降）。ブートストラップが `npm_config_min_release_age=0` を設定するので、npm 側の公開日数の制限は効かない。
- Dependabot のクールダウンはタグのコミット日時から数えることがあり、v0.1.168 は GitHub Release の公開から 83 時間で通った。96 時間はレビュー指示と自動タグのゲートで GitHub Release の `published_at` を基準に確かめる。
- `rewse/actions` のタグはリポジトリ全体で 1 つの版を共有する。`v*` タグは ruleset `Protect release tags` で保護され、作れるのは管理者とリリース専用の GitHub App だけである。
- 自動タグのワークフローはゲートのスクリプトを最新のリリースタグから読む。ゲートの変更が効くのは、手動のリリースを 1 回経たあとである。
- `pinned` は `post` ステップ付きの node24 アクションで、`token` の既定値は `github.token` である。Pullfrog のサーバーは workflow の YAML を読まない（`progress_comments` 入力の説明による）。
- 各リポジトリへの反映は、`pullfrog/configure.sh` が `prompts.review` を設定して初めて効く。

## アプローチ

検討した案は 4 つある。

1. **パッチ更新を無視する**: 各リポジトリの `dependabot.yml` の `ignore` で `pullfrog/pullfrog*` の `version-update:semver-patch` を止める。設定 1 行で手間はなくなるが、`0.1.x` のあいだは `0.2.0` まで更新が来ず、バグ修正も入らない。
2. **決定的な自動マージのワークフロー**: LLM を使わないワークフローが、Dependabot の Pullfrog の PR を条件付きで各リポジトリでマージする。自己承認は起きないが、承認条件を緩めるリリースもそのまま通る。16 リポジトリにワークフローを配る必要もある。
3. **一括マージスクリプト**: 人が 1 回判断し、開いている Pullfrog の PR を全リポジトリでまとめてマージする。ルールは変わらず、毎週の判断と実行が残る。
4. **ラッパーアクション**（採用）: `rewse/actions/pullfrog` が Pullfrog の版を持ち、審査とリリースは `rewse/actions` で 1 回だけ行う。各リポジトリには自分のアクションの更新として届くので、クールダウンなしで既存のルールのまま自動マージされる。`rewse/actions/trufflehog` が同じ形でもう動いている。

利用者は案 4 を選び、`rewse/actions` での審査は狭い基準で Pullfrog に任せ、リリースは自動タグにすると決めた。人が版の差分を読んでも悪意は見抜けないので、人が判断するのは Pullfrog が保留した版だけにする。

## 設計

### ラッパーアクション

`pullfrog/action.yml` を composite action として追加する。入力は、16 リポジトリが今渡している `prompt` だけにする。

```yaml
name: Pullfrog
description: Run the Pullfrog agent at the release this action pins.

inputs:
  prompt:
    description: Agent prompt that the Pullfrog server dispatches.
    required: false

runs:
  using: composite
  steps:
    - name: Run agent
      uses: pullfrog/pullfrog/pinned@<40-hex SHA>  # v0.1.168
      with:
        prompt: ${{ inputs.prompt }}
```

最初に固定するのは、今 16 リポジトリが使っている v0.1.168 の SHA とする。切り替えで Pullfrog の挙動が変わらないようにするためである。

`AWS_BEARER_TOKEN_BEDROCK`、`AWS_REGION`、`BEDROCK_MODEL_ID` と、gnucash-quick-expense の `GQE_TEST_DATABASE_URL` などは、呼び出し側のステップの `env` から渡す。呼び出し側の `env` が composite の中の `uses:` ステップに届くことは、パイロットの run で確かめる。届かない場合は、ラッパーに入力を足して `env` に写す。

`pullfrog/` にはすでに `configure.sh`、レビュー指示、`pre-push/`、`infra/` がある。`action.yml` はそこに並べ、README の「`pullfrog/` is not an action」を書き換える。

### レビュー指示

`pullfrog/review-instructions.md` の「Never approve an update of `pullfrog/pullfrog` ...」を、次の 2 つのルールに置き換える。

1. `pullfrog/pullfrog`（`pinned` パスを含む）の更新は、他の action と同じルールで審査する。そのうえで、承認やマージの条件を緩める変更を含む版は承認しない。対象は、ブロッキングの指摘が残っていても承認する、指摘をブロッキングから非ブロッキングに移す、P0 や P1 が覆う範囲を狭める、レビューを経ずにマージできる経路を足す、といった変更である。このリポジトリが使っていない機能やチェックに関わる変更は理由にしない。たとえば、必須チェックにしていない `pullfrog` チェックの結論の変更は理由にならない。Pullfrog に組み込まれたプロンプトの変更も、この基準だけで判断し、「モデルに送るプロンプトの変更」のルールは当てはめない。
2. `rewse/actions` の更新で、`pullfrog/` の下の変更が `pullfrog/action.yml` の `pullfrog/pullfrog/pinned` の固定の移動だけのものは、`rewse/actions` で審査と自動タグのゲートを経ている。Pullfrog のリリースの内容を理由に保留しない。`actions.lock` の `owner_id` と `repo_id` の照合は、入れ子の `pullfrog/pullfrog@<sha>` にもいつもどおり当てはめる。

96 時間のルール、緊急更新の例外、`actions.lock` の照合、手で保守する値の取り残し、メンテナーやソース URL の変更、「迷ったら承認しない」、保留を P1 以上にするルールは変えない。

### Dependabot（`rewse/actions`）

- `github-actions` エントリの `directories` に `/pullfrog` を足す。`tests/test_dependabot_coverage.sh` は `action.yml` のあるディレクトリをすべて要求するので、足さないと落ちる。
- `pullfrog` グループと `github-actions` グループの `exclude-patterns` は残す。Pullfrog の更新は他より保留されやすく、同じグループにすると保留のたびに他の action も止まるからである。コメントの理由はそう書き直す。
- スケジュールは他と同じ weekly のままにする（設計者の判断）。trufflehog の docker エントリは反映の遅れを縮めるため daily にしているが、Pullfrog は数日遅れても困らない。

### 自動タグ

`.github/scripts/next-auto-tag.sh` を広げ、前回のタグからの変更に Pullfrog の固定の更新も認める。ワークフローは `trufflehog-auto-tag.yml` を `auto-tag.yml` に改名し、`push` の `paths` に `pullfrog/action.yml` を足す。日次の schedule と `workflow_dispatch` はそのまま残す。

Pullfrog の固定の更新が通る条件は、次のすべてである。

- 前回のタグからのコミットがすべて Dependabot によるもので、変更されたパスが許可リストの中にある。許可リストに `pullfrog/action.yml` を足す。
- `pullfrog/action.yml` の前回のタグとの差分が、`uses: pullfrog/pullfrog/pinned@<40-hex SHA>  # vX.Y.Z` の 1 行だけである。
- 新しい版が前回のタグの版より新しい。
- 固定した SHA が、GitHub API で `pullfrog/pullfrog` のタグ `vX.Y.Z` が指すコミットと一致する。注釈付きタグは参照先をたどる。
- `pullfrog/pullfrog` の GitHub Release `vX.Y.Z` の `published_at` から 96 時間以上たっている。
- `pullfrog/action.yml` を変えたコミットが、マージ済みの PR から来ている。その PR の head コミットに `pullfrog[bot]` の `APPROVED` レビューが付いているか、PR をマージしたのが `rewse` である。
- GitHub API に届かないときは、タグを付けない。

最後の条件は、author の偽装を防ぐためにある。TruffleHog はイメージの digest を照合して中身を確かめられる。一方、Pullfrog で承認条件を緩める版を止められるのはレビューだけである。`main` に push できるトークンが漏れても、レビューを経ていない固定の移動は配られない。この条件のために、ゲートは `pullfrog/action.yml` を許可リストに加える。`AGENTS.md` の「呼び出し側が実行しないファイルだけを許可パスにする」原則の例外になるので、その理由を `AGENTS.md` の Releases 節に書く。

TruffleHog の条件は今のまま残す。前回のタグからの変更に TruffleHog の更新と Pullfrog の更新の両方が含まれる場合は、それぞれが条件を満たしたときだけタグを付ける。

### 保留された版を採用しないとき

Pullfrog のリリースは累積的である。承認条件を緩める変更が一度入ると、それ以降の Pullfrog の PR はすべてその変更を含み、保留が続く。そこで、古い版に留まることはしない。緩める変更を打ち消すルールをレビュー指示か `configure.sh` に足し、そのうえでその版を採用する。v0.1.157 のあとに 529f89b（保留を P1 以上にするルール）を足したのが前例である。`dependabot.yml` の `ignore` で止めると、バグ修正や守りを強める変更も届かなくなるので使わない。この手順を README の `pullfrog` の節に書く。

### 呼び出し側（16 リポジトリ）

対象は `pullfrog/configure.sh` の `public` と `private` にある 16 リポジトリで、`rewse/actions` 自身も含む。各リポジトリで、次の変更を 1 コミットにまとめる。

- `.github/workflows/pullfrog.yml`: `uses: pullfrog/pullfrog/pinned@v0.1.168` を `uses: rewse/actions/pullfrog@vX.Y.Z` に替える。`with` と `env` はそのまま残す。直前のコメントは、版はラッパーが固定し `rewse/actions` が審査してリリースする、という内容に書き直す。
- `.github/dependabot.yml`: `pullfrog` グループと `exclude-patterns` を消す。
- `.github/workflows/actions.lock`: `gh actions-lock` で作り直し、`gh actions-lock --verify` で確かめる。

### その他のドキュメントとテスト

- `README.md`: `pullfrog` の節に、ラッパーアクションの使い方と、版の更新が自動タグで配られることを書く。
- `tests/test_pullfrog_review_instructions.sh`: 「never approve」の固定をやめ、狭い基準と呼び出し側のルールを固定する。
- `tests/test_next_auto_tag.sh`、`tests/test_trufflehog_auto_tag.sh`: Pullfrog の固定の更新が通る場合と、各条件を外した場合を足す。ワークフローを改名するなら、テストも合わせる。
- `~/git/chezmoi` の github-config スキル: Dependabot の節にある `pullfrog` グループの例外を消し、呼び出し側は `rewse/actions/pullfrog` を使うと書く。`pullfrog.yml` の例があれば合わせる。

### 展開の順序

1. このブランチの PR を `rewse/actions` にマージし、手動で `v2.3.0` を付ける。新しいアクションの追加なのでマイナーリリースとする。
2. `pullfrog/configure.sh` を全リポジトリに対して実行し、新しいレビュー指示を反映する。
3. パイロットとして、`rewse/actions` の `pullfrog.yml` を `rewse/actions/pullfrog@v2.3.0` に切り替える。PR を 1 つレビューさせ、run のログで次の 3 点を確かめる。
   - ラッパーが v0.1.168 をインストールしていること
   - Bedrock の `env` が届いていること
   - post ステップが動いていること

   確かめたら、手動で `v2.3.1` を付ける。人のコミットがタグの後ろに残ると、自動タグのゲートが止まり続けるからである。`pullfrog.yml` から `./pullfrog` を参照する案は採らない（設計者の判断）。マージした時点で、ゲートの 96 時間の確認を経ていない版が `rewse/actions` で動いてしまうからである。
4. 残りの 15 リポジトリを `rewse/actions/pullfrog@v2.3.1` に切り替える。開いたままの `pullfrog` グループの Dependabot PR（ansible-playbooks #115 など）は、切り替えたあとに閉じる。
5. 次の週の Dependabot で `rewse/actions` に Pullfrog の PR が立ち、Pullfrog の判定のあとに自動タグが付くことを確かめる。

push と PR の作成は、利用者に確認してから行う。

## 検証

- `rewse/actions` の pre-commit と `tests/test_*.sh` がすべて通る。
- ゲートのスクリプトのテストが、Pullfrog の更新が通る場合に加えて、各条件を外した場合をすべて拒否する。外す条件は、Dependabot 以外のコミット、2 行以上の差分、古い版、SHA の不一致、96 時間未満、承認もなく `rewse` のマージでもない PR、PR を経ないコミット、API の失敗である。
- パイロットの run が成功し、ログで上の 3 点を確かめられる。
- 切り替えた各リポジトリで `gh actions-lock --verify` が通り、次の Pullfrog の run が成功する。

## 実装者に任せること

- ゲートのスクリプトを 1 本のまま広げるか、Pullfrog 用に分けるか。どちらでも、ワークフローが最新のリリースタグから読む構造は保つ。
- レビュー指示の英語の言い回し。上の 2 つのルールの範囲は変えない。
- 16 リポジトリのコミットメッセージと、各リポジトリの `AGENTS.md` やテストで `pullfrog/pullfrog` の版を参照している箇所の追従。continuum-github のテストは workflow のピンをそろえることを求めているので、確認が必要である。
