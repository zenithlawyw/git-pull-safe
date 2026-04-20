#!/usr/bin/env bash
# git-pull-safe.sh
# Pulls the latest state from the remote branch while preserving all local
# unstaged and staged changes.  Uses --rebase --autostash under the hood and
# handles every failure mode with clear guidance.
#
# Usage:
#   git-pull-safe [--remote <remote>] [--branch <branch>]
#                [--backup-dir <dir>] [--no-backup] [--dry-run] [--help]
#
# Options:
#   --remote      Remote name to pull from (default: tracked upstream or "origin")
#   --branch      Branch name to pull (default: current local branch)
#   --backup-dir  Directory for .patch backup files
#                 (default: ~/.git-pull-safe-backups)
#   --no-backup   Skip writing .patch backup files entirely
#   --dry-run     Print what would be done without executing git commands
#   --help        Show this message and exit
#
# Run from anywhere — repo root is resolved automatically via git.

set -euo pipefail

# ── Colour helpers ────────────────────────────────────────────────────────────
RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[info]${RESET}  $*"; }
ok()      { echo -e "${GREEN}[ok]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET}  $*"; }
err()     { echo -e "${RED}[error]${RESET} $*" >&2; }
step()    { echo -e "\n${BOLD}── $* ──${RESET}"; }

# ── Defaults ──────────────────────────────────────────────────────────────────
REMOTE=""
BRANCH=""
BACKUP=1
BACKUP_DIR="${HOME}/.git-pull-safe-backups"
DRY_RUN=0

# ── Argument parsing ──────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --remote)     REMOTE="$2";     shift 2 ;;
    --branch)     BRANCH="$2";     shift 2 ;;
    --backup-dir) BACKUP_DIR="$2"; shift 2 ;;
    --no-backup)  BACKUP=0;        shift   ;;
    --dry-run)    DRY_RUN=1;       shift   ;;
    --help|-h)
      sed -n '3,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,2\}//'
      exit 0
      ;;
    *) err "Unknown option: $1"; exit 1 ;;
  esac
done

# ── Dry-run wrapper ───────────────────────────────────────────────────────────
run() {
  if [[ $DRY_RUN -eq 1 ]]; then
    echo -e "${YELLOW}[dry-run]${RESET} $*"
  else
    "$@"
  fi
}

# ── Resolve repo and branch context ──────────────────────────────────────────
step "Resolving context"

if ! git rev-parse --is-inside-work-tree &>/dev/null; then
  err "Not inside a git repository. Run this script from within a git repo."
  exit 1
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "${REPO_ROOT}"

CURRENT_BRANCH="$(git branch --show-current)"
if [[ -z "$CURRENT_BRANCH" ]]; then
  err "Detached HEAD — checkout a branch before running this script."
  exit 1
fi

[[ -z "$BRANCH" ]] && BRANCH="$CURRENT_BRANCH"

# Resolve remote: prefer explicit arg, then tracked upstream, then "origin"
if [[ -z "$REMOTE" ]]; then
  TRACKED_REMOTE="$(git config --get "branch.${BRANCH}.remote" 2>/dev/null || true)"
  REMOTE="${TRACKED_REMOTE:-origin}"
fi

UPSTREAM_BRANCH="$(git rev-parse --abbrev-ref --symbolic-full-name "@{u}" 2>/dev/null \
  || echo "${REMOTE}/${BRANCH}")"

info "Repo root : ${REPO_ROOT}"
info "Branch    : ${BRANCH}"
info "Remote    : ${REMOTE}"
info "Upstream  : ${UPSTREAM_BRANCH}"
[[ $DRY_RUN -eq 1 ]] && warn "DRY-RUN mode — no git commands will be executed."

# ── Safety backup ────────────────────────────────────────────────────────────
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
PATCH_UNSTAGED="${BACKUP_DIR}/wip-unstaged-${BRANCH//\//-}-${TIMESTAMP}.patch"
PATCH_STAGED="${BACKUP_DIR}/wip-staged-${BRANCH//\//-}-${TIMESTAMP}.patch"
UNTRACKED_LIST="${BACKUP_DIR}/wip-untracked-${BRANCH//\//-}-${TIMESTAMP}.txt"

if [[ $BACKUP -eq 1 ]]; then
  step "Writing safety backups to ${BACKUP_DIR}"
  if [[ $DRY_RUN -eq 0 ]]; then
    mkdir -p "${BACKUP_DIR}"
    git diff                                      > "${PATCH_UNSTAGED}"
    git diff --staged                             > "${PATCH_STAGED}"
    git ls-files --others --exclude-standard      > "${UNTRACKED_LIST}"
    ok "Unstaged patch : ${PATCH_UNSTAGED}"
    ok "Staged patch   : ${PATCH_STAGED}"
    ok "Untracked list : ${UNTRACKED_LIST}"
  else
    echo -e "${YELLOW}[dry-run]${RESET} Would write patches to ${BACKUP_DIR}"
  fi
fi

# ── Fetch first (read-only, never fails with dirty tree) ─────────────────────
step "Fetching ${REMOTE}"
run git fetch "${REMOTE}"

# ── Check whether pull is actually needed ────────────────────────────────────
LOCAL_SHA="$(git rev-parse HEAD)"
REMOTE_SHA="$(git rev-parse "${UPSTREAM_BRANCH}" 2>/dev/null || echo "")"

if [[ -n "$REMOTE_SHA" && "$LOCAL_SHA" == "$REMOTE_SHA" ]]; then
  ok "Already up to date — nothing to pull."
  exit 0
fi

# ── Pull with rebase + autostash ─────────────────────────────────────────────
step "Pulling (rebase + autostash)"
info "Your local changes are temporarily shelved, rebased over, then restored."

PULL_OK=0
if [[ $DRY_RUN -eq 0 ]]; then
  if git pull --rebase --autostash "${REMOTE}" "${BRANCH}"; then
    PULL_OK=1
  fi
else
  echo -e "${YELLOW}[dry-run]${RESET} git pull --rebase --autostash ${REMOTE} ${BRANCH}"
  PULL_OK=1
fi

# ── Post-pull status ──────────────────────────────────────────────────────────
if [[ $PULL_OK -eq 1 ]]; then
  step "Result"
  if [[ $DRY_RUN -eq 0 ]]; then
    ok "Pull succeeded — your local changes have been restored."
    git log --oneline --decorate -n 5
    echo ""
    git status --short --branch
  fi
  exit 0
fi

# ── Conflict recovery guidance ───────────────────────────────────────────────
step "Conflict detected — follow these steps"
cat <<'GUIDE'

  The rebase paused due to a conflict. Your unstaged changes are safe in the
  autostash and will be re-applied after the conflict is resolved.

  1. See which files conflict:
       git status

  2. Open each conflicting file and resolve the <<<<<<<  >>>>>>>  markers.

  3. Mark each file resolved:
       git add <file1> <file2> ...

  4. Continue the rebase:
       git rebase --continue
     Repeat steps 1-4 until the rebase completes.

  5. If you want to abort and return to the state before the pull:
       git rebase --abort

  If the autostash re-apply itself causes a conflict after the rebase finishes:
  6. Resolve the re-applied stash conflicts the same way (git add → git commit).

  Safety backups written before the pull:
GUIDE

if [[ $BACKUP -eq 1 ]]; then
  echo "    Unstaged : ${PATCH_UNSTAGED}"
  echo "    Staged   : ${PATCH_STAGED}"
  echo "    Untracked: ${UNTRACKED_LIST}"
  echo ""
  echo "  To restore from backup patches manually:"
  echo "    git apply ${PATCH_UNSTAGED}"
  echo "    git apply --index ${PATCH_STAGED}"
fi

exit 1
