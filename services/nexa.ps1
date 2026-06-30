# services/nexa.ps1
# Nexa SDK indítása Windows-on (NPU-gyorsított, OpenAI-kompatibilis a 18181 porton).
# A WSL-es Nexa-t a wsl/cleanup-wsl-nexa.sh távolítja el.
#
# FONTOS: a Nexa CLI a NEXA_DATADIR env változót használja (nem NEXA_MODELS_DIR-t),
# és a --data-dir CLI flag is támogatott. Az itt megadott base alatt a
# <base>/NexaAI/<model_name>/ szerkezetben vannak a letöltött modellek.

. "$PSScriptRoot\..\lib\common.ps1"
$root = Get-AiCoreRoot
Import-DotEnv -Path "$root\config\.env" | Out-Null

$nexaPort      = if ($env:NEXA_PORT)      { [int]$env:NEXA_PORT } else { 18181 }
# NEXA_DATADIR az új, helyes név. NEXA_MODELS_DIR backward compat.
$nexaDataDir   = if ($env:NEXA_DATADIR)     { $env:NEXA_DATADIR }
                 elseif ($env:NEXA_MODELS_DIR) { $env:NEXA_MODELS_DIR }
                 else { 'E:\models-nexa' }
$nexaModel     = $env:NEXA_DEFAULT_MODEL  # üres lehet

function Resolve-NexaExe {
    $cmd = (Get-Command nexa -ErrorAction SilentlyContinue).Source
    if ($cmd) { return $cmd }
    $candidates = @(
        "$env:LOCALAPPDATA\Nexa CLI\nexa.exe",
        "$env:LOCALAPPDATA\Programs\Nexa\nexa.exe",
        "$env:LOCALAPPDATA\Nexa\nexa.exe",
        "$env:ProgramFiles\Nexa\nexa.exe",
        "C:\Program Files\Nexa\nexa.exe"
    )
    return ($candidates | Where-Object { Test-Path $_ } | Select-Object -First 1)
}

function Start-Nexa {
    Write-Step 'Nexa SDK indítása (NPU)'

    if (Test-Port -Hostname '127.0.0.1' -Port $nexaPort -TimeoutMs 500) {
        Write-OK "Nexa már fut (port $nexaPort)."
        return $true
    }

    $exe = Resolve-NexaExe
    if (-not $exe) {
        Write-Err 'Nexa CLI nincs a PATH-on és a szokásos helyeken sem található.'
        Write-Info 'Telepítés: https://docs.nexa.ai/sdk/install'
        return $false
    }
    Write-Info "nexa exe:  $exe"

    # Data dir létrehozása ha kell
    if (-not (Test-Path $nexaDataDir)) {
        Write-Warn "$nexaDataDir nem létezik — létrehozás..."
        New-Item -ItemType Directory -Path $nexaDataDir -Force | Out-Null
    }

    # NEXA_DATADIR + NEXA_HOST env változók — ezeket a Nexa CLI olvassa
    $env:NEXA_DATADIR = $nexaDataDir
    $env:NEXA_HOST    = "0.0.0.0:$nexaPort"

    # Modell kiválasztása
    if ([string]::IsNullOrWhiteSpace($nexaModel)) {
        Write-Info 'NEXA_DEFAULT_MODEL nincs beállítva — elérhető modellek listázása...'
        try {
            $listOut = & $exe list 2>&1 | Out-String
            Write-Host $listOut
        } catch {
            Write-Warn "nexa list sikertelen: $_"
        }
        Write-Warn 'Nem indítok Nexa szervert default modell nélkül.'
        Write-Info 'Setup: .\ai-core.ps1 setup   vagy   .\ai-core.ps1 nexa-pull <model>'
        return $false
    }

    Write-Info "data dir:  $nexaDataDir"
    Write-Info "modell:    $nexaModel"
    Write-Info "host:      0.0.0.0:$nexaPort"

    # nexa serve <model> --host 0.0.0.0:18181 --data-dir <path>
    # FONTOS: nincs --port flag, csak --host host:port formátumban.
    $argList = @(
        'serve',
        $nexaModel,
        '--host', "0.0.0.0:$nexaPort",
        '--data-dir', $nexaDataDir
    )
    $proc = Start-Process -FilePath $exe -ArgumentList $argList `
        -WindowStyle Hidden `
        -PassThru `
        -RedirectStandardOutput "$env:TEMP\ai-core-nexa.out.log" `
        -RedirectStandardError  "$env:TEMP\ai-core-nexa.err.log"

    Write-Info "PID: $($proc.Id)"

    # Az NPU-s modellek 10-20 mp alatt töltődnek (3-4B paraméter)
    if (Wait-Port -Hostname '127.0.0.1' -Port $nexaPort -TimeoutSec 90 -ServiceName 'Nexa') {
        Write-OK "Nexa él: http://localhost:$nexaPort/v1"

        # Lekérdezzük a tényleges modell-azonosítót, amit a litellm yaml-nek használnia kell
        try {
            $models = Invoke-RestMethod -Uri "http://127.0.0.1:$nexaPort/v1/models" -TimeoutSec 5 -ErrorAction Stop
            if ($models.data) {
                Write-Info "Nexa által szolgáltatott modellek:"
                foreach ($m in $models.data) {
                    Write-Info "  - $($m.id)"
                }
                Write-Info "(ezt a nevet add meg a litellm.yaml nexa-local entry-jében: model: openai/<id>)"
            }
        } catch {
            Write-Warn "Nem sikerült lekérdezni a /v1/models végpontot: $_"
        }
        return $true
    }

    if ($proc.HasExited) {
        Write-Err "Nexa folyamat kilépett (exit code $($proc.ExitCode))."
        Write-Info "Stderr: $env:TEMP\ai-core-nexa.err.log"
        Write-Host '── stderr utolsó 20 sor ──' -ForegroundColor DarkGray
        if (Test-Path "$env:TEMP\ai-core-nexa.err.log") {
            Get-Content "$env:TEMP\ai-core-nexa.err.log" -Tail 20 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        }
    } else {
        Write-Err 'Nexa nem nyitott portot időben (még folyamatban vagy modell-letöltés van).'
    }
    return $false
}

function Stop-Nexa {
    Write-Step 'Nexa leállítása'
    $stopped = $false
    foreach ($n in @('nexa', 'nexa-cli')) {
        if (Stop-NamedProcess -Name $n) { $stopped = $true }
    }
    if ($stopped) { Write-OK 'Nexa leállítva.' } else { Write-Info 'Nexa nem futott.' }
}

function Invoke-NexaPull {
    param([string]$Model)
    $exe = Resolve-NexaExe
    if (-not $exe) { Write-Err 'Nexa nincs telepítve.'; return }
    $env:NEXA_DATADIR = $nexaDataDir
    Write-Step "Nexa modell letöltése: $Model"
    & $exe pull $Model
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0) {
        switch ($args[0]) {
            'stop' { Stop-Nexa }
            'pull' { if ($args.Count -ge 2) { Invoke-NexaPull -Model $args[1] } else { Write-Err 'Használat: nexa.ps1 pull <model>' } }
            default { Start-Nexa }
        }
    } else {
        Start-Nexa
    }
}
