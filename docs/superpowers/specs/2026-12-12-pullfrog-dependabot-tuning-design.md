# Pullfrog の Dependabot レビュー基準の調整

## 目的

Pullfrog は Dependabot PR を承認すれば自動マージし、承認しなければ CHANGES_REQUESTED を付けて人の判断を待つ。2026-12-05 から 12-12 に作られた Dependabot PR のうち Pullfrog がレビューした 26 件では、承認が 2 件、CHANGES_REQUESTED が 24 件だった。保留の大半は、このリポジトリが使っていない機能の変更、実質的に中身の変わらない rewse/actions の major 更新、または同じグループに入った Pullfrog 自身の更新を理由にしていた。人が見る意味があったのは 4〜5 件ほどで、残りは毎回人が手でマージしている。

人が見るべき更新だけを保留し、それ以外は自動マージに回す。

## ゴール

- 変更点がリポジトリの使い方に影響しない patch / minor 更新を Pullfrog が承認する。
- rewse/actions の major 更新のうち、使っているサブディレクトリが変わっていないものを承認する。
- Pullfrog 自身の更新は人が見る。ただしほかの action の更新を巻き添えにしない。

## 非ゴール

- 9 リポジトリに残る root path（`pullfrog/pullfrog@...`）から pinned path（`pullfrog/pullfrog/pinned@...`）への移行。別の作業にする。
- dependabot-review（private リポジトリ用）の判定基準。
- cooldown（96 時間）、`actions.lock` の照合、手で更新する値の更新漏れ、保守者やソース URL の変更、プロンプトの文面の変更による保留。どれも現状どおり残す。

## アンチゴール

- 検証やチェックサム、権限、Safe Chain の経路を弱める更新を、使い方に影響しないという理由で承認してしまうこと。

## アプローチ

検討した案:

1. `pullfrog/review-instructions.md` の承認条件を、changelog に変更があるかではなく、このリポジトリへの影響で判断する書き方に改める。Pullfrog の更新は Dependabot の別グループに分け、明示のルールで保留する。採用した。
2. Pullfrog の更新も他と同じ基準で判断する。pinned path のリポジトリでは更新で実行される agent が変わり、承認の条件そのものを変えるリリースもあるため、採らない。
3. rewse/actions を action ごとにタグ付けし、変わっていない action に major 更新が出ないようにする。タグ運用、リリースワークフロー、全呼び出し元の参照を変えることになり、変更の大きさに見合わないため採らない。

## 設計

### review-instructions.md

次のルールを書き換える。

- (a) 「changelog に documented behavior の変更があれば承認しない」をやめる。承認しないのは、このリポジトリが設定している入力やオプション、呼んでいる API やコマンド、頼っている既定値に変更が及ぶときだけにする。リポジトリが使っていない機能、入力、プラットフォームの変更は、承認しない理由にしない。
- (b) security 系の変更で承認しないのは、このリポジトリが頼っている保護が弱くなるときだけにする。例としては、署名やチェックサムの検証をやめる、または緩める変更、要求する権限やトークンの範囲を広げる変更、パッケージのインストールが Safe Chain を通らなくなる変更がある。保護を強める変更や保護と無関係な変更は理由にしない。
- (c) ランタイム要件や `engines` の変更で承認しないのは、このリポジトリが使っている版（`.python-version`、`requires-python`、workflow の Node.js、runner の OS）が対象から外れるときだけにする。
- (d) `rewse/actions/<subdir>` の major 更新は、`https://api.github.com/repos/rewse/actions/compare/<old>...<new>` の `files` に、このリポジトリが使う `<subdir>/` 以下のファイルが 1 つもなければ patch 更新として扱う。compare を取得できなければ従来どおり major として扱う。
- Pullfrog の更新（`pullfrog/pullfrog` とその pinned path）は、他のルールの結果にかかわらず承認しない。理由は「Pullfrog 自身の更新は人が見る」で足りる。

「When unsure, do not approve」と「承認しない理由はすべて P1 以上にする」は残す。

### dependabot.yml

16 リポジトリすべての `github-actions` エントリで、`pullfrog/pullfrog` を `github-actions` グループから外し、`pullfrog` グループに入れる。

```yaml
    groups:
      github-actions:
        patterns: ["*"]
        exclude-patterns: ["pullfrog/pullfrog"]
      pullfrog:
        patterns: ["pullfrog/pullfrog"]
```

Pullfrog がレビューしない private の 2 リポジトリ（security-findings、stock-price-fetcher）にも入れて、設定をそろえる。2 つの PR がどちらも `actions.lock` を変えるので、片方をマージするともう片方が衝突する。その場合は Dependabot がリベースする。

### github-config スキル

`~/git/chezmoi` にある github-config スキルの Dependabot 節の「ecosystem ごとに 1 グループ」に、`pullfrog/pullfrog` を別グループにする例外と理由を書き足す。

### 反映と確認

マージ後に `pullfrog/configure.sh` を流して、全リポジトリの `prompts.review` を更新する。open のまま残っている continuum-github#23、#24、gnucash-quick-expense#19、#20 で `@pullfrog review` を頼み、判定の変化を見る。#24 と gnucash-quick-expense#19 には Pullfrog の更新が入っているので、保留が続くのが正しい。

## 実装する人に任せること

- review-instructions.md の英文の言い回しと、ルールの並び順。
- 各リポジトリの dependabot.yml にあるコメントの書き方。
- rewse/actions 以外のリポジトリで、dependabot.yml を変えるコミットのメッセージ。
