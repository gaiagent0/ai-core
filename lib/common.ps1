# lib/common.ps1
# Közös segédfüggvények az ai-core scripthez
# PowerShell 5.1 kompatibilis

Set-StrictMode -Version 2.0

# Színes kimenet — magyar üzenetekhez
function Write-OK     { param($Msg) Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Warn   { param($Msg) Write-Host "[FIGY] $Msg" -ForegroundColor Yellow }
function Write-Err    { param($Msg) Write-Host "[HIBA] $Msg" -ForegroundColor Red }
function Write-Info   { param($Msg) Write-Host "[INFO] $Msg" -ForegroundColor Cyan }
function Write-Step   { param($Msg) Write-Host "`n=== $Msg ===" -ForegroundColor Magenta }

# Port nyitva van-e (TCP connect teszt) — $Hostname mert $Host read-only
# WSL2 NAT portforward csak IPv4-en megy, ezért 'localhost' helyett 127.0.0.1
# kell — különben a TcpClient ::1-re próbál először és timeout-ol.
function Test-Port {
    param(
        [string]$Hostname = '127.0.0.1',
        [int]$Port,
        [int]$TimeoutMs = 2000
    )
    # 'localhost' -> 127.0.0.1 — kritikus a WSL-portforwarded szolgáltatásokhoz
    if ($Hostname -eq 'localhost') { $Hostname = '127.0.0.1' }

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($Hostname, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
        if ($ok -and $client.Connected) {
            $client.EndConnect($iar) | Out-Null
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

# Port LISTENING egy adott PID alatt — Get-NetTCPConnection a netstat-string
# parsing helyett. Type-safe .LocalPort property, semmi PS unrolling ambiguity.
function Get-ProcessListenPorts {
    param([int]$ProcessId)
    try {
        $conns = Get-NetTCPConnection -OwningProcess $ProcessId -State Listen -ErrorAction SilentlyContinue
        if (-not $conns) { return @() }
        return @($conns | ForEach-Object { [int]$_.LocalPort } | Sort-Object -Unique)
    } catch {
        return @()
    }
}

# Várakozás amíg a port nyitva nem lesz
function Wait-Port {
    param(
        [string]$Hostname = 'localhost',
        [int]$Port,
        [int]$TimeoutSec = 30,
        [string]$ServiceName = 'service'
    )
    $start = Get-Date
    while (((Get-Date) - $start).TotalSeconds -lt $TimeoutSec) {
        if (Test-Port -Hostname $Hostname -Port $Port -TimeoutMs 500) {
            return $true
        }
        Start-Sleep -Milliseconds 500
    }
    Write-Warn "$ServiceName nem nyitotta meg a $Port portot $TimeoutSec mp alatt."
    return $false
}

# .env loader — a config\.env betöltése process scope-ba
function Import-DotEnv {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return @{} }
    $map = @{}
    Get-Content -LiteralPath $Path -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith('#')) { return }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { return }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim().Trim('"').Trim("'")
        Set-Item -LiteralPath "Env:$k" -Value $v -ErrorAction SilentlyContinue
        $map[$k] = $v
    }
    return $map
}

# UTF-8 BOM nélküli írás (yaml/sh/env-hez kötelező)
function Write-FileUtf8NoBom {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$Content,
        [switch]$Lf
    )
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if ($Lf) { $Content = $Content -replace "`r`n", "`n" }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8)
}

# Windows -> WSL útvonal konverzió: C:\AI\... -> /mnt/c/AI/...
function ConvertTo-WslPath {
    param([string]$WindowsPath)
    $p = $WindowsPath -replace '\\','/'
    if ($p -match '^([A-Za-z]):/(.*)$') {
        return "/mnt/$($Matches[1].ToLower())/$($Matches[2])"
    }
    return $p
}

# Process keresés név szerint, élő-e
function Get-RunningProcess {
    param([string]$Name)
    return Get-Process -Name $Name -ErrorAction SilentlyContinue
}

# Folyamat leállítása név szerint, csendben
function Stop-NamedProcess {
    param([string]$Name)
    $p = Get-Process -Name $Name -ErrorAction SilentlyContinue
    if ($p) {
        $p | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        return $true
    }
    return $false
}

# Project root meghatározása ($PSScriptRoot lib/ alatt van)
function Get-AiCoreRoot {
    return (Split-Path -Parent $PSScriptRoot)
}
