#!/bin/bash
# Time Machine Optimizer | derived from timemachine-exclusions-v3.sh
# Default: conservative. Use --full to opt into broader exclusions.
shopt -s nullglob
export LC_ALL=C

MODE=preview
PROFILE=conservative
usage() {
  cat <<'EOF'
Usage: bash timemachine-exclusions.sh [preview|apply] [--full]
  preview  Inspect only (default).
  apply    Register and verify exclusions; may prompt for sudo.
  --full   Also exclude conversations, state, worktrees and Cursor extensions.
           May lose uncommitted work and local session/extension data on restore.
  --help   Show this help.
Environment: WORKTREE_SCAN_ROOT (full profile only; default: $HOME/Development).
EOF
}
case "${1:-}" in
  preview|apply) MODE="$1"; shift ;;
  -h|--help) usage; exit 0 ;;
  '') ;;
  *) usage >&2; exit 2 ;;
esac
while [ "$#" -gt 0 ]; do
  case "$1" in
    --full) PROFILE=full ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done
# The bundled app reads only the profile inventory on stdout.
if [ "$MODE" = preview ] && [ "${OPTIMIZER_INVENTORY:-}" = 1 ]; then
  exec 3>&1 1>&2
fi
printf 'Profile: %s\n' "$PROFILE"
SUPPORT="$HOME/Library/Application Support"
TMUTIL="/usr/bin/tmutil"

if [ ! -x "$TMUTIL" ]; then
  echo "tmutil not found. Run this on macOS."
  exit 1
fi

paths=(
  "$HOME/Library/Caches"
  "$HOME/Library/pnpm/store"
)

add_paths() {
  local root="$1" item
  shift
  for item in "$@"; do
    paths+=("$root/$item")
  done
}

# Desktop applications
for app in Claude Codex Cursor Antigravity; do
  add_paths "$SUPPORT/$app" \
    "Cache" "Code Cache" "GPUCache" \
    "DawnGraphiteCache" "DawnWebGPUCache" \
    "GraphiteDawnCache" "ShaderCache" "GrShaderCache" \
    "BrowserMetrics" "Crashpad" \
    "Service Worker/CacheStorage" \
    "Service Worker/ScriptCache" "logs"
  if [ "$PROFILE" = full ]; then
    add_paths "$SUPPORT/$app" "Session Storage"
  fi
done

# Codex Desktop
add_paths "$SUPPORT/Codex/Default" \
  "Cache" "Code Cache" "GPUCache" \
  "Service Worker/CacheStorage" "Service Worker/ScriptCache"
if [ "$PROFILE" = full ]; then
  add_paths "$SUPPORT/Codex/Default" "Session Storage"
fi

# Cursor / Antigravity
for app in Cursor Antigravity; do
  add_paths "$SUPPORT/$app" "CachedData"
  if [ "$PROFILE" = full ]; then
    add_paths "$SUPPORT/$app" \
      "User/workspaceStorage" \
      "User/globalStorage/state.vscdb" \
      "User/globalStorage/state.vscdb.backup" \
      "User/globalStorage/state.vscdb-wal" \
      "User/globalStorage/state.vscdb-shm"
  fi
done

# Conservative exclusions. Never add the entire tool home directory.
add_paths "$HOME/.claude" cache/changelog.md debug logs statsig
add_paths "$HOME/.codex" log logs models_cache.json
add_paths "$HOME/.cursor" cache logs
add_paths "$HOME/.gemini" cache logs
add_paths "$HOME/.grok" logs crash

scan_failed=0
if [ "$PROFILE" = full ]; then
  echo '[WARNING] Full profile: conversation history, local state, extensions and worktrees will not be backed up.'
  echo '[WARNING] Commit and push important changes and save untracked files separately.'

  # Project memory is neither an automatic candidate nor a protection check.
  add_paths "$HOME/.claude" \
    shell-snapshots session-env sessions tasks todos history.jsonl \
    stats-cache.json paste-cache image-cache usage-data
  paths+=(
    "$HOME/.claude/projects/"*/*.jsonl
    "$HOME/.claude/projects/"*/*.jsonl.superseded-*
    "$HOME/.claude/projects/"*/*/subagents
  )

  # Codex: known state/log databases only; preserve memory and unknown DBs.
  add_paths "$HOME/.codex" \
    shell_snapshots sessions archived_sessions history.jsonl session_index.jsonl \
    thread-writer-locks app-server-daemon worktrees
  for dir in "$HOME/.codex" "$HOME/.codex/sqlite"; do
    for name in state logs thread_history goals queue; do
      for db in "$dir/${name}_"*.sqlite \
                "$dir/${name}_"*.sqlite-wal \
                "$dir/${name}_"*.sqlite-shm \
                "$dir/${name}_"*.sqlite-journal; do
        base="${db%-wal}"
        base="${base%-shm}"
        base="${base%-journal}"
        paths+=("$base" "$base-wal" "$base-shm" "$base-journal")
      done
    done
  done

  # Cursor, Gemini, Antigravity and Grok.
  add_paths "$HOME/.cursor" chats extensions worktrees
  paths+=("$HOME/.cursor/projects/"*/agent-transcripts)
  add_paths "$HOME/.gemini" history
  paths+=("$HOME/.gemini/tmp/"*/chats)
  for app in antigravity antigravity-cli antigravity-ide; do
    add_paths "$HOME/.gemini/$app" conversations conversations_precompact
  done
  add_paths "$HOME/.grok" sessions trace-exports version.json worktrees
  paths+=("$HOME/.gemini/antigravity/worktrees" "$HOME/.claude/worktrees")

  # Scan only for the exact Claude-managed worktree directory name.
  scan_root="${WORKTREE_SCAN_ROOT:-$HOME/Development}"
  case "$scan_root" in
    /) echo '[ERROR] Refusing to scan the filesystem root.' >&2; exit 2 ;;
    /*) ;;
    *) echo '[ERROR] WORKTREE_SCAN_ROOT must be an absolute path.' >&2; exit 2 ;;
  esac
  if [ -d "$scan_root" ]; then
    logical_scan_root=$(cd -L -- "$scan_root" && pwd -L) || exit 1
    scan_root=$(cd -P -- "$scan_root" && pwd -P) || exit 1
    if [ "$scan_root" != "$logical_scan_root" ]; then
      echo '[ERROR] Refusing to scan through a symlink.' >&2
      exit 2
    fi
    if [ "$scan_root" = / ]; then
      echo '[ERROR] Refusing to scan the filesystem root.' >&2; exit 2
    fi
    printf '=== Discovering Claude worktrees: %s ===\n' "$scan_root"
    scan_file=$(mktemp -t tm-worktrees.XXXXXXXX) || exit 1
    trap 'rm -f "$scan_file"' EXIT
    if ! find "$scan_root" -type d \
        \( -path '*/.claude/worktrees' -print0 -prune \) -o \
        -type d \( -name .git -o -name node_modules -o -name vendor \
        -o -name .venv -o -name .cache -o -name .next \
        -o -name .terraform -o -name __pycache__ \) -prune \
        > "$scan_file"; then
      echo '[WARNING] Worktree discovery incomplete.' >&2
      scan_failed=1
    fi
    while IFS= read -r -d '' path; do
      paths+=("$path")
      printf '[FOUND WORKTREE] %s\n' "$path"
    done < "$scan_file"
    rm -f "$scan_file"
    trap - EXIT
  else
    printf '[INFO] Worktree scan directory not found: %s\n' "$scan_root"
  fi
fi
if [ "$scan_failed" -ne 0 ] && [ "$MODE" = apply ]; then
  echo 'Aborted: resolve worktree discovery errors before applying.' >&2
  exit 1
fi

# Parent directories must remain included.
protected_roots=(
  "$HOME/Library/pnpm"
  "$SUPPORT/Claude"
  "$SUPPORT/Codex"
  "$SUPPORT/Cursor"
  "$SUPPORT/Antigravity"
  "$HOME/.claude"
  "$HOME/.codex"
  "$HOME/.cursor"
  "$HOME/.gemini"
  "$HOME/.grok"
)

# Settings, customizations and memory to preserve.
protected_paths=(
  "$HOME/.npmrc"
  "$HOME/Library/pnpm/global"
  "$HOME/.claude.json"
  "$HOME/.claude/settings.json"
  "$HOME/.claude/settings.local.json"
  "$HOME/.claude/remote-settings.json"
  "$HOME/.claude/policy-limits.json"
  "$HOME/.claude/policy-limits.json.stamp.json"
  "$HOME/.claude/mcp.json"
  "$HOME/.claude/CLAUDE.md"
  "$HOME/.claude/skills"
  "$HOME/.claude/agents"
  "$HOME/.claude/rules"
  "$HOME/.claude/commands"
  "$HOME/.claude/plugins"
  "$HOME/.claude/file-history"
  "$HOME/.claude/plans"
  "$HOME/.claude/uploads"
  "$HOME/.codex/config.toml"
  "$HOME/.codex/AGENTS.md"
  "$HOME/.codex/skills"
  "$HOME/.codex/rules"
  "$HOME/.codex/agents"
  "$HOME/.codex/plugins"
  "$HOME/.codex/memories"
  "$HOME/.cursor/mcp.json"
  "$HOME/.cursor/rules"
  "$HOME/.cursor/skills"
  "$HOME/.cursor/agents"
  "$HOME/.gemini/settings.json"
  "$HOME/.gemini/GEMINI.md"
  "$HOME/.gemini/commands"
  "$HOME/.gemini/skills"
  "$HOME/.gemini/extensions"
  "$HOME/.grok/config.toml"
  "$HOME/.grok/skills"
  "$HOME/.grok/agents"
  "$HOME/.grok/memory"
  "$HOME/.grok/plugins"
  "$SUPPORT/Claude/claude_desktop_config.json"
  "$SUPPORT/Codex/Preferences"
  "$SUPPORT/Codex/Default/Preferences"
)
protected_paths+=(
  "$HOME/.codex/"memories_*.sqlite*
  "$HOME/.codex/sqlite/"memories_*.sqlite*
)
for app in antigravity antigravity-cli antigravity-ide; do
  protected_paths+=(
    "$HOME/.gemini/$app/mcp_config.json"
    "$HOME/.gemini/$app/brain"
    "$HOME/.gemini/$app/knowledge"
  )
done
for app in Claude Codex Cursor Antigravity; do
  protected_paths+=(
    "$SUPPORT/$app/Local Storage"
    "$SUPPORT/$app/IndexedDB"
    "$SUPPORT/$app/Backups"
  )
done
for app in Cursor Antigravity; do
  for item in "User/settings.json" "User/keybindings.json" \
              "User/snippets" "User/profiles" "User/History"; do
    protected_paths+=("$SUPPORT/$app/$item")
  done
done

if [ "$MODE" = preview ] && [ "${OPTIMIZER_INVENTORY:-}" = 1 ]; then
  [ "$scan_failed" -eq 0 ] || exit 1
  printf 'root\0%s\0' "${protected_roots[@]}" >&3
  printf 'protected\0%s\0' "${protected_paths[@]}" >&3
  printf 'candidate\0%s\0' "${paths[@]}" >&3
  exit 0
fi

# Query multiple paths per invocation to avoid thousands of processes.
BATCH_SIZE=100

# Set batch_status in input order. Fail closed on unexpected output.
query_batch() {
  local output line expected index=0
  local -a requested=("$@")
  batch_status=()
  [ "$#" -gt 0 ] || return 0
  if ! output=$("$TMUTIL" isexcluded "$@" 2>&1); then
    printf '[CHECK FAILED] %s\n' "$output" >&2
    return 1
  fi
  while IFS= read -r line; do
    if [ "$index" -ge "$#" ]; then
      echo '[CHECK FAILED] Unexpected extra tmutil output.' >&2
      return 1
    fi
    expected="${requested[$index]}"
    if [[ "$line" =~ ^\[(Included|Excluded)\][[:blank:]]+(.*)$ ]]; then
      if [ "${BASH_REMATCH[2]}" != "$expected" ]; then
        printf '[CHECK FAILED] Unexpected path: %s (expected %s)\n' "$line" "$expected" >&2
        return 1
      fi
      batch_status+=("${BASH_REMATCH[1]}")
    else
      printf '[CHECK FAILED] Unexpected tmutil output: %s\n' "$line" >&2
      return 1
    fi
    index=$((index + 1))
  done <<< "$output"
  if [ "$index" -ne "$#" ]; then
    printf '[CHECK FAILED] Expected %s results, got %s.\n' "$#" "$index" >&2
    return 1
  fi
}

check_protection() {
  local path i j n
  local -a existing=() batch=()
  parent_warnings=0
  protected_warnings=0
  protected_count=0

  echo '=== Checking parent directories ==='
  for path in "${protected_roots[@]}"; do
    [ -e "$path" ] || continue
    existing+=("$path")
  done
  if [ "${#existing[@]}" -gt 0 ]; then
    if query_batch "${existing[@]}"; then
      for ((i=0; i<${#existing[@]}; i++)); do
        if [ "${batch_status[$i]}" = Included ]; then
          printf '[OK] %s\n' "${existing[$i]}"
        else
          printf '[PARENT EXCLUDED] %s\n' "${existing[$i]}"
          parent_warnings=$((parent_warnings + 1))
        fi
      done
    else
      parent_warnings=$((parent_warnings + 1))
    fi
  fi

  echo '=== Checking protected files ==='
  existing=()
  for path in "${protected_paths[@]}"; do
    [ -e "$path" ] || continue
    existing+=("$path")
  done
  n=${#existing[@]}
  printf 'Protected paths to check: %s\n' "$n"
  for ((i=0; i<n; i+=BATCH_SIZE)); do
    batch=("${existing[@]:i:BATCH_SIZE}")
    printf '[PROGRESS] Protected files: %s-%s / %s\n' "$((i+1))" "$((i+${#batch[@]}))" "$n"
    if query_batch "${batch[@]}"; then
      for ((j=0; j<${#batch[@]}; j++)); do
        if [ "${batch_status[$j]}" = Included ]; then
          protected_count=$((protected_count + 1))
        else
          printf '[WARNING: EXCLUDED] %s\n' "${batch[$j]}"
          protected_warnings=$((protected_warnings + 1))
        fi
      done
    else
      protected_warnings=$((protected_warnings + ${#batch[@]}))
    fi
  done
  printf 'Protected included: %s\n' "$protected_count"
}

# Validate the leaf and every parent component without following symlinks.
check_candidate_path() {
  local path="$1" parent="${1%/*}" physical_parent
  if [ -L "$path" ]; then
    printf '[UNSAFE SYMLINK] %s\n' "$path" >&2
    return 1
  fi
  if ! physical_parent=$(cd -P -- "$parent" 2>/dev/null && pwd -P) ||
     [ "$physical_parent" != "$parent" ]; then
    printf '[UNSAFE PARENT PATH] %s\n' "$path" >&2
    return 1
  fi
}

# Compare case-insensitively for default macOS volumes.
check_candidate_protection() (
  local candidate="$1" path
  shopt -s nocasematch
  for path in "${protected_roots[@]}"; do
    if [[ "$path" == "$candidate" || "$path" == "$candidate/"* ]]; then
      printf '[PROTECTED OVERLAP] %s\n' "$candidate" >&2
      return 1
    fi
  done
  for path in "${protected_paths[@]}"; do
    if [[ "$path" == "$candidate" || "$path" == "$candidate/"* || "$candidate" == "$path/"* ]]; then
      printf '[PROTECTED OVERLAP] %s\n' "$candidate" >&2
      return 1
    fi
  done
)

check_protection
if [ "$MODE" = apply ] && { [ "$parent_warnings" -gt 0 ] || [ "$protected_warnings" -gt 0 ]; }; then
  echo 'Aborted: resolve protection warnings before applying.'
  exit 1
fi

# Deduplicate and collect only existing paths; no filesystem deletions.
total=0
added=0
skipped=0
missing=0
pending=0
failed=$scan_failed
existing=()
to_add=()
echo '=== Checking exclusion candidates ==='
# Reject paths that cannot be represented in the line-based tmutil protocol.
for path in "${paths[@]}"; do
  case "$path" in
    *$'\n'*|*$'\r'*)
      echo '[ERROR] Candidate path contains a newline or carriage return.' >&2
      exit 1 ;;
  esac
done
while IFS= read -r path; do
  [ -n "$path" ] || continue
  total=$((total + 1))
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    printf '[MISSING] %s\n' "$path"
    missing=$((missing + 1))
  elif ! check_candidate_path "$path" || ! check_candidate_protection "$path"; then
    failed=$((failed + 1))
  else
    existing+=("$path")
  fi
done < <(printf '%s\n' "${paths[@]}" | sort -u)

n=${#existing[@]}
for ((i=0; i<n; i+=BATCH_SIZE)); do
  batch=("${existing[@]:i:BATCH_SIZE}")
  printf '[PROGRESS] Candidates: %s-%s / %s\n' "$((i+1))" "$((i+${#batch[@]}))" "$n"
  if ! query_batch "${batch[@]}"; then
    failed=$((failed + ${#batch[@]}))
    continue
  fi
  for ((j=0; j<${#batch[@]}; j++)); do
    if [ "${batch_status[$j]}" = Excluded ]; then
      printf '[SKIPPED] %s\n' "${batch[$j]}"
      skipped=$((skipped + 1))
    else
      to_add+=("${batch[$j]}")
      printf '[PENDING] %s\n' "${batch[$j]}"
      pending=$((pending + 1))
    fi
  done
done

# Register and verify in batches. Abort if a batch fails.
if [ "$MODE" = apply ] && [ "$failed" -eq 0 ] && [ "$pending" -gt 0 ]; then
  sudo -v || exit 1
  n=${#to_add[@]}
  echo '=== Applying exclusions ==='
  for ((i=0; i<n; i+=BATCH_SIZE)); do
    batch=("${to_add[@]:i:BATCH_SIZE}")
    printf '[PROGRESS] Applying: %s-%s / %s\n' "$((i+1))" "$((i+${#batch[@]}))" "$n"
    for path in "${batch[@]}"; do
      if ! check_candidate_path "$path"; then
        failed=$((failed + 1))
        break 2
      fi
      if [ ! -e "$path" ]; then
        printf '[CANDIDATE DISAPPEARED] %s\n' "$path" >&2
        failed=$((failed + 1))
        break 2
      fi
    done
    if ! sudo "$TMUTIL" addexclusion -p "${batch[@]}"; then
      echo '[WARNING] tmutil addexclusion returned an error; checking effective status.' >&2
      failed=$((failed + 1))
      batch_failed=1
    else
      batch_failed=0
    fi
    if ! query_batch "${batch[@]}"; then
      failed=$((failed + ${#batch[@]}))
      break
    fi
    for ((j=0; j<${#batch[@]}; j++)); do
      if [ "${batch_status[$j]}" = Excluded ]; then
        printf '[ADDED] %s\n' "${batch[$j]}"
        added=$((added + 1))
        pending=$((pending - 1))
      else
        printf '[VERIFY FAILED] %s\n' "${batch[$j]}"
        failed=$((failed + 1))
        batch_failed=1
      fi
    done
    [ "$batch_failed" -eq 0 ] || break
  done
elif [ "$MODE" = apply ] && [ "$failed" -gt 0 ]; then
  echo 'Aborted: candidate checks failed; no exclusions added.'
fi

if [ "$MODE" = apply ]; then
  echo '=== Post-apply verification ==='
  check_protection
fi

printf '\n========================================\n'
printf 'Mode:               %s\n' "$MODE"
printf 'Profile:            %s\n' "$PROFILE"
printf 'Total:              %s\n' "$total"
printf 'Added:              %s\n' "$added"
printf 'Already excluded:   %s\n' "$skipped"
printf 'Missing:            %s\n' "$missing"
printf 'Pending:            %s\n' "$pending"
printf 'Failed:             %s\n' "$failed"
printf 'Parent warnings:    %s\n' "$parent_warnings"
printf 'Protected warnings: %s\n' "$protected_warnings"
printf 'Protected included: %s\n' "$protected_count"
printf '========================================\n'

if [ "$MODE" = preview ]; then
  echo 'Preview only. No changes were made.'
fi
if [ "$failed" -gt 0 ] || [ "$parent_warnings" -gt 0 ] || \
   [ "$protected_warnings" -gt 0 ] || { [ "$MODE" = apply ] && [ "$pending" -gt 0 ]; }; then
  exit 1
fi
exit 0
