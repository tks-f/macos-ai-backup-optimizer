#!/bin/bash
set -e
root=$(cd -P -- "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
tmp=$(cd -P -- "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
export MOCK_DB="$tmp/excluded"
export MOCK_TMUTIL="$tmp/bin/tmutil"
export WORKTREE_SCAN_ROOT="$HOME/Development"
mkdir -p "$HOME/.codex/worktrees" "$HOME/.codex/sessions" "$HOME/.claude/projects/example/memory" "$HOME/.claude/projects/example/session/subagents" \
  "$HOME/.cursor/extensions" "$HOME/Library/Caches" "$HOME/Development/Example Project/.claude/worktrees" \
  "$HOME/Development/Example Project/node_modules/ignore/.claude/worktrees" "$tmp/bin"
touch "$HOME/.codex/config.toml" "$HOME/.claude/remote-settings.json" \
  "$HOME/.claude/policy-limits.json" "$HOME/.claude/projects/example/conversation.jsonl" \
  "$HOME/.claude/projects/example/conversation.jsonl.superseded-1" "$HOME/.claude/projects/example/session.json" \
  "$HOME/.codex/state_5.sqlite" "$HOME/.codex/state_5.sqlite-wal" "$MOCK_DB"
cat > "$tmp/bin/tmutil" <<'MOCK'
#!/bin/bash
case "$1" in
  isexcluded)
    shift
    [ "$#" -le 100 ] || exit 2
    for path in "$@"; do
      status=Included
      while IFS= read -r excluded; do
        [ -n "$excluded" ] || continue
        case "$path" in "$excluded"|"$excluded"/*) status=Excluded; break;; esac
      done < "$MOCK_DB"
      printf '[%s]  %s\n' "$status" "$path"
    done
    ;;
  addexclusion)
    shift
    [ "$1" = -p ] || exit 2
    shift
    [ "$#" -le 100 ] || exit 2
    printf '%s\n' "$@" >> "$MOCK_DB"
    ;;
  *) exit 2 ;;
esac
MOCK
cat > "$tmp/bin/sudo" <<'MOCK'
#!/bin/bash
if [ "$1" = -v ]; then
  if [ "${MOCK_SWAP_CANDIDATE:-0}" -eq 1 ]; then
    mv "$HOME/Library/Caches" "$HOME/Library/Caches.before"
    ln -s "$HOME/.codex" "$HOME/Library/Caches"
  fi
  exit 0
fi
[ "$1" = "$MOCK_TMUTIL" ] || exit 2
exec "$@"
MOCK
chmod +x "$tmp/bin/tmutil" "$tmp/bin/sudo"
export PATH="$tmp/bin:$PATH"
# Only the temporary test copy uses mock binaries. Production uses /usr/bin/tmutil.
mock_assignment="TMUTIL=\"\$MOCK_TMUTIL\""
sed "s|^TMUTIL=\"/usr/bin/tmutil\"\$|$mock_assignment|" "$root/timemachine-exclusions.sh" > "$tmp/tool.sh"
grep -Fqx "$mock_assignment" "$tmp/tool.sh"
run() { /bin/bash "$tmp/tool.sh" "$@" > "$tmp/output" 2>&1; }
assert_line() { grep -Fqx -- "$1" "$MOCK_DB"; }
assert_not_line() {
  if grep -Fqx -- "$1" "$MOCK_DB"; then
    printf 'FAIL: unexpected exclusion for %s\n' "${1#"$HOME/"}" >&2
    exit 1
  fi
}
# Verify the raw GUI inventory before parent exclusions can hide child entries.
projects="$HOME/.claude/projects"
OPTIMIZER_INVENTORY=1 /bin/bash "$tmp/tool.sh" preview > "$tmp/standard" 2> "$tmp/output"
OPTIMIZER_INVENTORY=1 /bin/bash "$tmp/tool.sh" preview --full > "$tmp/full" 2> "$tmp/output"
tr '\000' '\n' < "$tmp/standard" > "$tmp/standard.lines"
if grep -Fq "$projects" "$tmp/standard.lines"; then exit 1; fi
tr '\000' '\n' < "$tmp/full" > "$tmp/full.lines"
[ "$(grep -F "$projects" "$tmp/full.lines")" = "$projects" ] || { echo 'FAIL: expected only the projects folder'; exit 1; }
run preview
[ ! -s "$MOCK_DB" ]
printf '%s\n' "$HOME/.claude/projects/example/memory" >> "$MOCK_DB"
run preview --full || { echo 'FAIL: project memory triggered a protection warning'; exit 1; }
: > "$MOCK_DB"
run apply
assert_line "$HOME/Library/Caches"
assert_not_line "$HOME/.codex/worktrees"
assert_not_line "$HOME/.codex/state_5.sqlite"
assert_not_line "$HOME/.cursor/extensions"
assert_not_line "$HOME/.claude/projects"
assert_not_line "$HOME/.claude/projects/example/conversation.jsonl"
cp "$MOCK_DB" "$tmp/before"
run preview --full
cmp "$MOCK_DB" "$tmp/before"
for ((i=1; i<=101; i++)); do
  touch "$HOME/.codex/logs_$i.sqlite"
done
run apply --full
assert_line "$projects"
assert_not_line "$projects/example/session/subagents"
assert_line "$HOME/.codex/worktrees"
assert_line "$HOME/.codex/sessions"
assert_line "$HOME/.codex/state_5.sqlite"
assert_line "$HOME/.codex/state_5.sqlite-wal"
assert_line "$HOME/.cursor/extensions"
assert_not_line "$HOME/.claude/projects/example/conversation.jsonl"
assert_not_line "$HOME/.claude/projects/example/conversation.jsonl.superseded-1"
assert_not_line "$HOME/.claude/projects/example/session.json"
for ((i=1; i<=101; i++)); do
  assert_line "$HOME/.codex/logs_$i.sqlite"
done
assert_line "$HOME/Development/Example Project/.claude/worktrees"
assert_not_line "$HOME/Development/Example Project/node_modules/ignore/.claude/worktrees"
assert_not_line "$HOME/.codex/config.toml"
assert_not_line "$HOME/.claude/projects/example/memory"
assert_not_line "$HOME/.claude/remote-settings.json"
assert_not_line "$HOME/.claude/policy-limits.json"
cp "$MOCK_DB" "$tmp/before"
run apply --full
cmp "$MOCK_DB" "$tmp/before"
grep -Eq '^Pending: +0$' "$tmp/output"
printf '%s\n' "$HOME/.codex/config.toml" >> "$MOCK_DB"
cp "$MOCK_DB" "$tmp/before"
if run apply --full; then echo 'FAIL: excluded protected file not detected'; exit 1; fi
cmp "$MOCK_DB" "$tmp/before"
# Clear the mock database, then ensure symlink candidates fail closed.
: > "$MOCK_DB"
ln -s "$HOME/Development" "$HOME/aliased-scan-root"
if WORKTREE_SCAN_ROOT="$HOME/aliased-scan-root" run apply --full; then
  echo 'FAIL: symlinked worktree scan root was not rejected'
  exit 1
fi
[ ! -s "$MOCK_DB" ]
mkdir -p "$HOME/.codex/memories/project/.claude/worktrees"
if WORKTREE_SCAN_ROOT="$HOME/.codex/memories" run apply --full; then
  echo 'FAIL: worktree under protected memory was not rejected'
  exit 1
fi
[ ! -s "$MOCK_DB" ]
if MOCK_SWAP_CANDIDATE=1 run apply; then
  echo 'FAIL: candidate swapped during sudo authentication was not rejected'
  exit 1
fi
[ ! -s "$MOCK_DB" ]
mv "$HOME/Library/Caches" "$HOME/Library/Caches.link"
mv "$HOME/Library/Caches.before" "$HOME/Library/Caches"
ln -s "$HOME/.codex/worktrees" "$HOME/.codex/log"
if run apply; then echo 'FAIL: symlink candidate not detected'; exit 1; fi
[ ! -s "$MOCK_DB" ]
echo 'PASS: preview, profiles, 100-path batching, worktree discovery/pruning, DB sidecars, deduplication, protection checks, symlink revalidation.'
