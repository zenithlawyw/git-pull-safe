# git-pull-safe

Pull the latest remote state into any branch **without losing unstaged or staged local changes**.

## Why

`git pull` on a dirty working tree often fails or silently discards work.  
This script wraps `git pull --rebase --autostash` with safety backups, clear conflict guidance, and early-exit checks so the operation is always recoverable.

## Files

| File | Platform |
|---|---|
| `git-pull-safe.sh` | macOS / Linux / WSL |
| `git-pull-safe.ps1` | Windows (PowerShell 5.1+) |

## Install

**macOS / Linux**

```bash
# Symlink into any directory on $PATH (picks up future edits automatically)
ln -s /path/to/scripts/git-pull-safe.sh /usr/local/bin/git-pull-safe
chmod +x /usr/local/bin/git-pull-safe
```

**Windows (PowerShell)**

```powershell
# One-time execution policy (current user only)
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

# Copy to a directory on $env:PATH
Copy-Item scripts\git-pull-safe.ps1 C:\Tools\bin\git-pull-safe.ps1
```

## Usage

Run from **anywhere inside** a git repository — the repo root is resolved automatically.

```bash
# Bash / zsh
git-pull-safe                                      # auto-detect branch and remote
git-pull-safe --remote origin --branch main        # explicit
git-pull-safe --backup-dir ~/my-patches            # custom backup location
git-pull-safe --no-backup                          # skip patch files
git-pull-safe --dry-run                            # preview without executing
```

```powershell
# PowerShell
git-pull-safe
git-pull-safe -Remote origin -Branch main
git-pull-safe -BackupDir C:\Temp\backups
git-pull-safe -NoBackup
git-pull-safe -DryRun
```

## What it does

1. Detects the current branch and upstream remote automatically.
2. Writes `.patch` backup files to `~/.git-pull-safe-backups/` before touching anything.
3. Runs `git fetch` (read-only, safe on a dirty tree).
4. Exits early if already up to date.
5. Runs `git pull --rebase --autostash` — your changes are shelved, the rebase is applied, and your changes are restored.
6. On conflict, prints the exact `git add` / `git rebase --continue` / `git rebase --abort` steps.

## Conflict recovery

```bash
git status                        # identify conflicting files
# edit files to resolve <<<<<<< markers
git add <resolved-file>
git rebase --continue             # repeat until clean
# or abort entirely:
git rebase --abort
```

Restore from backups manually if needed:

```bash
git apply ~/.git-pull-safe-backups/wip-unstaged-<branch>-<timestamp>.patch
git apply --index ~/.git-pull-safe-backups/wip-staged-<branch>-<timestamp>.patch
```
