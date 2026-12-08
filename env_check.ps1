# Environment check for building Observer.tipa
# ASCII only + written as UTF-8 BOM: safe for Windows PowerShell 5.1

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root
$report = Join-Path $root 'env_report.txt'
$lines = New-Object System.Collections.Generic.List[string]

function Add-Line($t) {
    Write-Host $t
    $lines.Add($t) | Out-Null
}

function Test-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue
    if ($c) { Add-Line ("[ok]   {0,-8} {1}" -f $name, $c.Source); return $true }
    Add-Line ("[miss] {0,-8} not found" -f $name)
    return $false
}

function Test-Port($hostName, $port) {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($hostName, $port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(3000, $false)
        if ($ok -and $client.Connected) {
            $client.EndConnect($iar)
            $client.Close()
            Add-Line ("[net]  {0,-28}:{1} reachable" -f $hostName, $port)
            return $true
        }
        $client.Close()
        Add-Line ("[net]  {0,-28}:{1} TIMEOUT / blocked" -f $hostName, $port)
        return $false
    } catch {
        Add-Line ("[net]  {0,-28}:{1} FAIL {2}" -f $hostName, $port, $_.Exception.Message)
        return $false
    }
}

Add-Line "=== Observer build environment ==="
Add-Line ("time      : " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Add-Line ("os        : " + [Environment]::OSVersion.VersionString)
Add-Line ("pwsh      : " + $PSVersionTable.PSVersion.ToString())
Add-Line ("cwd       : " + (Get-Location).Path)
Add-Line ("tipa tools: " + (Test-Path (Join-Path $root 'pack_tipa.py')))
Add-Line ""

Add-Line "--- tools ---"
$hasGit = Test-Tool 'git'
$hasGh = Test-Tool 'gh'
$hasWinget = Test-Tool 'winget'
$hasPy = Test-Tool 'python'
Add-Line ""

Add-Line "--- network (this decides which build route works) ---"
$gh = Test-Port 'github.com' 443
$api = Test-Port 'api.github.com' 443
$azure = Test-Port 'dev.azure.com' 443
$gitee = Test-Port 'gitee.com' 443
Add-Line ""

Add-Line "--- verdict ---"
if ($gh -and $api) {
    Add-Line "GitHub OK -> run build_in_cloud.cmd"
} elseif ($azure) {
    Add-Line "GitHub blocked, Azure DevOps OK -> use azure-pipelines.yml route"
} else {
    Add-Line "Both blocked -> borrow a Mac, or set a proxy and retry"
}
if (-not $hasWinget) {
    Add-Line "winget missing: install Git/gh manually, or use the web-upload route"
}

$lines | Set-Content -Path $report -Encoding UTF8
Add-Line ""
Add-Line "report saved: $report"
Read-Host 'press enter to exit'
