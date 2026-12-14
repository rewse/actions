# Pullfrog ラッパーアクション 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pullfrog の版を `rewse/actions/pullfrog` の 1 か所に集め、`rewse/actions` で狭い基準の審査と自動タグを通して 16 リポジトリに配る。

**Architecture:** composite action `pullfrog/action.yml` が `pullfrog/pullfrog/pinned@<SHA>` を固定する。レビュー指示は Pullfrog の更新を承認条件の緩和だけで保留する。`.github/scripts/next-auto-tag.sh` は TruffleHog に加えて Pullfrog の固定の移動も検証し、`auto-tag.yml` がパッチタグを付ける。呼び出し側は `rewse/actions/pullfrog@vX.Y.Z` を使う。

**Tech Stack:** GitHub Actions（composite）、Dependabot、bash、jq、curl、GitHub REST API、Pullfrog CLI

**Spec:** `docs/superpowers/specs/2026-12-14-pullfrog-wrapper-action-design.md`

## Global Constraints

- composite の中の `uses:` は full SHA と `# vX.Y.Z` で固定する（`  # ` の前に空白 2 つ）。
- ラッパーが最初に固定するのは `pullfrog/pullfrog` v0.1.168 の `fc2bd4f6df921d1f77adb150f73cdba1caa85b30`。
- 96 時間は `pullfrog/pullfrog` の GitHub Release の `published_at` から数える。
- GitHub API に届かないとき、ゲートはタグを付けない（fail closed）。
- 自動タグの承認条件: PR の head コミットに `pullfrog[bot]` の `APPROVED`、または `merged_by` が `rewse`。
- 呼び出し側 16 リポジトリ: `pullfrog/configure.sh` の `public` と `private`（`actions` を含む）。
- リリース: このブランチのマージ後に手動で `v2.3.0`、パイロット後に手動で `v2.3.1`。タグの push とリポジトリへの push は利用者が実行するか、利用者の明示の指示を受けてから行う。
- 検証コマンド（`rewse/actions`）: `uvx pre-commit run --all-files` と `for t in tests/test_*.sh; do "$t" || exit 1; done`。新しいテストは `.github/workflows/test.yml` に独立した `run:` ステップとして足す。
- 計画ファイルと spec は、実装をマージするコミットで `docs/superpowers/archive/` に移す。

## Review Focus

- `pullfrog/pullfrog` のタグが注釈付きタグのとき、ゲートは `git/tags/<sha>` をたどってコミットを得る。Task 3 の `follows_annotated_tag` が固定する。
- `commits/<sha>/pulls` が、マージされていない PR や別のマージコミットの PR を返すとき、ゲートはそれを採らない。Task 3 の `blocks_unmerged_pull_request` が固定する。
- 承認が古い head コミットに付いていて、そのあとに push されたとき、ゲートはその承認を数えない。Task 3 の `blocks_stale_approval` が固定する。
- 前回のタグから `pullfrog/action.yml` を変えたコミットが 2 つ以上あるとき、ゲートはどれか 1 つでも承認がなければ止める。Task 3 の `checks_every_pullfrog_commit` が固定する。
- 注釈の版と SHA が食い違うとき（`@<v0.1.170 の SHA>  # v0.1.172`）、ゲートは注釈の版のタグを引いて照合し、止める。Task 3 の `blocks_sha_mismatch` が固定する。

---

### Task 1: ラッパーアクションと Dependabot の対象

**Files:**
- Create: `pullfrog/action.yml`
- Create: `tests/test_pullfrog_action.sh`
- Modify: `.github/dependabot.yml`（`directories` に `/pullfrog`、`pullfrog` グループのコメント）
- Modify: `tests/test_dependabot_coverage.sh`（冒頭とグループ検査のコメント）
- Modify: `.github/workflows/test.yml`（新しいテストのステップ）
- Modify: `README.md`（`## pullfrog` 節）

**Interfaces:**
- Produces: `pullfrog/action.yml` の固定行 `      uses: pullfrog/pullfrog/pinned@<40-hex>  # vX.Y.Z`（行頭の空白 6 つ）。Task 3 のゲートはこの形を正規表現 `^      uses: pullfrog/pullfrog/pinned@([0-9a-f]{40})  # v([0-9]+\.[0-9]+\.[0-9]+)$` で読む。

- [ ] **Step 1: 失敗するテストを書く**

`tests/test_pullfrog_action.sh` を、既存テストの `check`/`failures` の形で作る。検査は次の 3 つ。
- `pins_pinned_by_sha`: `pullfrog/action.yml` で上の正規表現に合う行がちょうど 1 行ある。
- `uses_composite`: `using: composite` の行がある。
- `forwards_prompt`: `prompt: ${{ inputs.prompt }}` の行がある。

- [ ] **Step 2: 失敗を確かめる**

Run: `tests/test_pullfrog_action.sh; tests/test_dependabot_coverage.sh`
Expected: 前者は 3 つとも FAIL。後者は、ファイルを作るまでは今のまま ok。

- [ ] **Step 3: `pullfrog/action.yml` を作る**

spec の「ラッパーアクション」の YAML のとおりにする。SHA は `fc2bd4f6df921d1f77adb150f73cdba1caa85b30`、注釈は `# v0.1.168`。ステップの直前のコメントには次の 2 点を書く。
- 版は `rewse/actions` が審査し、自動タグで配る。
- 秘密やモデルの値は呼び出し側のステップの `env` から受け取る。

- [ ] **Step 4: coverage テストが新しいディレクトリを要求することを確かめる**

Run: `tests/test_dependabot_coverage.sh`
Expected: `FAIL github-actions directories lack /pullfrog`

- [ ] **Step 5: Dependabot、テストのコメント、test.yml、README を直す**

- `.github/dependabot.yml`: `directories` を `["/", "/dependabot-review", "/pullfrog", "/setup-safe-chain", "/trufflehog"]` にする。`pullfrog` グループのコメントは、次の内容に書き直す。
  - Pullfrog の更新は承認条件を緩めるときに保留されるので、他の action を巻き込まないように別の PR にする。
  - pinned パスとワイルドカードの説明は残す。
- `tests/test_dependabot_coverage.sh` のコメントも同じ理由に直す。
- `test.yml` に `tests/test_pullfrog_action.sh` のステップを足す。
- README の `## pullfrog` 節: 「`pullfrog/` is not an action」をやめる。次の 3 つを書く。
  - `uses: rewse/actions/pullfrog@vX.Y.Z` と `with: prompt` と `env` の例
  - 版は Dependabot が `rewse/actions` で上げ、自動タグで配られること
  - 保留された版を採用しないときは、緩める変更を打ち消すルールをレビュー指示か `configure.sh` に足してから採用し、`ignore` は使わないこと

- [ ] **Step 6: テストが通ることを確かめる**

Run: `tests/test_pullfrog_action.sh && tests/test_dependabot_coverage.sh && tests/test_action_paths.sh`
Expected: すべて ok、exit 0

- [ ] **Step 7: Commit**

```bash
git add pullfrog/action.yml tests/test_pullfrog_action.sh tests/test_dependabot_coverage.sh .github/dependabot.yml .github/workflows/test.yml README.md
git commit -m "feat(pullfrog): add a wrapper action that pins the Pullfrog release"
```

### Task 2: レビュー指示

**Files:**
- Modify: `pullfrog/review-instructions.md`（「Never approve an update of `pullfrog/pullfrog`」の行）
- Modify: `tests/test_pullfrog_review_instructions.sh`

- [ ] **Step 1: テストを書き換える**

`never approves Pullfrog's own updates` の検査を消し、次の 2 つを足す。
- `holds a Pullfrog update that loosens approval`: `"Do not approve an update of \`pullfrog/pullfrog\` that loosens when Pullfrog approves or merges"`
- `trusts a Pullfrog pin judged in rewse/actions`: `"was judged in \`rewse/actions\`"`

さらに、その行が消えたことを確かめる否定の検査 `no longer refuses every Pullfrog update` を足す（`Never approve an update of \`pullfrog/pullfrog\`` が見つかったら FAIL）。

- [ ] **Step 2: 失敗を確かめる**

Run: `tests/test_pullfrog_review_instructions.sh`
Expected: 新しい 2 つと否定の検査が FAIL

- [ ] **Step 3: レビュー指示を書き換える**

「Never approve ...」の 1 行を、次の 2 行に置き換える（この文言のまま）。

```markdown
- Review an update of `pullfrog/pullfrog`, including its `pinned` path, by the same rules as any other action. Do not approve an update of `pullfrog/pullfrog` that loosens when Pullfrog approves or merges, such as approving with blocking findings left, moving findings from blocking to non-blocking, narrowing what P0 or P1 covers, or adding a way to merge without a review. Name the release and the change. A change to a feature or check this repository does not use is not a reason, such as the conclusion of the `pullfrog` check when the ruleset does not require it. Judge changes to Pullfrog's built-in prompts by this rule alone, not by the rule on prompt text below.
- An update of `rewse/actions` whose only change under `pullfrog/` moves the `pullfrog/pullfrog/pinned` pin in `pullfrog/action.yml` was judged in `rewse/actions` and passed its auto-tag gate, so do not withhold approval for the content of that Pullfrog release. The `actions.lock` identity checks still apply to the nested `pullfrog/pullfrog@<SHA>` entry.
```

- [ ] **Step 4: テストが通ることを確かめる**

Run: `tests/test_pullfrog_review_instructions.sh`
Expected: すべて ok、exit 0

- [ ] **Step 5: Commit**

```bash
git add pullfrog/review-instructions.md tests/test_pullfrog_review_instructions.sh
git commit -m "feat(pullfrog): hold Pullfrog updates only when they loosen approval"
```

### Task 3: 自動タグのゲート

**Files:**
- Modify: `.github/scripts/next-auto-tag.sh`
- Modify: `tests/test_next_auto_tag.sh`

**Interfaces:**
- Consumes: Task 1 の固定行の正規表現
- Produces: `next-auto-tag.sh [rev]`。タグを付けるときは次のパッチタグを標準出力に出して exit 0、付けないときは理由を出して exit 1（今と同じ）。

- [ ] **Step 1: テストの土台を広げる**

`tests/test_next_auto_tag.sh` を次のように直す。
- `new_repo` の最初のコミット（`v1.1.5`）に `pullfrog/action.yml` も入れる。中身は固定行 1 行を含む短い composite で、版は `0.1.100`。
- `commit_as` が `pullfrog/action.yml` を受けたら、固定行だけを次の版（`0.1.<100+連番>`）にする。`$pf_line` が設定されていればその行に、`$pf_extra` が設定されていればその行も足す。
- ヘルパー `sha_of <version>`（`printf '%040d' "${1//./}"`）を足す。
- 偽の curl に次の応答を足す。どれも `--fail` を要求し、`FAKE_CURL_FAIL` の値で失敗させる。
  - `https://api.github.com/repos/pullfrog/pullfrog/git/ref/tags/v<ver>` → `{"object":{"type":"commit","sha":<sha_of ver>}}`。`FAKE_TAG_TYPE=annotated` のときは、`sha_of` の先頭の `0` を `a` に替えた値を `{"object":{"type":"tag","sha":...}}` で返す（`sha_of` は常に `0` で始まる）。
  - `.../pullfrog/pullfrog/git/tags/a<rest>` → `{"object":{"type":"commit","sha":"0<rest>"}}`。
  - `.../pullfrog/pullfrog/releases/tags/v<ver>` → TruffleHog と同じく `FAKE_PUBLISHED_AT`。
  - `.../repos/rewse/actions/commits/<sha>/pulls` → `[{"number":7,"merged_at":"2026-11-12T00:00:00Z","merge_commit_sha":<URL の sha>}]`。`FAKE_PR=none` のときは `[]`、`FAKE_PR=unmerged` のときは `merged_at: null`。
  - `.../repos/rewse/actions/pulls/7` → `{"head":{"sha":"h7"},"merged_by":{"login":<FAKE_MERGED_BY、既定は "dependabot[bot]">}}`
  - `.../repos/rewse/actions/pulls/7/reviews?per_page=100` → `FAKE_REVIEW` に応じた配列を返す。
    - 既定は `approved`: `[{"user":{"login":"pullfrog[bot]"},"state":"APPROVED","commit_id":"h7"}]`
    - `stale`: `commit_id` が `"h6"`
    - `other`: `login` が `"someone"`
    - `changes`: `state` が `"CHANGES_REQUESTED"`

- [ ] **Step 2: 失敗するテストを書く**

`expect` の形で次のテストを足し、既存の `blocks_without_dockerfile` の期待値を新しいメッセージに替える（`<n>` は直前の bot_commit の版、`<short>` は該当コミットの短縮 SHA）。

| テスト | 状況 | 期待 |
|---|---|---|
| `tags_pullfrog_only` | bot が `pullfrog/action.yml` だけを変える | `tag v1.1.6` |
| `tags_pullfrog_merged_by_owner` | `FAKE_REVIEW=changes FAKE_MERGED_BY=rewse` | `tag v1.1.6` |
| `tags_trufflehog_and_pullfrog` | 両方を別コミットで変える | `tag v1.1.6` |
| `blocks_without_dockerfile` | bot が workflow だけを変える | `Neither trufflehog/Dockerfile nor pullfrog/action.yml changed since v1.1.5` |
| `blocks_other_pullfrog_file` | `pullfrog/action.yml` と `pullfrog/configure.sh` | `Changed outside the allowed paths since v1.1.5: pullfrog/configure.sh` |
| `blocks_extra_pullfrog_line` | `$pf_extra` で行を足す | `pullfrog/action.yml changed outside the pullfrog/pullfrog/pinned pin since v1.1.5` |
| `blocks_unpinned_pullfrog` | `$pf_line` を `uses: pullfrog/pullfrog/pinned@v0.1.170` にする | `pullfrog/action.yml does not pin pullfrog/pullfrog/pinned by commit SHA` |
| `blocks_pullfrog_downgrade` | 版を `0.1.99` にする | `Pullfrog 0.1.99 in pullfrog/action.yml is not newer than 0.1.100 in v1.1.5` |
| `blocks_sha_mismatch` | 注釈 `0.1.172`、SHA は `sha_of 0.1.170` | `pullfrog/pullfrog v0.1.172 is <sha_of 0.1.172>, but pullfrog/action.yml pins <sha_of 0.1.170>` |
| `follows_annotated_tag` | `FAKE_TAG_TYPE=annotated` | `tag v1.1.6` |
| `blocks_tag_lookup_error` | `FAKE_CURL_FAIL=ref` | `Could not get the commit of pullfrog/pullfrog v<n> from GitHub` |
| `blocks_recent_pullfrog` | `FAKE_PUBLISHED_AT=2026-11-09T00:00:01Z` | `Pullfrog <n> was published at 2026-11-09T00:00:01Z, less than 96 hours ago` |
| `blocks_pullfrog_release_error` | `FAKE_CURL_FAIL=pullfrog-release` | `Could not get the publication time of Pullfrog <n> from GitHub` |
| `blocks_no_pull_request` | `FAKE_PR=none` | `<short> did not come from a merged pull request` |
| `blocks_unmerged_pull_request` | `FAKE_PR=unmerged` | `<short> did not come from a merged pull request` |
| `blocks_pull_request_error` | `FAKE_CURL_FAIL=pulls` | `Could not get the pull request of <short> from GitHub` |
| `blocks_stale_approval` | `FAKE_REVIEW=stale` | `Pull request #7 was neither approved by pullfrog[bot] at its head nor merged by rewse` |
| `blocks_other_reviewer` | `FAKE_REVIEW=other` | 同上 |
| `blocks_changes_requested` | `FAKE_REVIEW=changes` | 同上 |
| `checks_every_pullfrog_commit` | `pullfrog/action.yml` の bot コミット 2 つ。偽の curl が 1 つ目の SHA にだけ `FAKE_PR=none` を返す（`FAKE_PR_NONE_FOR=<sha>`） | `<1 つ目の short> did not come from a merged pull request` |

- [ ] **Step 3: 失敗を確かめる**

Run: `tests/test_next_auto_tag.sh`
Expected: 新しいテストが FAIL し、既存の TruffleHog のテストは `blocks_without_dockerfile` 以外 ok

- [ ] **Step 4: ゲートを広げる**

`.github/scripts/next-auto-tag.sh` を次のように直す。
- 冒頭のコメントと `allowed` のコメントを、Pullfrog の固定の移動も扱う内容にする。
- `allowed` に `pullfrog/action.yml` を足す。
- 前回のタグからの変更に `trufflehog/Dockerfile` と `pullfrog/action.yml` のどちらも無ければ、上の `Neither ...` で止める。
- 許可パスと author の検査は、両方に共通で今のまま行う。
- TruffleHog の検査は、`trufflehog/Dockerfile` が変わったときだけ今の順序で行う。
- Pullfrog の検査は、`pullfrog/action.yml` が変わったときに次の順序で行い、各段階の失敗は上の表のメッセージで止める。
  1. rev とタグの両方で、固定行がちょうど 1 行あること（タグ側のメッセージは `pullfrog/action.yml in <tag> does not pin pullfrog/pullfrog/pinned by commit SHA`）。
  2. 両方のファイルから固定行を同じ置換文字列に替えて、残りが一致すること。
  3. 版が新しいこと（既存の `newer` を使う）。
  4. `pullfrog_commit <version>` がタグのコミットを返すこと。注釈付きタグは `git/tags` を 1 回たどり、それでもコミットでなければ失敗にする。SHA と一致すること。
  5. 既存の `release_published` を、リポジトリを引数で受ける形にして使う。96 時間たっていること。
  6. `git log --format=%H <tag>..<rev> -- pullfrog/action.yml` の各コミットについて、`approved_pull <sha>` が成功すること。`approved_pull` は次の手順で確かめる。
     - `commits/<sha>/pulls` から、`merged_at` が null でなく `merge_commit_sha` がその SHA に一致する PR を選ぶ。
     - `pulls/<n>` の `head.sha` と `merged_by.login` を読む。
     - `pulls/<n>/reviews?per_page=100` に、`user.login == "pullfrog[bot]"`、`state == "APPROVED"`、`commit_id == head.sha` のレビューがあるか、`merged_by.login == "rewse"` であることを確かめる。
- curl は今の `release_published` と同じく `--fail --silent --show-error --max-time 30` と `Accept: application/vnd.github+json` を付け、認証はしない（公開リポジトリで、日次の実行は匿名の上限に収まる）。

- [ ] **Step 5: テストが通ることを確かめる**

Run: `tests/test_next_auto_tag.sh`
Expected: すべて ok、exit 0

- [ ] **Step 6: Commit**

```bash
git add .github/scripts/next-auto-tag.sh tests/test_next_auto_tag.sh
git commit -m "feat: auto-tag Pullfrog pin updates that a review approved"
```

### Task 4: 自動タグのワークフローと AGENTS.md

**Files:**
- Rename: `.github/workflows/trufflehog-auto-tag.yml` → `.github/workflows/auto-tag.yml`
- Rename: `tests/test_trufflehog_auto_tag.sh` → `tests/test_auto_tag.sh`
- Modify: `.github/workflows/test.yml`（テストのステップ名とパス）
- Modify: `AGENTS.md`（Releases 節）
- Modify: `.github/workflows/actions.lock`（`gh actions-lock` が workflow 名を書き換える場合）

- [ ] **Step 1: テストの参照先を新しい名前にする**

`git mv` で両方を改名し、`tests/test_auto_tag.sh` の `workflow=` と冒頭のコメントを `auto-tag.yml` に直す。

- [ ] **Step 2: 失敗を確かめる**

Run: `tests/test_auto_tag.sh`
Expected: ワークフローの改名前なら FAIL、改名後なら ok。ステップの中身は変えないので、ここでは改名の取りこぼしだけを確かめる。

- [ ] **Step 3: ワークフローを直す**

`auto-tag.yml` を次のように直す。
- `name: Auto Tag`
- `on.push.paths` を `[pullfrog/action.yml, trufflehog/Dockerfile]`
- `concurrency.group: auto-tag`
- schedule のコメントに、Pullfrog のリリースも同じく 96 時間待つことを足す

`environment: auto-tag` と App のステップは変えない。`gh actions-lock` を実行し、`gh actions-lock --verify` が通ることを確かめる。

- [ ] **Step 4: AGENTS.md の Releases 節を書き換える**

`trufflehog-auto-tag.yml` の段落を `auto-tag.yml` の段落に替え、Pullfrog の条件を足す。
- 許可パスの一覧に `pullfrog/action.yml` を足す。
- Pullfrog の固定の移動は 1 行だけであることを書く。
- タグが指すコミットと SHA が一致することを書く。
- GitHub Release の公開から 96 時間たっていることを書く。
- 承認条件（`pullfrog[bot]` の head への `APPROVED`、または `rewse` のマージ）を書く。
- 「呼び出し側が実行しないファイルだけを許可パスにする」の例外として、`pullfrog/action.yml` を許す理由を書く。理由は、author の偽装に対して、固定する中身をタグとレビューの承認で確かめていること。
- TruffleHog の記述と、`.github/scripts/` を許可パスに入れない理由は残す。

- [ ] **Step 5: 全体の検証**

Run: `uvx pre-commit run --all-files && for t in tests/test_*.sh; do "$t" || exit 1; done`
Expected: どれも成功

- [ ] **Step 6: Commit**

```bash
git add -A .github/workflows tests/test_auto_tag.sh AGENTS.md
git commit -m "ci: run one auto-tag workflow for TruffleHog and Pullfrog updates"
```

### Task 5: PR、リリース v2.3.0、configure.sh

**Files:**
- Move: spec と計画を `docs/superpowers/archive/specs/` と `docs/superpowers/archive/plans/` へ

- [ ] **Step 1: spec と計画を archive に移してコミットする**

```bash
git mv docs/superpowers/specs/2026-12-14-pullfrog-wrapper-action-design.md docs/superpowers/archive/specs/
git mv docs/superpowers/plans/2026-12-14-pullfrog-wrapper-action.md docs/superpowers/archive/plans/
git commit -m "docs: archive the Pullfrog wrapper spec and plan"
```

- [ ] **Step 2: 利用者の確認を得て push し、PR を作る**

push と `gh pr create` は別のコマンドで実行する。PR のタイトルは `feat(pullfrog): pin Pullfrog in a wrapper action and auto-tag its updates` とする。
Expected: CI の `pre-commit` と Test が通る。

- [ ] **Step 3: マージ後に v2.3.0 を付ける**

利用者が実行する。`git fetch && git tag v2.3.0 origin/main && git push origin v2.3.0` を渡す。
Expected: `release.yml` が GitHub Release `v2.3.0` を作る。

- [ ] **Step 4: configure.sh で全リポジトリにレビュー指示を反映する**

Run（利用者の指示を受けてから）: `pullfrog/configure.sh`
Expected: exit 0

### Task 6: パイロットと v2.3.1

**Files:**
- Modify: `.github/workflows/pullfrog.yml`（`rewse/actions`）
- Modify: `.github/workflows/actions.lock`

- [ ] **Step 1: `rewse/actions` の `pullfrog.yml` を切り替える**

`Run agent` ステップの `uses:` を `rewse/actions/pullfrog@v2.3.0` にし、コメントを spec の「呼び出し側」の内容に直す。`with` と `env` は変えない。`gh actions-lock` と `gh actions-lock --verify` を実行し、pre-commit を通して 1 コミットにする。

- [ ] **Step 2: 利用者の確認を得て main に push し、Pullfrog に 1 回レビューさせる**

開いている PR に `@pullfrog review` とコメントする。開いた PR がなければ、利用者に聞いてから小さな PR を作る。

- [ ] **Step 3: run のログを確かめる**

Run: `gh run view <run-id> -R rewse/actions --log | cat`
Expected: 次のすべてが見える。
- `Download action repository 'pullfrog/pullfrog@fc2bd4f6...'`
- `pullfrog` 0.1.168 のインストール
- `model: global.openai.gpt-6.2-sol`
- post ステップの実行
- run の成功

`env` が届かず Bedrock の認証に失敗したら、`pullfrog/action.yml` に入力を足して `env` に写す修正をこのブランチの外で行う。その場合は v2.3.1 の前に PR を 1 つ挟む。

- [ ] **Step 4: v2.3.1 を付ける**

利用者が実行する。`git fetch && git tag v2.3.1 origin/main && git push origin v2.3.1`

### Task 7: 残りの 15 リポジトリ

**Files（各リポジトリ）:**
- Modify: `.github/workflows/pullfrog.yml`
- Modify: `.github/dependabot.yml`
- Modify: `.github/workflows/actions.lock`

対象: ansible-playbooks、cloudfront-waf、continuum-github、dotfiles（`~/git/chezmoi`）、enecoq-data-fetcher、gnucash-import-agent、gnucash-quick-expense、mac-power-monitor-mqtt、outlook-to-icloud-calendar、rewse-blog、security-findings、stock-price-fetcher、textlint-config-rewse、textlint-rule-ja-space-around-phrase、zenn-content

- [ ] **Step 1: 各リポジトリを書き換える**

次の 3 つを書き換える。
- `pullfrog.yml`: `Run agent` の `uses:` を `rewse/actions/pullfrog@v2.3.1` にし、コメントは Task 6 と同じにする。
- `dependabot.yml`: `pullfrog` グループと、そのコメントと `exclude-patterns` を消す。
- `actions.lock`: `gh actions-lock` で作り直す。

`~/git/chezmoi` は `~/.local/share/chezmoi` を指すシンボリックリンクなので、編集する前に、その実パスを編集してよいか利用者に許可を取る。

- [ ] **Step 2: 各リポジトリを検証する**

Run: `gh actions-lock --verify` と、そのリポジトリの `AGENTS.md` が push 前に求めるコマンド
Expected: どれも成功

- [ ] **Step 3: 各リポジトリで 1 コミットにする**

`build(deps): run Pullfrog through rewse/actions/pullfrog` で 1 コミットにする。push は利用者の確認を得てから、既定ブランチへ直接行う。

- [ ] **Step 4: 開いたままの Pullfrog の Dependabot PR を閉じる**

Run: `gh pr list -R rewse/<repo> --search 'pullfrog in:title author:app/dependabot' --state open --json number | cat`
見つかった PR は `gh pr close <n> -R rewse/<repo> --comment "Pullfrog now runs through rewse/actions/pullfrog."` で閉じる。

- [ ] **Step 5: github-config スキルを直す**

`~/.local/share/chezmoi/dot_agents/skills/github-config/SKILL.md` を次のように直す。
- Dependabot の節にある `pullfrog` グループの例外を消す。
- `pullfrog.yml` の箇条では、エージェントを `rewse/actions/pullfrog` で動かすと書く。理由は、版を `rewse/actions` が固定し、審査し、自動タグで配るから。

`chezmoi apply` は不要（スキルの配布は利用者の通常の手順に任せる）。

### Task 8: 次の Dependabot での確認

- [ ] **Step 1: `rewse/actions` に Pullfrog の Dependabot PR が立つことを確かめる**

Run: `gh pr list -R rewse/actions --search 'pullfrog author:app/dependabot' --json number,title,reviewDecision | cat`
Expected: `pullfrog/action.yml` だけを変える PR があり、Pullfrog が狭い基準で判定している。

- [ ] **Step 2: マージ後に自動タグが付くことを確かめる**

Run: `gh run list -R rewse/actions --workflow auto-tag.yml --limit 3 | cat` と `git ls-remote --tags origin | tail -3`
Expected: 承認されて 96 時間たった版なら、新しいパッチタグが付く。付かないときは、run の Summary に `Not tagged: <理由>` が出ている。
