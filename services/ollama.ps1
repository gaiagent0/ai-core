# services/ollama.ps1
# Ollama szerver indítása Windows-on, E:\models\ollama-ra mutatva.
# A Genie/Nexa-val ellentétben az Ollama mindig megbízhatóan elindul.

. "$PSScriptRoot\..\lib\common.ps1"
$root = Get-AiCoreRoot
Import-DotEnv -Path "$root\config\.env" | Out-Null

$ollamaPort     = if ($env:OLLAMA_PORT)          { [int]$env:OLLAMA_PORT } else { 11434 }
$ollamaModels   = if ($env:OLLAMA_MODELS)        { $env:OLLAMA_MODELS }    else { 'E:\models\ollama' }
$defaultModel   = if ($env:OLLAMA_DEFAULT_MODEL) { $env:OLLAMA_DEFAULT_MODEL } else { 'qwen2.5:7b' }

function Start-Ollama {
    Write-Step 'Ollama indítása'

    if (Test-Port -Hostname 'localhost' -Port $ollamaPort -TimeoutMs 500) {
        Write-OK "Ollama már fut (port $ollamaPort)."
        return $true
    }

    # Létezik a binary?
    $exe = (Get-Command ollama -ErrorAction SilentlyContinue).Source
    if (-not $exe) {
        $candidates = @(
            "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe",
            "$env:ProgramFiles\Ollama\ollama.exe",
            "C:\Program Files\Ollama\ollama.exe"
        )
        $exe = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    }
    if (-not $exe) {
        Write-Err 'Ollama nincs telepítve. Lásd: https://ollama.com/download/windows'
        return $false
    }
    Write-Info "Ollama exe: $exe"

    # Models könyvtár
    if (-not (Test-Path $ollamaModels)) {
        Write-Warn "$ollamaModels nem létezik — létrehozás..."
        New-Item -ItemType Directory -Path $ollamaModels -Force | Out-Null
    }

    # Env változók a folyamat számára
    $env:OLLAMA_MODELS = $ollamaModels
    $env:OLLAMA_HOST   = "0.0.0.0:$ollamaPort"

    # Indítás háttérben, ablak nélkül
    Start-Process -FilePath $exe -ArgumentList 'serve' `
        -WindowStyle Hidden `
        -RedirectStandardOutput "$env:TEMP\ai-core-ollama.out.log" `
        -RedirectStandardError  "$env:TEMP\ai-core-ollama.err.log" | Out-Null

    if (Wait-Port -Hostname 'localhost' -Port $ollamaPort -TimeoutSec 20 -ServiceName 'Ollama') {
        Write-OK "Ollama él: http://localhost:$ollamaPort"

        # Default modell letöltve van-e?
        try {
            $tags = Invoke-RestMethod -Uri "http://localhost:$ollamaPort/api/tags" -TimeoutSec 5
            $names = @($tags.models | ForEach-Object { $_.name })
            if ($names -contains $defaultModel) {
                Write-OK "Modell elérhető: $defaultModel"
            } else {
                Write-Warn "Default modell ($defaultModel) nincs még letöltve."
                Write-Info "  Letöltés: ollama pull $defaultModel"
            }
        } catch {
            Write-Warn "Tags lekérdezés sikertelen: $_"
        }
        return $true
    }

    Write-Err 'Ollama nem indult el időben.'
    Write-Info "Stderr log: $env:TEMP\ai-core-ollama.err.log"
    return $false
}

function Stop-Ollama {
    Write-Step 'Ollama leállítása'
    if (Stop-NamedProcess -Name 'ollama') {
        Write-OK 'Ollama leállítva.'
    } else {
        Write-Info 'Ollama nem futott.'
    }
}

# Ha közvetlenül futtatva van
if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0 -and $args[0] -eq 'stop') { Stop-Ollama } else { Start-Ollama }
}
