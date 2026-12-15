# Changelog

## Unreleased

- Rename the project to Time Machine Optimizer.
- Suggest known build, package, app cache and log directories during scans.
- Skip Claude Code project memory in protection checks while leaving its backup policy in place.
- Discover cloud provider directories and review multiple local folders for exclusion together.
- Add a bilingual SwiftUI app for reviewing candidates, fixed exclusions and protection warnings. Cleanup requires confirmation by default.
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
