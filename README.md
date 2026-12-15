# Time Machine Optimizer

[日本語](README.ja.md)

Review and optimize Time Machine backups on macOS. Inspect fixed exclusions, find paths that have disappeared, and choose which caches and logs to exclude while protecting known settings and AI memory.

## Mac app (v2 preview)

Open an app in Overview to review detected browser, messaging or media caches and sync folders. Removing a fixed exclusion affects only that path's registration. If an inherited or system exclusion still applies, the folder list shows “Excluded by another rule”.

Review Downloads for irreplaceable files before excluding it. The app suggests iCloud Drive, Desktop and Documents when macOS reports them as iCloud items. Consider whether you need backup copies after synchronized deletions or edits.

Startup scans known locations for build products, package and app caches, diagnostic logs and cloud folders. **Exclude folders** prioritizes eligible suggestions, explains tradeoffs, and leaves selections empty.

Both interfaces leave Claude Code project memory (`~/.claude/projects/*/memory`) out of protection checks and automatic exclusion candidates. Its existing backup policy applies.

Build on macOS 14 or later with Xcode 16 or later using `/bin/bash build-app.sh`. Open `.build/Time Machine Optimizer.app` in Finder. The local build is ad hoc signed. The v1.0.0 release contains the CLI.

- Open **Overview** to inspect counts and measure the disk usage of excluded candidates in the selected profile. This estimates current disk usage. Actual backup savings vary.
- **Exclude folders** discovers local provider directories under `~/Library/CloudStorage`, including Google Drive, Dropbox and OneDrive. Add multiple home folders or select all eligible rows in the current filter. Check sync and review local-only data first. Exclusions apply to the entire subtree. The app cannot check sync completion. Known protected paths, tool homes and symlinks are blocked.
- **Fixed exclusions** lists paths from Time Machine’s `SkipPaths` preference. **Cleanup** shows missing entries across that list, including entries outside the current profile. A missing candidate alone does not imply an existing exclusion.
- Cleanup defaults to **Review and remove**. Select missing entries and confirm their removal. **Automatic** persists across launches and removes missing fixed paths recorded through Developer tools under your home on subsequent scans. A manually recreated exclusion at the same path can match that record.
- Unavailable volumes under `/Volumes`, symlinks and access errors are excluded from cleanup. Removing an exclusion may make future data at that location eligible for backup. No user files are deleted.
- Changes may prompt for administrator authorization. After an interruption, review the refreshed list for partial changes. The app uses the bundled Bash inventory, reads effective status with `tmutil`, and verifies fixed-path changes. Real changes and backup restoration have not been tested with the app.

## Command-line requirements

- macOS with `/usr/bin/tmutil` and the system Bash (3.2 or newer).
- Run as your normal user, not with `sudo bash`. Apply mode invokes `sudo` when necessary. Your terminal may need Full Disk Access.
- Review the preview and make an independent backup of irreplaceable data before changing exclusions.

## Usage

```bash
# Conservative profile (caches and logs only, including the known pnpm store)
bash timemachine-exclusions.sh preview
bash timemachine-exclusions.sh apply

# Opt in to the broader exclusions used by the original v3 script
bash timemachine-exclusions.sh preview --full
bash timemachine-exclusions.sh apply --full

# Optional: search a different directory for Claude Code worktrees
WORKTREE_SCAN_ROOT="$HOME/projects" bash timemachine-exclusions.sh preview --full
```

The default mode is `preview`. It leaves Time Machine settings untouched. Review every `[PENDING]` entry and make sure `Failed`, `Parent warnings`, and `Protected warnings` are all zero before applying. A batch failure can leave exclusions in place. Inspect the output and rerun preview. Switching back to the conservative profile leaves existing exclusions in place.

## Scope

| Tool | Conservative | Additional full-profile exclusions |
| --- | --- | --- |
| Claude Code | Selected caches, debug and logs | Conversations, session data, attachments cached by the tool, tasks/todos, selected state/cache files, AI worktrees |
| Codex | Logs and model cache | Sessions, known state/log/history/goal/queue DBs, worktrees |
| Cursor | Selected caches and logs | Chats/transcripts, extensions, workspace and global state, worktrees |
| Gemini / Antigravity | Selected caches and logs | Conversation history, IDE state, known Antigravity worktree path |
| Grok | Logs and crash data | Sessions, traces, version file, worktrees |
| Desktop apps | Selected Electron caches and logs | Session Storage and selected IDE state |
| pnpm / macOS | Known pnpm store path and Library/Caches | None |

The script checks known configuration paths, MCP settings, skills, rules, agents, memory and artifact directories. Candidates overlapping these paths are rejected. Applications may store settings in state databases or use custom paths, so review the contents of directories listed for exclusion. In full mode, commit and push important worktree changes, and separately save untracked files and any irreplaceable conversations, attachments or local extensions.

Claude-managed worktree discovery defaults to `$HOME/Development` in full mode and prunes common dependency and cache directories. It looks for `.claude/worktrees` directories. Missing paths are skipped. Rerun preview when new sessions, SQLite sidecars or worktrees appear. Use `pnpm store path` to check your actual store location.

## Verification and recovery

```bash
bash timemachine-exclusions.sh preview --full
# Inspect specific paths:
tmutil isexcluded "$HOME/.codex/config.toml" "$HOME/.codex/worktrees"
# Remove a fixed-path exclusion you no longer want (example):
sudo tmutil removeexclusion -p "$HOME/.codex/worktrees"
```

Apply registers fixed-path exclusions, which remain in effect for new items at the same path. A pre-existing sticky or inherited exclusion may remain after removing a fixed-path exclusion. Check with `tmutil isexcluded` and see `man tmutil` for details. The script leaves existing exclusions, user files, and backups in place. `[Included]` means a path is eligible for backup. Confirm a successful backup and test restore separately. Redact local paths before sharing output.

## Development

```bash
/bin/bash -n timemachine-exclusions.sh
/bin/bash -n tests/smoke.sh
/bin/bash tests/smoke.sh
```

Smoke tests use a temporary home and mock `tmutil` and `sudo`. The original v3 script was applied on one Mac. For the public version, see the validation status in [CHANGELOG.md](CHANGELOG.md).

## License

[MIT](LICENSE) - Copyright (c) 2026 Tks-F.
