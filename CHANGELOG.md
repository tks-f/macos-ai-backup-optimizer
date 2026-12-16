# Changelog

## Unreleased

- Show interrupted backup cleanup progress during preparation in Japanese, English and Simplified Chinese. Match unique completions to the current destination and inventory, including preparation periods longer than three hours.

## v2.0.0-rc.1 (2026-12-16)

### TimeMachineSift 2.0.0 build 7

- Target Apple Silicon and macOS 27.2.1 or later explicitly for both the app and privileged helper. Verify each Mach-O architecture and minimum OS against the bundle during the build.
- Use a fresh distribution directory to prevent stale bundle contents. Unregister the old helper before upgrading.
- This prerelease does not establish end-to-end NAS backup or restore coverage.

### TimeMachineSift 2.0.0 build 6

- Add on-demand, read-only backup diagnostics. Show the current Time Machine phase and summarize write tests, interrupted backups and cancellation timeouts from the last three hours without saving raw logs.

### TimeMachineSift 2.0.0 build 5

- Classify selectable candidates as recommended, optional or caution. Select recommended items in the filtered list.
- Measure local disk usage on demand and count nested paths once in the selection total.
- Keep the last 50 app changes locally. Review affected paths before undoing the latest eligible registration or removal. Check current exclusions and protection rules again before applying changes.

### TimeMachineSift 2.0.0 build 4

- Explain blocked paths and next steps in the list. Identify the verified excluded Claude cache target without changing exclusions through a link.

### TimeMachineSift 2.0.0 build 3

- Share the tool allowlist and folder protection checks between the app and helper. Inspect nested project markers before folder registration.
- Limit helper write duration, reject expired jobs and report partial results without retrying writes.
- Collapse nested selections and isolate unsafe paths. Include superseded transcripts in legacy cleanup.
- Document the build 2 registration test and local snapshot recovery separately from NAS recovery.

### Earlier preview builds

- Show verified changes in a dismissible four-second notification without shifting the list. Keep warnings visible.
- During Claude Code consolidation, recognize an existing sibling-directory symlink rewritten to its unchanged target. Reject replaced links, changed targets and unrelated registration changes.
- Replace AppleScript elevation with a bundled SMAppService daemon and mutually authenticated XPC. Local previews are read-only.
- Add explicit consolidation of Claude Code transcript and subagent registrations with parent verification between batches.
- Add a first-run tutorial, a read-only access check and a link to Full Disk Access settings for blocked changes.

- Rename the project to TimeMachineSift.
- Suggest known build, package, app cache and log directories during scans.
- Offer the entire Claude Code `~/.claude/projects` folder, including project memory, only in Full. Stop listing individual transcripts and subagent folders.
- Discover cloud provider directories and review multiple local folders for exclusion together.
- Add a SwiftUI app in English, Simplified Chinese and Japanese for reviewing candidates, fixed exclusions and protection warnings. Cleanup requires confirmation by default.
- Keep the CLI and share its profile inventory with the app.

## 1.0.0 (2026-12-11)

- Default to read-only preview and a conservative cache and log profile. Require `--full` to exclude conversations, worktrees, and known state databases.
- Check and register up to 100 exclusions per batch. Verify known protected paths before and after apply, including Claude remote settings and policy files.
- Reject candidates that overlap protected paths, contain line breaks, or traverse symlinks. Recheck candidate paths before each registration batch.
- Discover Claude worktrees in full mode, skipping common dependency and cache directories. Reject scan roots that resolve through symlinks or point at the filesystem root.
- Include English and Japanese documentation and macOS CI for syntax checks and mock tests.
### Validation

Both preview profiles were exercised on macOS with Bash 3.2 and real `tmutil`.
Existing Time Machine exclusions were left in place.
Registration and rechecks were tested with mocks.
Real-machine `apply` and backup restore testing were not performed for this release.
