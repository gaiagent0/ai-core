# services/litellm.ps1
# LiteLLM proxy indítás WSL2-ből, a wsl/start-litellm.sh delegálja a tényleges munkát.
# A korábbi heredoc/escape problémák megszűnnek mert a sh fájl külön él.

. "$PSScriptRoot\..\lib\common.ps1"
$root = Get-AiCoreRoot
Import-DotEnv -Path "$root\config\.env" | Out-Null

$litellmPort = if ($env:LITELLM_PORT) { [int]$env:LITELLM_PORT } else { 4000 }

# Genie port runtime detektálva — null-safe olvasás
$geniePortFile = "$root\config\.runtime-genie-port"
$geniePort = if ($env:GENIE_PORT) { [int]$env:GENIE_PORT } else { 8912 }
if (Test-Path $geniePortFile) {
    $rawPort = Get-Content -LiteralPath $geniePortFile -Raw -ErrorAction SilentlyContinue
    if ($rawPort -and $rawPort.Trim()) {
        $parsed = 0
        if ([int]::TryParse($rawPort.Trim(), [ref]$parsed) -and $parsed -gt 0) {
            $geniePort = $parsed
        }
    }
}

$nexaPort    = if ($env:NEXA_PORT)   { [int]$env:NEXA_PORT }   else { 18181 }
$ollamaPort  = if ($env:OLLAMA_PORT) { [int]$env:OLLAMA_PORT } else { 11434 }

$wslAiCoreRoot = ConvertTo-WslPath -WindowsPath $root
$wslScript     = "$wslAiCoreRoot/wsl/start-litellm.sh"

function Start-LiteLlm {
    Write-Step "LiteLLM proxy indítása (WSL, port $litellmPort)"

    if (Test-Port -Hostname 'localhost' -Port $litellmPort -TimeoutMs 500) {
        Write-OK "LiteLLM már fut a $litellmPort porton."
        return $true
    }

    # WSL elérhető?
    $wslCheck = wsl --list --quiet 2>$null
    if (-not $wslCheck) {
        Write-Err 'WSL nem elérhető. Telepítsd: wsl --install'
        return $false
    }

    Write-Info "WSL script: $wslScript"
    Write-Info "Genie port: $geniePort | Nexa port: $nexaPort | Ollama port: $ollamaPort"

    # A futtatandó env-eket WSL-be exportáljuk a parancssorban
    $envPrefix = "AI_CORE_ROOT=$wslAiCoreRoot LITELLM_PORT=$litellmPort GENIE_PORT=$geniePort NEXA_PORT=$nexaPort OLLAMA_PORT=$ollamaPort"
    $bashCmd = "$envPrefix bash '$wslScript'"

    # CRLF eltávolítás a sh fájlból ha valaki Windows-on szerkesztette
    # (ha még nem volt LF-re konvertálva)
    $shHostPath = "$root\wsl\start-litellm.sh"
    if (Test-Path $shHostPath) {
        $raw = [System.IO.File]::ReadAllText($shHostPath)
        if ($raw -match "`r`n") {
            $raw = $raw -replace "`r`n", "`n"
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($shHostPath, $raw, $utf8)
            Write-Info '(CRLF -> LF konvertálva a start-litellm.sh-n)'
        }
    }

    Write-Info 'Bash script futtatása (előtér, healthcheck-kel)...'
    # A sh maga nohup-pal háttérbe küldi a litellm-et és exit 0-val/2-vel/3-mal jelez.
    & wsl -e bash -lc $bashCmd
    $rc = $LASTEXITCODE

    if ($rc -eq 0) {
        # Dupla check Windows oldalról
        if (Wait-Port -Hostname 'localhost' -Port $litellmPort -TimeoutSec 5 -ServiceName 'LiteLLM') {
            Write-OK "LiteLLM elérhető: http://localhost:$litellmPort"
            Write-Info "Master key: $($env:LITELLM_MASTER_KEY)"
            return $true
        } else {
            Write-Warn 'LiteLLM WSL-ben elindult, de Windows oldalról nem látszik a port.'
            Write-Info '(WSL2 NAT esetén ez ritka — ellenőrizd a Windows tűzfalat.)'
            return $false
        }
    } else {
        Write-Err "Bash script $rc kóddal lépett ki."
        Write-Info 'Log: wsl -e bash -c "tail -n 80 /tmp/litellm.log"'
        return $false
    }
}

function Stop-LiteLlm {
    Write-Step 'LiteLLM leállítása'
    & wsl -e bash -lc 'PIDF=/tmp/litellm.pid; if [[ -f $PIDF ]]; then PID=$(cat $PIDF); kill $PID 2>/dev/null && echo "killed $PID" || echo "pid $PID nem aktív"; rm -f $PIDF; else echo "nincs pidfile"; fi; pkill -f "litellm.*--port" 2>/dev/null; true' 2>$null
    Start-Sleep -Seconds 1
    if (Test-Port -Hostname 'localhost' -Port $litellmPort -TimeoutMs 500) {
        Write-Warn "Még fogad valami a $litellmPort porton."
    } else {
        Write-OK 'LiteLLM leállítva.'
    }
}

function Show-LiteLlmLog {
    Write-Step 'LiteLLM log (utolsó 80 sor)'
    & wsl -e bash -lc 'tail -n 80 /tmp/litellm.log 2>/dev/null || echo "(nincs log)"'
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0) {
        switch ($args[0]) {
            'stop' { Stop-LiteLlm }
            'log'  { Show-LiteLlmLog }
            default { Start-LiteLlm }
        }
    } else {
        Start-LiteLlm
    }
}
