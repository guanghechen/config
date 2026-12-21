# CODEX_HOME is the codex worktree, and the installer below writes under it, so
# the worktree must be in place first.
$repomain = Join-Path $env:USERPROFILE ".config\guanghechen"
$codexHome = $env:CODEX_HOME
if ([string]::IsNullOrWhiteSpace($codexHome)) {
  throw "[setup codex] CODEX_HOME is not configured."
}

if (-not (Test-Path -LiteralPath (Join-Path $codexHome ".git"))) {
  if (Test-Path -LiteralPath $codexHome) {
    throw "[setup codex] path exists but is not a Git worktree: $codexHome"
  }
  Write-Host "adding the codex worktree..." -ForegroundColor Cyan
  git -C $repomain worktree add $codexHome codex
  if ($LASTEXITCODE -ne 0) {
    throw "[setup codex] failed to add the codex worktree at $codexHome (exit code: $LASTEXITCODE)."
  }
}

# Fast-forward after an add too: a local codex branch that outlived its worktree
# may lag behind origin.
Write-Host "fast-forwarding the codex worktree..." -ForegroundColor Cyan
git -C $codexHome pull --ff-only origin codex
if ($LASTEXITCODE -ne 0) {
  throw "[setup codex] failed to fast-forward $codexHome (exit code: $LASTEXITCODE)."
}

# config.toml is ignored by the worktree and generated from config.shared.toml by
# its on.synced hook in the worktree manifest; Codex must not start without it.
Write-Host "syncing the codex config..." -ForegroundColor Cyan
node (Join-Path $codexHome "script\cli\sync.mjs")
if ($LASTEXITCODE -ne 0) {
  throw "[setup codex] failed to sync the codex config (exit code: $LASTEXITCODE)."
}

Write-Host "installing or updating Codex..." -ForegroundColor Cyan
$codexNonInteractive = $env:CODEX_NON_INTERACTIVE
try {
  $env:CODEX_NON_INTERACTIVE = "1"
  irm https://chatgpt.com/codex/install.ps1 | iex
} finally {
  if ($null -eq $codexNonInteractive) {
    Remove-Item Env:CODEX_NON_INTERACTIVE -ErrorAction SilentlyContinue
  } else {
    $env:CODEX_NON_INTERACTIVE = $codexNonInteractive
  }
}
