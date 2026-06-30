# services/genie.ps1
# GenieAPIService (NPU, Hexagon v73) indítás — bundle config közvetlen használat,
# runtime port detektálás, QAIRT bin path PATH-ra adás.
#
# A GenieAPIService.exe (v2.1.4 / Genie Library 1.14.0) flag-ek:
#   -c <config_file>   kötelező
#   -p <port>          a HTTP szerver portja
#   -l                 modell betöltés indításkor (preload)
#   -d <loglevel>      1=Error 2=Warning 3=Info 4=Debug 5=Verbose
#
# A Qualcomm AI Hub bundle-ek tartalmaznak egy kész config.json-t a
# bundle könyvtárban, ami relatív path-okkal hivatkozik a context bin-ekre
# és a tokenizer-re. A scriptünk ezt használja közvetlenül, ha létezik —
# nem kell külön template-et kitöltögetni.

. "$PSScriptRoot\..\lib\common.ps1"
$root = Get-AiCoreRoot
Import-DotEnv -Path "$root\config\.env" | Out-Null

$genieExe        = if ($env:GENIE_EXE)         { $env:GENIE_EXE }         else { 'C:\AI\apps\GenieAPIService_cpp\GenieAPIService.exe' }
$genieModel      = if ($env:GENIE_MODEL_NAME)  { $env:GENIE_MODEL_NAME }  else { 'llama3.1-8b-8380-qnn2.38' }
$qnnBackend      = if ($env:GENIE_QNN_BACKEND) { $env:GENIE_QNN_BACKEND } else { 'htp_user' }
$adspLibPath     = if ($env:GENIE_ADSP_LIBRARY_PATH) { $env:GENIE_ADSP_LIBRARY_PATH } else { 'C:\Qualcomm\Hexagon_SDK\6.5.0.1\ipc\fastrpc\remote\ship\win_x86' }
$expectedPort    = if ($env:GENIE_PORT)        { [int]$env:GENIE_PORT }   else { 8912 }
# QAIRT bin path — a QnnHtp.dll, QnnSystem.dll-ek itt vannak ARM64-en
$qairtBinPath    = if ($env:GENIE_QAIRT_BIN)   { $env:GENIE_QAIRT_BIN }   else { 'C:\Qualcomm\AIStack\QAIRT\2.45.40.260406\bin\arm64x-windows-msvc' }
# Genie config — a bundle saját config.json-ja
$genieConfigPath = if ($env:GENIE_CONFIG)      { $env:GENIE_CONFIG }      else { "$root\config\genie_config.json" }
$genieBundleDir  = if ($env:GENIE_BUNDLE_DIR)  { $env:GENIE_BUNDLE_DIR }  else { "E:\models\genie\$genieModel" }
$portFile        = "$root\config\.runtime-genie-port"

function Start-Genie {
    Write-Step 'GenieAPIService indítása (NPU)'

    # Már fut-e?
    $existing = Get-RunningProcess -Name 'GenieAPIService'
    if ($existing) {
        $ports = @(Get-ProcessListenPorts -ProcessId $existing.Id)
        if ($ports.Count -gt 0) {
            $p = $ports[0]
            Write-OK "Genie már fut (PID $($existing.Id), port $p)."
            Set-Content -LiteralPath $portFile -Value $p -Encoding ASCII
            return $true
        } else {
            Write-Warn "GenieAPIService fut (PID $($existing.Id)) de nincs LISTENING portja — leállítás és újraindítás."
            $existing | Stop-Process -Force
            Start-Sleep -Seconds 2
        }
    }

    if (-not (Test-Path $genieExe)) {
        Write-Err "Nem található: $genieExe"
        Write-Info 'Állítsd be a config\.env-ben a GENIE_EXE útvonalat.'
        return $false
    }

    # Config fájl resolution — három forrást próbálunk sorrendben:
    #   1. Az ai-core/config/genie_config.json (saját szerkesztett)
    #   2. A bundle saját config.json-ja (E:\models\genie\<model>\config.json) — ez az alapeset
    $effectiveConfig = $null
    if (Test-Path $genieConfigPath) {
        $effectiveConfig = $genieConfigPath
        Write-Info "Config (saját):  $effectiveConfig"
    } elseif (Test-Path "$genieBundleDir\config.json") {
        $effectiveConfig = "$genieBundleDir\config.json"
        Write-Info "Config (bundle): $effectiveConfig"
        Write-Info '(ez a modellhez érkezett AI Hub config.json — közvetlenül használjuk)'
    } else {
        Write-Err 'Genie config fájl nem található.'
        Write-Info "  Vártam itt:   $genieConfigPath"
        Write-Info "  Vagy itt:     $genieBundleDir\config.json"
        Write-Info ''
        Write-Info 'Egyelőre kihagyom a Genie-t — a chain Nexa->Ollama->cloud felé esik vissza.'
        return $false
    }

    # QAIRT bin path — a QNN runtime DLL-ek (QnnHtp.dll, QnnSystem.dll, stb)
    if (Test-Path $qairtBinPath) {
        if ($env:PATH -notlike "*$qairtBinPath*") {
            $env:PATH = "$qairtBinPath;$env:PATH"
            Write-Info "QAIRT bin a PATH-ra: $qairtBinPath"
        }
    } else {
        Write-Warn "QAIRT bin path nem létezik: $qairtBinPath"
        Write-Info '(állítsd be a .env-ben a GENIE_QAIRT_BIN-t)'
    }

    # ADSP_LIBRARY_PATH — Windows-os arch preferred, android explicit kizárva.
    # Ha nincs Windows-os build, NEM állítjuk be (Genie default mechanizmust használ).
    $useAdsp = $null
    if (Test-Path $adspLibPath) {
        $useAdsp = $adspLibPath
    } else {
        Write-Warn "ADSP library path nem létezik: $adspLibPath"
        $hexBase = 'C:\Qualcomm\Hexagon_SDK'
        if (Test-Path $hexBase) {
            $found = Get-ChildItem -Path $hexBase -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $shipDir = Join-Path $_.FullName 'ipc\fastrpc\remote\ship'
                if (Test-Path $shipDir) {
                    Get-ChildItem -Path $shipDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                        $_.FullName
                    }
                }
            }
            $found = @($found)
            if ($found.Count -gt 0) {
                $windowsCandidate = $found | Where-Object {
                    $_ -match '(?i)windows|win_x86|win-' -and $_ -notmatch '(?i)android'
                } | Select-Object -First 1
                if ($windowsCandidate) {
                    $useAdsp = $windowsCandidate
                    Write-Info "ADSP path autodetektálva (Windows): $useAdsp"
                } else {
                    Write-Warn 'Nincs Windows-os ship arch a Hexagon SDK alatt — csak Android-os.'
                    Write-Info '(NEM állítjuk be az env változót; a Genie a saját default-ját használja.)'
                }
            }
        }
    }

    # Env a folyamat számára
    $env:QNN_BACKEND = $qnnBackend
    if ($useAdsp) {
        $env:ADSP_LIBRARY_PATH = $useAdsp
    } else {
        Remove-Item Env:ADSP_LIBRARY_PATH -ErrorAction SilentlyContinue
    }

    Write-Info "Exe:     $genieExe"
    Write-Info "Backend: $qnnBackend"
    Write-Info "Modell:  $genieModel"
    Write-Info "Bundle:  $genieBundleDir"
    Write-Info "Port:    $expectedPort (--port flag)"
    if ($useAdsp) { Write-Info "ADSP:    $useAdsp" }

    # Working directory — a bundle könyvtár, hogy a config.json relatív path-jai
    # (tokenizer.json, *.bin, htp_backend_ext_config.json) feloldódjanak.
    $workDir = if (Test-Path $genieBundleDir) { $genieBundleDir } else { Split-Path -Parent $genieExe }

    # CLI11 flag-ek a binary-nek. -l (--load_model) preload-olja a modellt indításkor.
    $argList = @(
        '-c', "`"$effectiveConfig`"",
        '-p', $expectedPort,
        '-l',
        '-d', '2'
    )

    $proc = Start-Process -FilePath $genieExe `
        -ArgumentList $argList `
        -WorkingDirectory $workDir `
        -WindowStyle Hidden `
        -PassThru `
        -RedirectStandardOutput "$env:TEMP\ai-core-genie.out.log" `
        -RedirectStandardError  "$env:TEMP\ai-core-genie.err.log"

    Write-Info "PID: $($proc.Id)"
    Write-Info 'Várakozás a modell betöltésére (8B Llama: 30-60 mp, NPU memory mapping)...'

    # 90 mp felső korlát — 5 GB-os bundle NPU-ba mappolás lassú diszken sem több
    $start = Get-Date
    $detectedPort = 0
    while (((Get-Date) - $start).TotalSeconds -lt 90) {
        if ($proc.HasExited) {
            Write-Err "Genie process kilépett. Exit code: $($proc.ExitCode)"
            Write-Info "Stdout: $env:TEMP\ai-core-genie.out.log"
            Write-Info "Stderr: $env:TEMP\ai-core-genie.err.log"
            Write-Host '── stdout utolsó 30 sor ──' -ForegroundColor DarkGray
            if (Test-Path "$env:TEMP\ai-core-genie.out.log") {
                Get-Content "$env:TEMP\ai-core-genie.out.log" -Tail 30 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
            }
            return $false
        }
        $ports = @(Get-ProcessListenPorts -ProcessId $proc.Id)
        if ($ports.Count -gt 0) {
            $detectedPort = $ports[0]
            break
        }
        Start-Sleep -Milliseconds 500
    }

    if ($detectedPort -eq 0) {
        Write-Err 'Genie elindult, de nem nyitott LISTENING portot 90 mp alatt.'
        Write-Info "Stdout: $env:TEMP\ai-core-genie.out.log"
        if (Test-Path "$env:TEMP\ai-core-genie.out.log") {
            Write-Host '── stdout utolsó 30 sor ──' -ForegroundColor DarkGray
            Get-Content "$env:TEMP\ai-core-genie.out.log" -Tail 30 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        }
        return $false
    }

    Set-Content -LiteralPath $portFile -Value $detectedPort -Encoding ASCII
    Write-OK "Genie él (PID $($proc.Id), port $detectedPort)."

    if ($detectedPort -ne $expectedPort) {
        Write-Warn "A detektált port ($detectedPort) eltér a config-ban várt-tól ($expectedPort)."
    }

    # Smoke test: /v1/models
    try {
        $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$detectedPort/v1/models" -TimeoutSec 5 -ErrorAction Stop
        if ($resp.data) {
            Write-OK "Genie /v1/models válaszol: $($resp.data.Count) modell"
            $resp.data | ForEach-Object { Write-Info "  - $($_.id)" }
        }
    } catch {
        Write-Warn "Genie /v1/models endpoint hibát adott: $_"
        Write-Info '(egyes Genie buildek csak /completions-t implementálnak)'
    }
    return $true
}

function Stop-Genie {
    Write-Step 'Genie leállítása'
    if (Stop-NamedProcess -Name 'GenieAPIService') {
        Write-OK 'Genie leállítva.'
        if (Test-Path $portFile) { Remove-Item $portFile -Force }
    } else {
        Write-Info 'Genie nem futott.'
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0 -and $args[0] -eq 'stop') { Stop-Genie } else { Start-Genie }
}
