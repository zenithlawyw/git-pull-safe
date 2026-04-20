#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Pulls the latest state from the remote branch while preserving all local
    unstaged and staged changes.

.DESCRIPTION
    Uses "git pull --rebase --autostash" so your working-tree edits are
    temporarily shelved, the rebase is applied, and your changes are
    restored automatically.  Run from anywhere inside a git repository.

.PARAMETER Remote
    Remote name to pull from. Defaults to the tracked upstream remote, or
    "origin" if no upstream is configured.

.PARAMETER Branch
    Branch to pull. Defaults to the current local branch.

.PARAMETER BackupDir
    Directory where .patch backup files are written before the pull.
    Defaults to "$HOME\.git-pull-safe-backups".

.PARAMETER NoBackup
    Skip writing .patch backup files.

.PARAMETER DryRun
    Print every git command that would run without actually executing it.

.EXAMPLE
    git-pull-safe
    git-pull-safe -Remote origin -Branch main
    git-pull-safe -BackupDir C:\Temp\backups
    git-pull-safe -DryRun
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Remote    = "",
    [string]$Branch    = "",
    [string]$BackupDir = "",
    [switch]$NoBackup,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Colour helpers ─────────────────────────────────────────────────────────────
function Write-Step  ([string]$msg) { Write-Host "`n── $msg ──" -ForegroundColor White }
function Write-Info  ([string]$msg) { Write-Host "[info]  $msg" -ForegroundColor Cyan }
function Write-Ok    ([string]$msg) { Write-Host "[ok]    $msg" -ForegroundColor Green }
function Write-Warn  ([string]$msg) { Write-Host "[warn]  $msg" -ForegroundColor Yellow }
function Write-Err   ([string]$msg) { Write-Host "[error] $msg" -ForegroundColor Red }
function Write-DryRun([string]$msg) { Write-Host "[dry-run] $msg" -ForegroundColor Yellow }

# ── Dry-run wrapper ────────────────────────────────────────────────────────────
function Invoke-Git {
    param([string[]]$Args)
    if ($DryRun) {
        Write-DryRun "git $($Args -join ' ')"
    } else {
        & git @Args
        if ($LASTEXITCODE -ne 0) { throw "git $($Args -join ' ') exited with code $LASTEXITCODE" }
    }
}

# ── Resolve repo root ──────────────────────────────────────────────────────────
Write-Step "Resolving context"

$repoRoot = & git rev-parse --show-toplevel 2>$null
if ($LASTEXITCODE -ne 0 -or -not $repoRoot) {
    Write-Err "Not inside a git repository. Run this script from within a git repo."
    exit 1
}
Set-Location $repoRoot

# ── Current branch ────────────────────────────────────────────────────────────
$currentBranch = & git branch --show-current
if (-not $currentBranch) {
    Write-Err "Detached HEAD — checkout a branch before running this script."
    exit 1
}
if (-not $Branch) { $Branch = $currentBranch }

# ── Remote resolution ─────────────────────────────────────────────────────────
if (-not $Remote) {
    $trackedRemote = & git config --get "branch.$Branch.remote" 2>$null
    $Remote = if ($trackedRemote) { $trackedRemote } else { "origin" }
}

$upstreamBranch = & git rev-parse --abbrev-ref --symbolic-full-name "@{u}" 2>$null
if (-not $upstreamBranch) { $upstreamBranch = "$Remote/$Branch" }

Write-Info "Repo root : $repoRoot"
Write-Info "Branch    : $Branch"
Write-Info "Remote    : $Remote"
Write-Info "Upstream  : $upstreamBranch"
if ($DryRun) { Write-Warn "DRY-RUN mode — no git commands will be executed." }

# ── Safety backup ─────────────────────────────────────────────────────────────
if (-not $BackupDir) { $BackupDir = Join-Path $HOME ".git-pull-safe-backups" }
$timestamp      = Get-Date -Format "yyyyMMdd-HHmmss"
$safeBranch     = $Branch -replace '[/\\]', '-'
$patchUnstaged  = Join-Path $BackupDir "wip-unstaged-$safeBranch-$timestamp.patch"
$patchStaged    = Join-Path $BackupDir "wip-staged-$safeBranch-$timestamp.patch"
$untrackedList  = Join-Path $BackupDir "wip-untracked-$safeBranch-$timestamp.txt"

if (-not $NoBackup) {
    Write-Step "Writing safety backups to $BackupDir"
    if ($DryRun) {
        Write-DryRun "Would write patches to $BackupDir"
    } else {
        if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir | Out-Null }
        & git diff                               | Set-Content -Encoding UTF8 $patchUnstaged
        & git diff --staged                      | Set-Content -Encoding UTF8 $patchStaged
        & git ls-files --others --exclude-standard | Set-Content -Encoding UTF8 $untrackedList
        Write-Ok "Unstaged patch : $patchUnstaged"
        Write-Ok "Staged patch   : $patchStaged"
        Write-Ok "Untracked list : $untrackedList"
    }
}

# ── Fetch first ───────────────────────────────────────────────────────────────
Write-Step "Fetching $Remote"
Invoke-Git "fetch", $Remote

# ── Already up to date? ───────────────────────────────────────────────────────
$localSha  = & git rev-parse HEAD
$remoteSha = & git rev-parse $upstreamBranch 2>$null
if ($remoteSha -and $localSha -eq $remoteSha) {
    Write-Ok "Already up to date — nothing to pull."
    exit 0
}

# ── Pull ──────────────────────────────────────────────────────────────────────
Write-Step "Pulling (rebase + autostash)"
Write-Info "Your local changes are temporarily shelved, rebased over, then restored."

$pullOk = $true
if ($DryRun) {
    Write-DryRun "git pull --rebase --autostash $Remote $Branch"
} else {
    & git pull --rebase --autostash $Remote $Branch
    if ($LASTEXITCODE -ne 0) { $pullOk = $false }
}

# ── Success ───────────────────────────────────────────────────────────────────
if ($pullOk) {
    Write-Step "Result"
    if (-not $DryRun) {
        Write-Ok "Pull succeeded — your local changes have been restored."
        & git log --oneline --decorate -n 5
        Write-Host ""
        & git status --short --branch
    }
    exit 0
}

# ── Conflict guidance ─────────────────────────────────────────────────────────
Write-Step "Conflict detected — follow these steps"
Write-Host @"

  The rebase paused due to a conflict. Your unstaged changes are safe in the
  autostash and will be re-applied after the conflict is resolved.

  1. See which files conflict:
       git status

  2. Open each conflicting file and resolve the <<<<<<< / >>>>>>> markers.

  3. Mark each file resolved:
       git add <file1> <file2> ...

  4. Continue the rebase:
       git rebase --continue
     Repeat steps 1-4 until the rebase completes.

  5. To abort and return to the pre-pull state:
       git rebase --abort

  If the autostash re-apply causes a conflict after the rebase finishes:
  6. Resolve those files the same way (git add then git commit).

"@

if (-not $NoBackup) {
    Write-Host "  Safety backups written before the pull:"
    Write-Host "    Unstaged : $patchUnstaged"
    Write-Host "    Staged   : $patchStaged"
    Write-Host "    Untracked: $untrackedList"
    Write-Host ""
    Write-Host "  To restore from backup patches manually:"
    Write-Host "    git apply `"$patchUnstaged`""
    Write-Host "    git apply --index `"$patchStaged`""
}

exit 1
