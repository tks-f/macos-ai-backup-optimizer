# Changelog

## 1.0.0 (unreleased)

- Default to read-only preview and a conservative cache and log profile. Require `--full` to exclude conversations, worktrees, and known state databases.
- Check and register up to 100 exclusions per batch. Verify known protected paths before and after apply, including Claude remote settings and policy files.
- Reject candidates that overlap protected paths, contain line breaks, or traverse symlinks. Recheck candidate paths before each registration batch.
- Discover Claude worktrees in full mode, skipping common dependency and cache directories. Reject scan roots that resolve through symlinks or point at the filesystem root.
- Include English and Japanese documentation and macOS CI for syntax checks and mock tests.
- Validate both preview profiles with macOS Bash 3.2 and real `tmutil`. Verify registration and rechecks with mocks. The public version's real apply and backup restore remain unverified.
