# Time Machine Optimizer

[English](README.md)

MacのTime Machineバックアップを最適化します。固定パスの除外を一覧で確認し、存在しなくなったパスを整理できます。開発ツールのキャッシュやログを選んで除外し、既知の設定やAIメモリを保護します。

## Macアプリ（v2 プレビュー）

起動時にビルド成果物、パッケージキャッシュ、アプリキャッシュ、診断ログ、クラウド同期先の既知のパスを確認します。「フォルダを除外」では未登録の候補を優先し、選ぶ際の注意点を表示します。候補は最初は未選択です。

Claude Codeのプロジェクト別メモリ（`~/.claude/projects/*/memory`）は、GUI・シェル版ともに保護チェックと自動除外候補の対象外です。既存のバックアップ設定に従います。

macOS 14以降、Xcode 16以降で `/bin/bash build-app.sh` を実行し、Finderで `.build/Time Machine Optimizer.app` を開きます。ローカルビルドはアドホック署名です。v1.0.0の配布内容はシェル版です。

- 「概要」で件数と警告を確認できます。「計測」は選択中のプロファイルで除外済みの候補が現在使用するディスク容量を集計します。実際のバックアップ削減量は異なります。
- 「フォルダを除外」で `~/Library/CloudStorage` 配下のGoogle Drive、Dropbox、OneDriveなどを自動検出します。ホーム内の任意のフォルダも複数追加できます。「表示分を選択」で検索結果の登録可能な項目をまとめて選べます。サブフォルダも含めて除外するため、同期完了とローカル専用ファイルを事前に確認してください。同期状態は自動判定できません。既知の保護対象やツールの設定ディレクトリ、シンボリックリンクは登録対象外です。
- 「登録済み除外」はTime Machineの固定パス設定（`SkipPaths`）を表示します。「不要な除外」にはプロファイルを問わず、登録済みで現在存在しないパスが表示されます。候補の `Missing` 件数とは集計対象が異なります。
- 初期設定は「検出のみ」です。「設定」で「確認して解除」を選ぶと、不要な登録を選択し、確認画面から解除できます。「自動解除」を有効にすると、次回以降のスキャンで、このアプリの「開発ツール」からホーム内に登録したパスのうち存在しないものを解除します。この設定は再起動後も有効です。同じパスを手動で再登録した場合も対象になることがあります。
- `/Volumes` 配下、シンボリックリンク、アクセスエラーのあるパスは整理対象外です。除外を解除すると、同じ場所に再作成されたデータがバックアップ対象になり得ます。ユーザーファイルの削除は行いません。
- 変更時は管理者認証が必要になる場合があります。途中で停止した場合は再スキャンの結果を確認してください。候補の収集には同梱のシェル版を使用し、`tmutil` で状態を確認します。GUI版による実機での登録・解除とバックアップからの復元は未検証です。

## シェル版の利用方法

macOS標準のBash（3.2以降）と `/usr/bin/tmutil` が必要です。通常ユーザーとして実行してください。適用時には必要に応じて `sudo` を使います。ターミナルのフルディスクアクセスが必要な場合があります。

```bash
# 安全寄りの標準モード（キャッシュ、ログ、既知のpnpm store）
bash timemachine-exclusions.sh preview
bash timemachine-exclusions.sh apply

# 元のv3相当：履歴、状態DB、拡張機能、worktreesも除外
bash timemachine-exclusions.sh preview --full
bash timemachine-exclusions.sh apply --full
```

引数を省略するとプレビューを実行します。`[PENDING]` の各項目を確認し、`Failed`、`Parent warnings`、`Protected warnings` がすべて0の場合に適用してください。途中でエラーが発生した場合は、適用済みの除外が残るため、出力を確認してプレビューを再実行してください。標準モードに戻した場合も既存の除外設定は残ります。

## 対応ツールと注意事項

Claude Code / Claude Desktop、Codex、Cursor、Gemini CLI / Antigravity、Grok、pnpmを対象に、既知の保存先を確認します。

- 標準モードはキャッシュとログ中心です。
- `--full` は会話履歴、作業状態、既知の状態・ログDB、Cursor拡張機能、AI worktreeなどを除外します。未コミット・未追跡の変更、再取得できない拡張機能、保留中のゴールやキュー、ローカル添付ファイルなどは復元できなくなる可能性があります。重要な変更はcommit・pushし、未追跡データや独自拡張機能は別途保存してください。
- MCP、Skills、Rules、Agents、設定、AIメモリなどの既知のパスと重なる候補は除外登録を拒否します。アプリが状態DBや独自の場所に設定を保存している場合もあるため、候補ディレクトリの中身を確認してください。
- `--full` では `$HOME/Development` 配下の `.claude/worktrees` を検索します。別の場所を検索する場合は `WORKTREE_SCAN_ROOT="$HOME/projects"` をコマンドの前に指定します。
- 存在しないパスはスキップします。新しい会話履歴やworktreeが生成されたら再実行が必要です。pnpmの実際の保存先は `pnpm store path` で確認してください。
- ファイルや過去のバックアップは削除しません。Spotlight設定は変更しません。ログにはローカルのパスが出るため、公開前に伏せてください。

## 除外状態の確認・解除

```bash
tmutil isexcluded "$HOME/.codex/config.toml" "$HOME/.codex/worktrees"
sudo tmutil removeexclusion -p "$HOME/.codex/worktrees"
```

適用時は固定パスとして除外を登録します。同じ場所に作成された新しいファイルにも除外が適用されます。固定パスの除外を解除しても、既存のファイル単位の除外や親ディレクトリから引き継いだ除外が残る場合があります。`[Included]` はバックアップ対象であることを示します。実際のバックアップと復元は別途確認してください。

## テスト

```bash
/bin/bash -n timemachine-exclusions.sh
/bin/bash -n tests/smoke.sh
/bin/bash tests/smoke.sh
```

テストは一時ホームと模擬コマンドを使います。元のv3は1台のMacで適用を確認しました。公開版の検証状況は [CHANGELOG.md](CHANGELOG.md) を参照してください。

[MITライセンス](LICENSE) - Copyright (c) 2026 Tks-F.
