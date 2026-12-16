# TimeMachineSift

[日本語](README.ja.md)

Review and optimize Time Machine backups on macOS. Inspect fixed exclusions, find paths that have disappeared, and choose which caches and logs to exclude while protecting known settings and AI memory.

## Mac app (v2.0.0-rc.1, build 7)

**Apple Silicon only, macOS 27.2.1 or later.** Download the ZIP from the [prerelease](https://github.com/tks-f/macos-time-machine-optimizer/releases/tag/v2.0.0-rc.1), verify it against SHA256SUMS, unzip and move the app to Applications. Before updating, unregister the old helper in Settings and quit the old app. Register the new helper after installation. NAS backup and restore have not been verified with build 7.

Local preview builds are read-only. Changing exclusions requires a notarized Developer ID Application build. See [signing and verification](docs/helper.md).

- Register the helper under Settings → Privileged helper. Approve it in Login Items if requested. The app never collects administrator passwords. Full Disk Access is separate from service approval.
- The helper only changes fixed exclusions for the active console user within a home under /Users. Unregister it in Settings before updating or removing the app.
- In Full, Developer tools → Consolidate Claude Code exclusions verifies the parent registration and effective coverage before removing the listed child entries in batches of up to 100. Review the rescan after any interruption.

Settings → Language offers English, Simplified Chinese and Japanese. The choice persists across launches.

Replay the first-run tutorial from Settings. At startup and before changes, the app checks whether it can open Time Machine preferences read-only. This is an estimate of access. If denied, use Full Disk Access Settings to open System Settings. To grant access, enable TimeMachineSift or add it with + if missing. Restart the app, review your selection and retry.

Open an app in Overview to review detected browser, messaging or media caches and sync folders. Removing a fixed exclusion affects only that path's registration. If an inherited or system exclusion still applies, the folder list shows “Excluded by another rule”.

Review Downloads for irreplaceable files before excluding it. The app suggests iCloud Drive, Desktop and Documents when macOS reports them as iCloud items. Consider whether you need backup copies after synchronized deletions or edits.

Startup scans known locations for build products, package and app caches, diagnostic logs and cloud folders. **Exclude folders** prioritizes eligible suggestions, explains tradeoffs, and leaves selections empty.

Standard leaves `~/.claude/projects` out of the exclusion candidates. Full lists the entire folder as one candidate. Excluding it covers conversations, subagent records, project memory and future files. Existing individual exclusions remain in place.

Build on Apple Silicon with macOS 27.2.1 or later (tested with Swift 6.4.4) using `/bin/bash build-app.sh`. Open `.build/TimeMachineSift.app` in Finder. The local build is ad hoc signed. The v1.0.0 release contains the CLI.

- Open **Overview** to inspect counts and measure the disk usage of excluded candidates in the selected profile. This estimates current disk usage. Actual backup savings vary.
- **Exclude folders** discovers local provider directories under `~/Library/CloudStorage`, including Google Drive, Dropbox and OneDrive. Add multiple home folders or select all eligible rows in the current filter. Check sync and review local-only data first. Exclusions apply to the entire subtree. The app cannot check sync completion. Known protected paths, tool homes and symlinks are blocked.
- **Fixed exclusions** lists paths from Time Machine’s `SkipPaths` preference. **Cleanup** shows missing entries across that list, including entries outside the current profile. A missing candidate alone does not imply an existing exclusion.
- Cleanup defaults to **Review and remove**. Select missing entries and confirm their removal. **Automatic** persists across launches and removes missing fixed paths recorded through Developer tools under your home on subsequent scans. A manually recreated exclusion at the same path can match that record.
- Unavailable volumes under `/Volumes`, symlinks and access errors are excluded from cleanup. Removing an exclusion may make future data at that location eligible for backup. No user files are deleted.
- Changes may prompt for administrator authorization. After an interruption, review the refreshed list for partial changes. The app uses the bundled Bash inventory, reads effective status with `tmutil`, and verifies fixed-path changes. Build 2 added and removed a disposable folder on a Mac. The original fixed list was verified afterward. A license file was recovered separately using Finder from a local Time Machine snapshot and compared byte for byte. Build 3 passed a post-reboot registration and removal test. Build 5 registered an empty test folder and restored the original fixed exclusions using Undo. Separately, Finder restored a public license file from an existing NAS backup to a new folder. Its contents and SHA-256 matched the local file. This verifies single-file recovery from that backup only.

### Backup diagnostics (build 8, in development)

Choose **Run diagnostics** to refresh. During preparation, **Interrupted backup cleanup** shows completed and remaining items, the percentage by count and the last recorded completion. Counts match the current inventory to logged completions on the active destination. Missing events can undercount progress. No percentage is shown when the inventory is unavailable. This is separate from overall backup progress and does not predict time remaining.

The read-only query covers three hours or the current preparation period, whichever is longer. No background monitoring, deletion or raw log storage is involved.

### Recommendations, disk usage and history (build 5)

- Select recommended targets in the filtered list to review regenerable caches and build products. Review optional cloud folders and logs individually. Use caution with Downloads and custom folders.
- Measure visible or selected items on demand. Selection totals count nested paths once. Local disk usage can differ from actual backup savings.
- History keeps up to 50 changes in local user preferences, including affected paths, times and operations. It starts with changes made in this version.
- Confirm Undo for the latest registration or removal. Changed fixed exclusions, replaced destinations or failed safety checks stop the operation. Choose Full before restoring a Full-only exclusion. Cleanup, consolidation and incomplete changes cannot be undone. Undo changes exclusions only and cannot restore files or past backups.

### Build 3 safeguards

- Selecting a parent and its children adds only the parent. Existing registrations are preserved.
- Folder additions are checked for nested Git metadata, AI settings and worktree markers. An incomplete check blocks the addition. Large cloud folders can take time to inspect.
- An unsafe candidate no longer blocks unrelated safe candidates. Review protected-path warnings separately.
- Claude Code consolidation also recognizes legacy `*.jsonl.superseded-*` entries. After an interruption, check the reported counts and refreshed list before retrying.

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
