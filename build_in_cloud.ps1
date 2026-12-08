# Build Observer .tipa on GitHub Actions (macOS runner)
# ASCII only - avoids PowerShell 5.1 codepage problems.

$ErrorActionPreference = 'Continue'
Start-Transcript -Path (Join-Path $PSScriptRoot 'build_in_cloud.log') -Append | Out-Null
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

function Refresh-Path {
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$m;$u"
}

function Ensure-Tool {
    param([string]$exe, [string]$wingetId)
    $c = Get-Command $exe -ErrorAction SilentlyContinue
    if ($c) { return $true }
    Write-Host "[install] $exe not found, installing $wingetId ..." -ForegroundColor Yellow
    winget install --id $wingetId -e --source winget --accept-package-agreements --accept-source-agreements
    Refresh-Path
    $c = Get-Command $exe -ErrorAction SilentlyContinue
    if ($c) { return $true }
    Write-Host "[error] $exe still missing. Reopen this window and run again." -ForegroundColor Red
    return $false
}

Write-Host "=== Observer: build on GitHub Actions ===" -ForegroundColor Cyan
Write-Host "project: $root"

if (-not (Ensure-Tool 'git' 'Git.Git')) { Read-Host 'press enter'; exit 1 }
if (-not (Ensure-Tool 'gh' 'GitHub.cli')) { Read-Host 'press enter'; exit 1 }

# 1) local repo
if (Test-Path (Join-Path $root '.git')) {
    Write-Host '[1/4] git repo already exists'
} else {
    Write-Host '[1/4] git init'
    git init
    git branch -M main
}

# 2) commit
Write-Host '[2/4] commit'
git add -A
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
git -c user.name=observer -c user.email=observer@local commit -m "observer: $stamp"

# 3) auth
$status = (gh auth status 2>&1 | Out-String)
if ($status -match 'Logged in') {
    Write-Host '[3/4] GitHub already logged in'
} else {
    Write-Host '[3/4] login to GitHub (browser will open)' -ForegroundColor Yellow
    gh auth login --hostname github.com --git-protocol https --web
}

# 4) create repo and push
$remotes = (git remote 2>&1 | Out-String)
if ($remotes.Trim().Length -eq 0) {
    Write-Host '[4/4] create private repo and push'
    gh repo create observer --private --source=. --remote=origin --push
} else {
    Write-Host '[4/4] push to existing remote'
    git push -u origin main
}

$url = (gh repo view --json url -q .url)
Write-Host ''
Write-Host "repo: $url" -ForegroundColor Green
Write-Host 'wait ~3 min, then download Artifacts -> Observer-tipa' -ForegroundColor Green
Write-Host "$url/actions"
Start-Process "$url/actions"
Stop-Transcript | Out-Null
Read-Host 'press enter to exit'
