#Requires -Version 5.1
<#
.SYNOPSIS
    ai-core — egységes AI backend orkesztrátor a vivo2 (Snapdragon X Elite) gépen.

.DESCRIPTION
    Egyetlen entry point a következő szolgáltatásokhoz:
      - Ollama (Windows, port 11434)
      - GenieAPIService (NPU, runtime-detected port)
      - GenieX NPU (Windows, port 18181)
      - LiteLLM proxy (WSL, port 4000) — ez a "single front door" minden klienshez

.PARAMETER Command
    start | stop | status | restart | diagnose | setup | test | logs | geniex-pull | wsl-cleanup

.EXAMPLE
    .\ai-core.ps1 start                # mindent indít
    .\ai-core.ps1 start ollama         # csak ollama
    .\ai-core.ps1 status               # gyors állapot
    .\ai-core.ps1 diagnose             # részletes diagnosztika
    .\ai-core.ps1 test                 # inferencia smoke test
    .\ai-core.ps1 setup                # interaktív .env kitöltés
    .\ai-core.ps1 geniex-pull <model>    # GenieX modell letöltése
#>

[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [ValidateSet('start','stop','status','restart','diagnose','setup','test','logs','geniex-pull','wsl-cleanup','help','')]
    [string]$Command = 'help',

    [Parameter(Position=1)]
    [string]$Target = '',

    [Parameter(ValueFromRemainingArguments=$true)]
    [string[]]$Rest = @()
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

# ─── Common functions betöltése ────────────────────────────────────────
. "$PSScriptRoot\lib\common.ps1"
$RootDir   = $PSScriptRoot
$ConfigDir = Join-Path $RootDir 'config'
$EnvFile   = Join-Path $ConfigDir '.env'

# .env ha létezik
if (Test-Path $EnvFile) { Import-DotEnv -Path $EnvFile | Out-Null }

# ─── A négy szolgáltatás definíciója ───────────────────────────────────
$ollamaDefaultPort  = if ($env:OLLAMA_PORT)  { [int]$env:OLLAMA_PORT }  else { 11434 }
$genieDefaultPort   = if ($env:GENIE_PORT)   { [int]$env:GENIE_PORT }   else { 8912  }
$geniexDefaultPort    = if ($env:GENIEX_PORT)    { [int]$env:GENIEX_PORT }    else { 18181 }
$litellmDefaultPort = if ($env:LITELLM_PORT) { [int]$env:LITELLM_PORT } else { 4000  }

$Services = @(
    @{ Name = 'ollama';  Script = 'services\ollama.ps1';  Port = $ollamaDefaultPort  },
    @{ Name = 'genie';   Script = 'services\genie.ps1';   Port = $genieDefaultPort   },
    @{ Name = 'geniex';    Script = 'services\geniex.ps1';    Port = $geniexDefaultPort    },
    @{ Name = 'litellm'; Script = 'services\litellm.ps1'; Port = $litellmDefaultPort }
)

function Invoke-ServiceAction {
    param([string]$Name, [string]$Action)
    $svc = $Services | Where-Object { $_.Name -eq $Name }
    if (-not $svc) { Write-Err "Ismeretlen szolgáltatás: $Name"; return $false }
    $script = Join-Path $RootDir $svc.Script
    if (-not (Test-Path $script)) { Write-Err "Script hiányzik: $script"; return $false }
    & $script $Action
    return ($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE)
}

# ─── start ─────────────────────────────────────────────────────────────
function Cmd-Start {
    param([string]$OnlyName = '')
    Write-Step 'ai-core start'

    $list = if ($OnlyName) {
        $Services | Where-Object { $_.Name -eq $OnlyName }
    } else {
        # A litellm-et utoljára indítjuk, mert a Genie portot detektálja runtime-ban
        $Services | Sort-Object @{Expression = {
            switch ($_.Name) { 'ollama' {1} 'genie' {2} 'geniex' {3} 'litellm' {4} default {99} }
        }}
    }

    foreach ($svc in $list) {
        Invoke-ServiceAction -Name $svc.Name -Action 'start' | Out-Null
        Start-Sleep -Seconds 1
    }

    Write-Host ''
    Cmd-Status
}

# ─── stop ──────────────────────────────────────────────────────────────
function Cmd-Stop {
    param([string]$OnlyName = '')
    Write-Step 'ai-core stop'

    $list = if ($OnlyName) {
        $Services | Where-Object { $_.Name -eq $OnlyName }
    } else {
        # Fordított sorrendben — litellm először
        $Services | Sort-Object @{Expression = {
            switch ($_.Name) { 'litellm' {1} 'geniex' {2} 'genie' {3} 'ollama' {4} default {99} }
        }}
    }

    foreach ($svc in $list) {
        Invoke-ServiceAction -Name $svc.Name -Action 'stop' | Out-Null
    }
}

# ─── status ────────────────────────────────────────────────────────────
function Cmd-Status {
    Write-Step 'ai-core status'

    Write-Host 'Helyi szolgáltatások:'
    foreach ($svc in $Services) {
        $on = Test-Port -Hostname 'localhost' -Port $svc.Port -TimeoutMs 500
        if ($on) {
            Write-Host ('  [OK]   {0,-8} -> port {1}' -f $svc.Name, $svc.Port) -ForegroundColor Green
        } else {
            Write-Host ('  [--]   {0,-8} -> port {1} (nem elérhető)' -f $svc.Name, $svc.Port) -ForegroundColor DarkGray
        }
    }

    Write-Host ''
    Write-Host 'LiteLLM /health:'
    $litePort = ($Services | Where-Object { $_.Name -eq 'litellm' }).Port
    try {
        $h = Invoke-RestMethod -Uri "http://localhost:$litePort/health/liveliness" -TimeoutSec 3 -ErrorAction Stop
        Write-Host ('  [OK]   ' + ($h | ConvertTo-Json -Compress -Depth 3)) -ForegroundColor Green
    } catch {
        Write-Host '  [--]   /health nem elérhető' -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host 'Modell könyvtárak:'
    $ollamaPath = if ($env:OLLAMA_MODELS)   { $env:OLLAMA_MODELS }   else { 'E:\models\ollama' }
    $geniexPath   = if ($env:GENIEX_DATADIR)    { $env:GENIEX_DATADIR }
                  elseif ($env:GENIEX_MODELS_DIR) { $env:GENIEX_MODELS_DIR }
                  else { 'E:\models-geniex' }
    $modelDirs = @(
        @{ Path = $ollamaPath; Tag = 'ollama'     },
        @{ Path = $geniexPath;   Tag = 'geniex'       },
        @{ Path = 'E:\models\genie'; Tag = 'genie (QNN bundles)' }
    )
    foreach ($pair in $modelDirs) {
        if (Test-Path $pair.Path) {
            $cnt = (Get-ChildItem -LiteralPath $pair.Path -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
            Write-Host ("  [OK]   $($pair.Path) ($cnt fájl) [$($pair.Tag)]") -ForegroundColor Green
        } else {
            Write-Host "  [--]   $($pair.Path) (nem létezik) [$($pair.Tag)]" -ForegroundColor DarkGray
        }
    }
}

# ─── restart ───────────────────────────────────────────────────────────
function Cmd-Restart {
    param([string]$OnlyName = '')
    Cmd-Stop -OnlyName $OnlyName
    Start-Sleep -Seconds 2
    Cmd-Start -OnlyName $OnlyName
}

# ─── diagnose ──────────────────────────────────────────────────────────
function Cmd-Diagnose {
    Write-Step 'ai-core diagnose — részletes diagnosztika'

    # 1. PowerShell verzió
    Write-Host "PowerShell: $($PSVersionTable.PSVersion)"
    Write-Host "ExecutionPolicy: $(Get-ExecutionPolicy)"
    Write-Host ''

    # 2. Szolgáltatások és portjaik
    Write-Host '── Szolgáltatások ──'
    foreach ($svc in $Services) {
        $on = Test-Port -Hostname 'localhost' -Port $svc.Port -TimeoutMs 500
        $marker = if ($on) { '✓' } else { '·' }
        $color = if ($on) { 'Green' } else { 'DarkGray' }
        Write-Host ("  {0} {1,-8} port {2}" -f $marker, $svc.Name, $svc.Port) -ForegroundColor $color
    }

    # 3. Folyamatok és tényleges portjaik
    Write-Host ''
    Write-Host '── Folyamatok és LISTENING portjaik ──'
    foreach ($pname in @('ollama','GenieAPIService','geniex','python')) {
        $procs = Get-Process -Name $pname -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            $ports = @(Get-ProcessListenPorts -ProcessId $p.Id)
            if ($ports.Count -gt 0) {
                Write-Host ("  {0,-22} (PID {1}) -> {2}" -f $p.ProcessName, $p.Id, ($ports -join ', '))
            } else {
                Write-Host ("  {0,-22} (PID {1}) -> nincs LISTENING port" -f $p.ProcessName, $p.Id) -ForegroundColor DarkGray
            }
        }
    }

    # 4. WSL állapot és PATH
    Write-Host ''
    Write-Host '── WSL ──'
    try {
        $wslDistro = (& wsl -e bash -c 'echo $WSL_DISTRO_NAME' 2>$null).Trim()
        # -lc login shell, hogy a .bashrc / .profile betöltődjön és a PATH legyen rendes
        $wslPath   = (& wsl -e bash -lc 'echo $PATH' 2>$null).Trim()
        $litellmIn = (& wsl -e bash -lc 'command -v litellm 2>/dev/null || echo MISSING' 2>$null).Trim()
        Write-Host "  Distro:        $wslDistro"
        Write-Host "  PATH (WSL):    $wslPath"
        Write-Host "  litellm bin:   $litellmIn"

        # /tmp/litellm.log létezik-e
        $logExists = (& wsl -e bash -c 'test -f /tmp/litellm.log && echo yes || echo no' 2>$null).Trim()
        Write-Host "  litellm log:   /tmp/litellm.log ($logExists)"
        if ($logExists -eq 'yes') {
            $tail = & wsl -e bash -c 'tail -n 5 /tmp/litellm.log 2>/dev/null'
            Write-Host '  log utolsó 5 sor:' -ForegroundColor DarkGray
            $tail | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        }
    } catch {
        Write-Warn "WSL hiba: $_"
    }

    # 5. E:\ modellek
    Write-Host ''
    Write-Host '── E:\models tartalom ──'
    if (Test-Path 'E:\models') {
        Get-ChildItem 'E:\models' -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $cnt = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
            Write-Host ("  {0,-15} ({1} fájl)" -f $_.Name, $cnt)
        }
    } else {
        Write-Warn 'E:\models nem létezik (E: meghajtó nincs csatlakoztatva?).'
    }

    # 6. .env és API kulcsok meglét (érték NEM jelenik meg!)
    Write-Host ''
    Write-Host '── API kulcsok (.env) ──'
    $keysToCheck = @('GROQ_API_KEY','GEMINI_API_KEY','OPENROUTER_API_KEY','LITELLM_MASTER_KEY')
    if (Test-Path $EnvFile) {
        $envMap = Import-DotEnv -Path $EnvFile
        foreach ($k in $keysToCheck) {
            $v = $envMap[$k]
            if ([string]::IsNullOrWhiteSpace($v)) {
                Write-Host "  · $k (nincs / üres)" -ForegroundColor DarkGray
            } else {
                Write-Host ("  ✓ $k (megvan, hossz: $($v.Length))") -ForegroundColor Green
            }
        }
    } else {
        Write-Warn "$EnvFile nem létezik. Futtasd: .\ai-core.ps1 setup"
    }

    # 7. Genie runtime port (ha futott)
    Write-Host ''
    $portFile = "$ConfigDir\.runtime-genie-port"
    if (Test-Path $portFile) {
        $rp = (Get-Content $portFile -Raw).Trim()
        Write-Host "── Utolsó detektált Genie port: $rp ──"
    }

    # 8. Javasolt következő lépések
    Write-Host ''
    Write-Host '── Javasolt következő lépések ──' -ForegroundColor Cyan
    $steps = @()
    if (-not (Test-Path $EnvFile)) {
        $steps += '  1. .\ai-core.ps1 setup        (interaktív .env kitöltés)'
    }
    $litellmRunning = Test-Port -Hostname 'localhost' -Port 4000 -TimeoutMs 300
    if (-not $litellmRunning) {
        $steps += '  2. .\ai-core.ps1 start        (mindent indít)'
        $steps += '  3. .\ai-core.ps1 test         (inferencia smoke test)'
    } else {
        $steps += '  - .\ai-core.ps1 test          (inferencia smoke test)'
    }
    $steps | ForEach-Object { Write-Host $_ }
}

# ─── setup (interaktív .env kitöltés) ──────────────────────────────────
function Cmd-Setup {
    Write-Step 'ai-core setup — .env interaktív kitöltés'

    $template = "$ConfigDir\.env.example"
    if (-not (Test-Path $template)) { Write-Err 'Hiányzik a config\.env.example.'; return }

    $existing = @{}
    if (Test-Path $EnvFile) {
        Write-Info 'Meglévő .env betöltése — üres válasz esetén a régi érték marad.'
        $existing = Import-DotEnv -Path $EnvFile
    }

    $askKeys = @(
        @{ K='GROQ_API_KEY';         Hint='Groq API kulcs (https://console.groq.com)' },
        @{ K='GEMINI_API_KEY';       Hint='Google AI Studio key (https://aistudio.google.com/apikey)' },
        @{ K='OPENROUTER_API_KEY';   Hint='OpenRouter (opcionális)' },
        @{ K='LITELLM_MASTER_KEY';   Hint='LiteLLM master key (default: sk-local-vivo2)'; Default='sk-local-vivo2' },
        @{ K='OLLAMA_DEFAULT_MODEL'; Hint='Ollama default modell'; Default='qwen2.5:7b' },
        @{ K='GENIEX_DATADIR';         Hint='GenieX modell könyvtár (GENIEX_DATADIR env)'; Default='E:\models-geniex' },
        @{ K='GENIEX_DEFAULT_MODEL';   Hint='GenieX LLM modell. Tesztelt: qwen3-4B-npu, GenieXAI/Ministral-3-3B-turbo-npu. Üres = nem indítja. NE adj meg ASR/TTS-t (parakeet/whisper/piper) — az nem chat endpoint!' }
    )

    $newValues = @{}
    foreach ($entry in $askKeys) {
        $k = $entry.K
        $hint = $entry.Hint
        $existingVal = $existing[$k]
        $defaultVal = if ($entry.ContainsKey('Default')) { $entry.Default } else { $existingVal }

        $promptText = if ($defaultVal) { "$k [$hint] (jelenlegi: $(if ($existingVal) { 'megvan' } else { 'üres' }), default: $defaultVal)" }
                     else { "$k [$hint]" }
        $val = Read-Host -Prompt $promptText
        if ([string]::IsNullOrWhiteSpace($val)) { $val = $defaultVal }

        # GenieX modell típus ellenőrzés — ASR/TTS modellek nem alkalmasak chat-re
        if ($k -eq 'GENIEX_DEFAULT_MODEL' -and $val) {
            $asrPatterns = @('parakeet','whisper','wav2vec','piper','f5-tts','xtts','bark','tortoise')
            $matched = $asrPatterns | Where-Object { $val -match $_ }
            if ($matched) {
                Write-Warn "  '$val' egy ASR/TTS modell, nem LLM — a 'geniex serve' OpenAI chat endpoint-ja nem fog működni vele."
                Write-Warn "  Javasolt LLM-ek: Llama-3.2-3B-Instruct-NPU, Phi-3.5-mini-instruct-NPU, Qwen2.5-3B-Instruct-NPU"
                $confirm = Read-Host -Prompt "Mégis ezt írom be? (y/N)"
                if ($confirm -notmatch '^[yYiI]') { $val = '' }
            }
        }

        $newValues[$k] = $val
    }

    # Másoljuk a template-et és cseréljük az értékeket
    $lines = Get-Content -LiteralPath $template -Encoding UTF8
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $matched = $false
        foreach ($k in $newValues.Keys) {
            if ($line -match "^$k=") {
                $out.Add("$k=$($newValues[$k])")
                $matched = $true
                break
            }
        }
        if (-not $matched) {
            # A meglévő értékek (pl. portok, exe path) — ha a régi .env-ben volt érték, megtartjuk
            $kv = $line -split '=', 2
            if ($kv.Count -eq 2 -and -not $line.StartsWith('#')) {
                $key = $kv[0].Trim()
                if ($existing.ContainsKey($key) -and $existing[$key]) {
                    $out.Add("$key=$($existing[$key])")
                } else {
                    $out.Add($line)
                }
            } else {
                $out.Add($line)
            }
        }
    }

    Write-FileUtf8NoBom -Path $EnvFile -Content (($out -join "`r`n") + "`r`n")
    Write-OK ".env mentve: $EnvFile"
    Write-Info 'Most indíthatod: .\ai-core.ps1 start'
}

# ─── test ──────────────────────────────────────────────────────────────
function Cmd-Test {
    Write-Step 'ai-core test — inferencia smoke test'

    $litePort = if ($env:LITELLM_PORT) { [int]$env:LITELLM_PORT } else { 4000 }
    $masterKey = if ($env:LITELLM_MASTER_KEY) { $env:LITELLM_MASTER_KEY } else { 'sk-local-vivo2' }

    if (-not (Test-Port -Hostname 'localhost' -Port $litePort -TimeoutMs 1000)) {
        Write-Err "LiteLLM nem fut a $litePort porton. Futtasd: .\ai-core.ps1 start"
        return
    }

    $body = @{
        model = 'default'
        messages = @(
            @{ role = 'user'; content = 'Egy mondatban: mi a fővárosa Magyarországnak?' }
        )
        max_tokens = 50
        temperature = 0.3
    } | ConvertTo-Json -Depth 5

    $headers = @{
        'Authorization' = "Bearer $masterKey"
        'Content-Type'  = 'application/json'
    }

    Write-Info "POST http://localhost:$litePort/v1/chat/completions"
    Write-Info "Modell: default (fallback: genie-npu -> geniex-local -> ollama-qwen -> groq -> gemini)"

    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $resp = Invoke-RestMethod -Uri "http://localhost:$litePort/v1/chat/completions" `
            -Method POST -Headers $headers -Body $body -TimeoutSec 60 -ErrorAction Stop
        $sw.Stop()

        $answer = $resp.choices[0].message.content
        $usedModel = $resp.model
        Write-OK "$($sw.ElapsedMilliseconds) ms — modell: $usedModel"
        Write-Host ''
        Write-Host 'Válasz:' -ForegroundColor Cyan
        Write-Host "  $answer"
    } catch {
        Write-Err "Inferencia hiba: $_"
        if ($_.Exception.Response) {
            try {
                $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
                $errBody = $sr.ReadToEnd()
                Write-Host $errBody -ForegroundColor DarkRed
            } catch { }
        }
    }
}

# ─── logs ──────────────────────────────────────────────────────────────
function Cmd-Logs {
    Write-Step 'LiteLLM log (utolsó 80 sor)'
    & wsl -e bash -lc 'tail -n 80 /tmp/litellm.log 2>/dev/null || echo "(nincs log)"'
    Write-Host ''
    Write-Step 'Genie stderr (utolsó 30 sor)'
    if (Test-Path "$env:TEMP\ai-core-genie.err.log") {
        Get-Content "$env:TEMP\ai-core-genie.err.log" -Tail 30
    } else { Write-Host '(nincs log)' -ForegroundColor DarkGray }
    Write-Host ''
    Write-Step 'GenieX stderr (utolsó 30 sor)'
    if (Test-Path "$env:TEMP\ai-core-geniex.err.log") {
        Get-Content "$env:TEMP\ai-core-geniex.err.log" -Tail 30
    } else { Write-Host '(nincs log)' -ForegroundColor DarkGray }
}

# ─── geniex-pull ─────────────────────────────────────────────────────────
function Cmd-GenieXPull {
    param([string]$Model)
    if (-not $Model) { Write-Err 'Használat: .\ai-core.ps1 geniex-pull <model>'; return }
    & "$RootDir\services\geniex.ps1" pull $Model
}

# ─── wsl-cleanup ───────────────────────────────────────────────────────
function Cmd-WslCleanup {
    Write-Step 'WSL GenieX takarítás'
    $wslScript = ConvertTo-WslPath -WindowsPath "$RootDir\wsl\cleanup-wsl-geniex.sh"
    & wsl -e bash $wslScript
}

# ─── help ──────────────────────────────────────────────────────────────
function Cmd-Help {
    Get-Help $PSCommandPath -Detailed
}

# ─── Dispatcher ────────────────────────────────────────────────────────
switch ($Command) {
    'start'        { Cmd-Start    -OnlyName $Target }
    'stop'         { Cmd-Stop     -OnlyName $Target }
    'status'       { Cmd-Status }
    'restart'      { Cmd-Restart  -OnlyName $Target }
    'diagnose'     { Cmd-Diagnose }
    'setup'        { Cmd-Setup }
    'test'         { Cmd-Test }
    'logs'         { Cmd-Logs }
    'geniex-pull'    { Cmd-GenieXPull -Model $Target }
    'wsl-cleanup'  { Cmd-WslCleanup }
    default        { Cmd-Help }
}
