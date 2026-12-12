# Pullfrog の Dependabot レビュー基準の調整 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pullfrog が、リポジトリの使い方に影響しない Dependabot 更新を承認し、Pullfrog 自身の更新だけを別 PR で人に回すようにする。

**Architecture:** 判定基準は `pullfrog/review-instructions.md` の英文で、`pullfrog/configure.sh` が全リポジトリの `prompts.review` に入れる。グループ分けは各リポジトリの `.github/dependabot.yml` で行い、rewse/actions の分は既存のシェルテストで固定する。github-config スキルの Dependabot 節も同じ例外を記す。

**Tech Stack:** Markdown（Pullfrog の custom instructions）、Dependabot v2 YAML、bash テスト、Pullfrog CLI、chezmoi。

**Spec:** `docs/superpowers/specs/2026-12-12-pullfrog-dependabot-tuning-design.md`

## Global Constraints

- 残すルール: 96 時間の cooldown と update-now の例外、`actions.lock` の `owner_id` / `repo_id` 照合、手で更新する値の更新漏れ、保守者やソース URL の変更、major 更新（(d) の例外を除く）、「When unsure, do not approve」、「承認しない理由はすべて P1 以上」。
- Pullfrog の更新（`pullfrog/pullfrog`、pinned path を含む）は常に承認しない。
- グループ名は `pullfrog`、パターンは `"pullfrog/pullfrog"`。`github-actions` グループは `exclude-patterns: ["pullfrog/pullfrog"]` を持つ。
- 対象リポジトリは 16 個: actions, ansible-playbooks, chezmoi（rewse/dotfiles）, cloudfront-waf, continuum-github, enecoq-data-fetcher, gnucash-import-agent, gnucash-quick-expense, mac-power-monitor-mqtt, outlook-to-icloud-calendar, rewse-blog, security-findings, stock-price-fetcher, textlint-config-rewse, textlint-rule-ja-space-around-phrase, zenn-content。
- push、PR 作成、マージ、`configure.sh` の実行は、それぞれ直前にユーザーの言葉での承認を得る。
- rewse/actions 以外のリポジトリは dependabot.yml だけの 1 コミットを main に直接 push する。

## Review Focus

- `rewse/actions/<subdir>` の compare で、使っていない別のサブディレクトリだけが変わった場合: patch 扱いで承認されるべき。Task 1 の手動確認と Task 5 の live 確認で見る。
- compare API が取得できない、または旧タグが SHA で書かれている場合: major として保留されるべき。Task 1 の文面に明記する。
- github-actions グループに Pullfrog とほかの action が両方あるとき、Dependabot が 2 つの PR に分けること: 次回の Dependabot 実行で確認する（Task 5）。
- 同じ週の 2 つの PR がどちらも `actions.lock` を変え、先にマージした方で後の PR が衝突する: Dependabot のリベースを待つ。Task 5 で記録だけする。
- 検証を緩める変更（例: チェックサム検証の削除）を含む minor 更新: (b) により保留されるべき。Task 1 の文面に例として入れる。

---

### Task 1: review-instructions.md を書き換える

**Files:**
- Modify: `pullfrog/review-instructions.md`

**Interfaces:**
- Consumes: なし
- Produces: `configure.sh` が送る `prompts.review` の本文（Task 5 で反映）

- [ ] **Step 1: 「Approve only patch or minor updates ...」の行を (a) に置き換える**

承認条件を「changelog にこのリポジトリが設定している入力やオプション、呼んでいる API やコマンド、頼っている既定値への変更がない」に改め、使っていない機能、入力、プラットフォームの変更は理由にしないと明記する。

- [ ] **Step 2: 「Do not approve an update that changes APIs ...」の行を (b) と (c) に分けて書き換える**

(b) security 系は、リポジトリが頼る保護が弱くなるときだけ保留とし、例に「署名やチェックサムの検証の削除や緩和」「要求する権限やトークン範囲の拡大」「パッケージのインストールが Safe Chain を通らなくなる変更」を挙げる。(c) ランタイム要件は、`.python-version`、`requires-python`、workflow の Node.js、runner の OS が対象外になるときだけ保留とする。API 変更と supply chain 警告の条件はこの行に残す。

- [ ] **Step 3: major 更新の行の直後に (d) を足す**

`rewse/actions/<subdir>` の更新は、`https://api.github.com/repos/rewse/actions/compare/<old>...<new>` の `files[].filename` にこのリポジトリが使う `<subdir>/` 以下が 1 つもなければ patch として扱う。取得できないとき、または旧版を compare に渡せないときは major として扱う。

- [ ] **Step 4: Pullfrog の更新を常に保留するルールを足す**

`pullfrog/pullfrog`（`pullfrog/pullfrog/pinned` を含む）のバージョンを変える PR は、他のルールの結果にかかわらず承認せず、理由は「Pullfrog 自身の更新は人が見る」で足りるとする。

- [ ] **Step 5: 今週の保留理由に当てはめて読み直す**

`/tmp/pf-week/summarize.sh` の出力の各見出しに新しいルールを当て、次を満たすことを確認する: actions#47 初回（cooldown）と actions#52（uv pin）と continuum-github#14（プロンプト文面）は保留のまま、ansible-playbooks#104（check-jsonschema の検証内容）と rewse-blog#38（uv の認証）は使い方への影響がなければ承認に回る、Pullfrog の更新を含むグループは保留のまま。

- [ ] **Step 6: pre-commit を流す**

Run: `uvx pre-commit run --all-files`
Expected: すべて Passed

- [ ] **Step 7: Commit**

```bash
git add pullfrog/review-instructions.md
git commit -m "feat(pullfrog): hold Dependabot updates only when they affect this repository"
```

### Task 2: rewse/actions の Pullfrog 更新を別グループにする

**Files:**
- Modify: `.github/dependabot.yml:14-16`
- Test: `tests/test_dependabot_coverage.sh`

**Interfaces:**
- Consumes: なし
- Produces: ほかのリポジトリが写す YAML の形（Global Constraints のグループ名とパターン）

- [ ] **Step 1: 失敗するテストを足す**

`tests/test_dependabot_coverage.sh` の末尾 `exit` の前に、github-actions エントリの中から次の 2 行をそれぞれ探すチェックを足す。見つかれば `ok   ...`、なければ `FAIL ...` を出して `failures` を増やす。

```bash
# The github-actions entry has to keep pullfrog/pullfrog in its own group, so
# that the update Pullfrog always holds does not hold the other actions too.
#   want: exclude-patterns: ["pullfrog/pullfrog"]   (under github-actions:)
#   want: pullfrog:  followed by  patterns: ["pullfrog/pullfrog"]
```

- [ ] **Step 2: テストが落ちることを確かめる**

Run: `tests/test_dependabot_coverage.sh`
Expected: `FAIL` が 2 行出て終了コード 1

- [ ] **Step 3: `.github/dependabot.yml` の github-actions グループを spec の YAML に変える**

`pullfrog` グループの上に、Pullfrog の更新は常に人が見るので分けているというコメントを 1〜2 行付ける。

- [ ] **Step 4: テストと pre-commit が通ることを確かめる**

Run: `tests/test_dependabot_coverage.sh && uvx pre-commit run --all-files`
Expected: `FAIL` なし、終了コード 0、pre-commit はすべて Passed

- [ ] **Step 5: Commit**

```bash
git add .github/dependabot.yml tests/test_dependabot_coverage.sh
git commit -m "ci: give pullfrog/pullfrog its own Dependabot group"
```

### Task 3: github-config スキルに例外を書く

**Files:**
- Modify: `~/git/chezmoi` 内の github-config スキルの `SKILL.md`（`chezmoi source-path ~/.kiro/skills/github-config/SKILL.md` で場所を確かめる）

**Interfaces:**
- Consumes: Task 2 の YAML の形
- Produces: なし

- [ ] **Step 1: chezmoi の AGENTS.md を読む**

- [ ] **Step 2: Dependabot 節の「Each entry groups all updates of the ecosystem into one pull request.」の直後に例外を足す**

内容: `github-actions` エントリでは `pullfrog/pullfrog` を `exclude-patterns` で外し、`pullfrog` グループに分ける。Pullfrog のレビューは Pullfrog 自身の更新を常に保留するので、同じ PR に入ったほかの action まで止まるため。

- [ ] **Step 3: chezmoi リポジトリの検証を流す**

Run: chezmoi の AGENTS.md が指定する検証コマンド
Expected: 成功

- [ ] **Step 4: Commit して適用する**

```bash
git -C ~/git/chezmoi add <SKILL.md のパス>
git -C ~/git/chezmoi commit -m "docs(skills): split pullfrog/pullfrog into its own Dependabot group"
chezmoi apply
```

Expected: `~/.kiro/skills/github-config/SKILL.md` に例外が入っている

### Task 4: ほかの 15 リポジトリの dependabot.yml を変える

**Files:**
- Modify: 各リポジトリの `.github/dependabot.yml`（github-actions グループは全リポジトリで 14〜15 行目）

**Interfaces:**
- Consumes: Task 2 の YAML の形とコメント
- Produces: なし

- [ ] **Step 1: 各リポジトリで main を最新にし、作業ツリーがきれいなことを確かめる**

Run: `git -C ~/git/<repo> pull --ff-only && git -C ~/git/<repo> status --porcelain`
Expected: 出力なし

- [ ] **Step 2: 各リポジトリの github-actions グループを Task 2 と同じ形に変える**

- [ ] **Step 3: 各リポジトリで Dependabot 設定の検証を流す**

Run: `cd ~/git/<repo> && uvx pre-commit run check-dependabot --files .github/dependabot.yml`
Expected: Passed（リポジトリのフック ID が違えば `--all-files` で代える）

- [ ] **Step 4: 各リポジトリで commit する**

Run: `git -C ~/git/<repo> commit -am "ci: give pullfrog/pullfrog its own Dependabot group"`。コミット種別はリポジトリの慣習（`ci:` / `build:` / `chore:`）に合わせる。

- [ ] **Step 5: ユーザーの承認後に 15 リポジトリをまとめて push する**

Run: `git -C ~/git/<repo> push origin main`
Expected: 全リポジトリで push 成功

### Task 5: rewse/actions をマージして反映し、確認する

**Files:**
- Move: `docs/superpowers/specs/2026-12-12-pullfrog-dependabot-tuning-design.md` → `docs/superpowers/archive/specs/`
- Move: `docs/superpowers/plans/2026-12-12-pullfrog-dependabot-tuning.md` → `docs/superpowers/archive/plans/`

**Interfaces:**
- Consumes: Task 1、Task 2 のコミット
- Produces: なし

- [ ] **Step 1: リポジトリの検証を流す**

Run: `uvx pre-commit run --all-files && for t in tests/test_*.sh; do "$t" || exit 1; done`
Expected: すべて成功

- [ ] **Step 2: spec と plan を archive に移して commit する**

```bash
git mv docs/superpowers/specs/2026-12-12-pullfrog-dependabot-tuning-design.md docs/superpowers/archive/specs/
git mv docs/superpowers/plans/2026-12-12-pullfrog-dependabot-tuning.md docs/superpowers/archive/plans/
git commit -m "docs: archive the Pullfrog Dependabot tuning spec and plan"
```

- [ ] **Step 3: ユーザーの承認後に push して PR を作る**

PR タイトル: `feat(pullfrog): hold Dependabot updates only when they affect the repository`。本文は issue-pr-format スキルに従う。

- [ ] **Step 4: CI と Pullfrog のレビューを待ち、Pullfrog がマージしなければユーザーに確認して squash マージする**

Run: `gh pr merge <N> --squash --match-head-commit <sha>`

- [ ] **Step 5: ユーザーの承認後に configure.sh を流す**

Run: `git switch main && git pull --ff-only && pullfrog/configure.sh`
Expected: 全リポジトリで `config set prompts.review` が成功

- [ ] **Step 6: open の 4 件に再レビューを頼む**

continuum-github#23、#24、gnucash-quick-expense#19、#20 に `@pullfrog review` とコメントする（ユーザーの承認後）。

- [ ] **Step 7: 結果を確かめる**

Expected: continuum-github#24 と gnucash-quick-expense#19 は Pullfrog の更新を理由に保留が続く。#23 と gnucash-quick-expense#20 は、指摘された変更がリポジトリの使い方に関わらなければ承認される。関わる場合は、その理由が新しいルールのどれに当たるかを報告する。

- [ ] **Step 8: 次回の Dependabot 実行後に、Pullfrog の更新が別 PR に分かれたことを確かめる**

Run: `gh search prs --owner rewse --author app/dependabot --state open --json repository,number,title | cat`
Expected: Pullfrog の更新が `pullfrog` グループの PR に単独で入っている
