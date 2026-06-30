# services/geniex.ps1
# GenieX SDK indítása Windows-on (NPU-gyorsított, OpenAI-kompatibilis a 18181 porton).
# A WSL-es GenieX-t a wsl/cleanup-wsl-geniex.sh távolítja el.
#
# FONTOS: a GenieX CLI a GENIEX_DATADIR env változót használja (nem GENIEX_MODELS_DIR-t),
# és a --data-dir CLI flag is támogatott. Az itt megadott base alatt a
# <base>/GenieXAI/<model_name>/ szerkezetben vannak a letöltött modellek.

. "$PSScriptRoot\..\lib\common.ps1"
$root = Get-AiCoreRoot
Import-DotEnv -Path "$root\config\.env" | Out-Null

$geniexPort      = if ($env:GENIEX_PORT)      { [int]$env:GENIEX_PORT } else { 18181 }
# GENIEX_DATADIR az új, helyes név. GENIEX_MODELS_DIR backward compat.
$geniexDataDir   = if ($env:GENIEX_DATADIR)     { $env:GENIEX_DATADIR }
                 elseif ($env:GENIEX_MODELS_DIR) { $env:GENIEX_MODELS_DIR }
                 else { 'E:\models-geniex' }
$geniexModel     = $env:GENIEX_DEFAULT_MODEL  # üres lehet

function Resolve-GenieXExe {
    $cmd = (Get-Command geniex -ErrorAction SilentlyContinue).Source
    if ($cmd) { return $cmd }
    $candidates = @(
        "$env:LOCALAPPDATA\GenieX CLI\geniex.exe",
        "$env:LOCALAPPDATA\Programs\GenieX\geniex.exe",
        "$env:LOCALAPPDATA\GenieX\geniex.exe",
        "$env:ProgramFiles\GenieX\geniex.exe",
        "C:\Program Files\GenieX\geniex.exe"
    )
    return ($candidates | Where-Object { Test-Path $_ } | Select-Object -First 1)
}

function Start-GenieX {
    Write-Step 'GenieX SDK indítása (NPU)'

    if (Test-Port -Hostname '127.0.0.1' -Port $geniexPort -TimeoutMs 500) {
        Write-OK "GenieX már fut (port $geniexPort)."
        return $true
    }

    $exe = Resolve-GenieXExe
    if (-not $exe) {
        Write-Err 'GenieX CLI nincs a PATH-on és a szokásos helyeken sem található.'
        Write-Info 'Telepítés: https://docs.geniex.ai/sdk/install'
        return $false
    }
    Write-Info "geniex exe:  $exe"

    # Data dir létrehozása ha kell
    if (-not (Test-Path $geniexDataDir)) {
        Write-Warn "$geniexDataDir nem létezik — létrehozás..."
        New-Item -ItemType Directory -Path $geniexDataDir -Force | Out-Null
    }

    # GENIEX_DATADIR + GENIEX_HOST env változók — ezeket a GenieX CLI olvassa
    $env:GENIEX_DATADIR = $geniexDataDir
    $env:GENIEX_HOST    = "0.0.0.0:$geniexPort"

    # Modell kiválasztása
    if ([string]::IsNullOrWhiteSpace($geniexModel)) {
        Write-Info 'GENIEX_DEFAULT_MODEL nincs beállítva — elérhető modellek listázása...'
        try {
            $listOut = & $exe list 2>&1 | Out-String
            Write-Host $listOut
        } catch {
            Write-Warn "geniex list sikertelen: $_"
        }
        Write-Warn 'Nem indítok GenieX szervert default modell nélkül.'
        Write-Info 'Setup: .\ai-core.ps1 setup   vagy   .\ai-core.ps1 geniex-pull <model>'
        return $false
    }

    Write-Info "data dir:  $geniexDataDir"
    Write-Info "modell:    $geniexModel"
    Write-Info "host:      0.0.0.0:$geniexPort"

    # geniex serve <model> --host 0.0.0.0:18181 --data-dir <path>
    # FONTOS: nincs --port flag, csak --host host:port formátumban.
    $argList = @(
        'serve',
        $geniexModel,
        '--host', "0.0.0.0:$geniexPort",
        '--data-dir', $geniexDataDir
    )
    $proc = Start-Process -FilePath $exe -ArgumentList $argList `
        -WindowStyle Hidden `
        -PassThru `
        -RedirectStandardOutput "$env:TEMP\ai-core-geniex.out.log" `
        -RedirectStandardError  "$env:TEMP\ai-core-geniex.err.log"

    Write-Info "PID: $($proc.Id)"

    # Az NPU-s modellek 10-20 mp alatt töltődnek (3-4B paraméter)
    if (Wait-Port -Hostname '127.0.0.1' -Port $geniexPort -TimeoutSec 90 -ServiceName 'GenieX') {
        Write-OK "GenieX él: http://localhost:$geniexPort/v1"

        # Lekérdezzük a tényleges modell-azonosítót, amit a litellm yaml-nek használnia kell
        try {
            $models = Invoke-RestMethod -Uri "http://127.0.0.1:$geniexPort/v1/models" -TimeoutSec 5 -ErrorAction Stop
            if ($models.data) {
                Write-Info "GenieX által szolgáltatott modellek:"
                foreach ($m in $models.data) {
                    Write-Info "  - $($m.id)"
                }
                Write-Info "(ezt a nevet add meg a litellm.yaml geniex-local entry-jében: model: openai/<id>)"
            }
        } catch {
            Write-Warn "Nem sikerült lekérdezni a /v1/models végpontot: $_"
        }
        return $true
    }

    if ($proc.HasExited) {
        Write-Err "GenieX folyamat kilépett (exit code $($proc.ExitCode))."
        Write-Info "Stderr: $env:TEMP\ai-core-geniex.err.log"
        Write-Host '── stderr utolsó 20 sor ──' -ForegroundColor DarkGray
        if (Test-Path "$env:TEMP\ai-core-geniex.err.log") {
            Get-Content "$env:TEMP\ai-core-geniex.err.log" -Tail 20 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        }
    } else {
        Write-Err 'GenieX nem nyitott portot időben (még folyamatban vagy modell-letöltés van).'
    }
    return $false
}

function Stop-GenieX {
    Write-Step 'GenieX leállítása'
    $stopped = $false
    foreach ($n in @('geniex', 'geniex-cli')) {
        if (Stop-NamedProcess -Name $n) { $stopped = $true }
    }
    if ($stopped) { Write-OK 'GenieX leállítva.' } else { Write-Info 'GenieX nem futott.' }
}

function Invoke-GenieXPull {
    param([string]$Model)
    $exe = Resolve-GenieXExe
    if (-not $exe) { Write-Err 'GenieX nincs telepítve.'; return }
    $env:GENIEX_DATADIR = $geniexDataDir
    Write-Step "GenieX modell letöltése: $Model"
    & $exe pull $Model
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0) {
        switch ($args[0]) {
            'stop' { Stop-GenieX }
            'pull' { if ($args.Count -ge 2) { Invoke-GenieXPull -Model $args[1] } else { Write-Err 'Használat: geniex.ps1 pull <model>' } }
            default { Start-GenieX }
        }
    } else {
        Start-GenieX
    }
}
