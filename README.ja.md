# macos-ai-backup-optimizer

[English](README.md)

macOSのTime Machineで、AI開発ツールのキャッシュ・ログなどを選択的にバックアップ対象から除外するBashツールです。既存の除外設定を確認し、100件ずつ一括処理します。既知の設定・AIメモリ等の保護対象を適用前後に確認します。

## 利用方法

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
