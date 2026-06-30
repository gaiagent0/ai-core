# ai-core

Egyetlen front-door minden lokális és cloud LLM-hez a vivo2 (Snapdragon X Elite) gépen.
A `meetcore` és `hu-voice-assistant` projektek ezen keresztül érik el az AI backendet.

```
┌──────────────────────────────────────────────────────────────────┐
│  meetcore   hu-voice-assistant   (bármilyen OpenAI SDK kliens)   │
│        \         |          /                                    │
│         \________|_________/                                     │
│                  ▼                                               │
│       LiteLLM proxy (WSL, :4000)  ◀── single API, sk-local-vivo2 │
│           │  fallback chain                                      │
│           ▼                                                      │
│  ┌────────────┬──────────┬──────────┬───────┬────────┐           │
│  │ genie-npu  │ nexa-npu │ ollama   │ groq  │ gemini │  …        │
│  │ :8912 (Win)│ :18181   │ :11434   │ cloud │ cloud  │           │
│  └────────────┴──────────┴──────────┴───────┴────────┘           │
└──────────────────────────────────────────────────────────────────┘
```

## Telepítés

1. Másold a teljes `ai-core` mappát ide: `C:\AI\apps\ai-core`
2. PowerShell-t indíts ExecutionPolicy Bypass-szal:
   ```powershell
   powershell -ExecutionPolicy Bypass -NoProfile
   cd C:\AI\apps\ai-core
   ```
3. Egyszeri setup (interaktív .env kitöltés):
   ```powershell
   .\ai-core.ps1 setup
   ```
4. WSL-es Nexa eltávolítása (egyszeri, csak ha még nem tetted):
   ```powershell
   .\ai-core.ps1 wsl-cleanup
   ```
5. Indítás:
   ```powershell
   .\ai-core.ps1 start
   ```
6. Smoke test:
   ```powershell
   .\ai-core.ps1 test
   ```

## Parancsok

| Parancs | Mit csinál |
|---|---|
| `.\ai-core.ps1 start [name]`     | Mindent (vagy egy adott szolgáltatást) indít |
| `.\ai-core.ps1 stop  [name]`     | Mindent (vagy egy adott szolgáltatást) leállít |
| `.\ai-core.ps1 status`           | Gyors állapotjelzés |
| `.\ai-core.ps1 restart [name]`   | Újraindítás |
| `.\ai-core.ps1 diagnose`         | Részletes diagnosztika (PID, portok, WSL PATH, env, modellek) |
| `.\ai-core.ps1 setup`            | Interaktív .env kitöltés |
| `.\ai-core.ps1 test`             | Inferencia smoke test (`POST /v1/chat/completions`) |
| `.\ai-core.ps1 logs`             | Utolsó 80 sor minden log-ból |
| `.\ai-core.ps1 nexa-pull <m>`    | Nexa modell letöltése |
| `.\ai-core.ps1 wsl-cleanup`      | WSL-es Nexa eltávolítása (egyszeri) |

A `[name]` opcionális: `ollama` | `genie` | `nexa` | `litellm`.

## Fájlszerkezet

```
C:\AI\apps\ai-core\
├── ai-core.ps1                 ◀── EGYETLEN entry point mindenhez
├── lib\
│   └── common.ps1              közös PowerShell függvények ($Hostname, Test-Port, …)
├── config\
│   ├── litellm.yaml            proxy config (templating placeholder-ekkel)
│   ├── .env.example            template
│   └── .env                    kitöltött (gitignore-olandó!)
├── services\
│   ├── ollama.ps1
│   ├── genie.ps1               ← runtime port detektálás netstat-tal
│   ├── nexa.ps1
│   └── litellm.ps1             ← csak meghívja a wsl/start-litellm.sh-t
├── wsl\
│   ├── start-litellm.sh        robosztus indító (PATH, unset PORT, healthcheck)
│   └── cleanup-wsl-nexa.sh
├── patches\
│   ├── meetcore.env            kliens config a meetcore-hoz
│   └── hu-voice-assistant.env  kliens config a hu-voice-assistant-hoz
└── README.md
```

## A javított hibák (ami a feladatkiírásban szerepelt)

### 1. `$Host` PowerShell read-only conflict
A `lib\common.ps1` `Test-Port` függvénye `$Hostname`-et használ paraméternévként.
Minden hívás a projektben ezt a nevet használja.

### 2. LiteLLM `--port 4000` ignored, ténylegesen 33196-on figyel
Ez egy ismert minta: a `litellm` CLI a `PORT` env változót preferálhatja a CLI flag fölött
(envvar="PORT" decorator a click-ben). A megoldás a `wsl/start-litellm.sh`-ban:

```bash
unset PORT
unset LITELLM_PORT_OVERRIDE
exec "$LITELLM_BIN" --config "$RENDERED_YAML" --host 0.0.0.0 --port "$LITELLM_PORT"
```

Plusz a script egy healthcheck loop-ban várja, hogy a 4000 port ténylegesen megnyíljon,
és ha 30 mp-en belül nem, a `/tmp/litellm.log` utolsó 50 sorát kiírja.

### 3. WSL bash heredoc escaping
Megszüntetve. A `services\litellm.ps1` csak ennyit csinál:
```powershell
& wsl -e bash -lc "AI_CORE_ROOT=… GENIE_PORT=… bash '$wslScript'"
```
Az `$wslScript` egy önálló `.sh` fájl, semmi escaping. Ha a fájlt Windows-on
szerkesztik (CRLF lesz), a script automatikusan LF-re konvertál indítás előtt.

### 4. Genie port hardcoded
A `services\genie.ps1` indítás után 30 mp-ig vár, és `Get-ProcessListenPorts`-tal
lekérdezi a `GenieAPIService.exe` PID-jéhez tartozó LISTENING portot.
A detektált értéket `config\.runtime-genie-port` fájlba menti, és a litellm
indító script ezt olvassa be `GENIE_PORT` env változóként.

### 5. Nexa SDK setup
Ha `E:\models\nexa` nem létezik, a script létrehozza. Ha `NEXA_DEFAULT_MODEL`
nincs beállítva, listázza az elérhetőeket és nem indít szervert (a fallback chain
átugorja Nexa-t a többire).

### 6. WSL2 → Windows host elérés (mirrored vs NAT)
A `wsl/start-litellm.sh` runtime-ban detektálja, hogy `localhost`-tal vagy
default gateway-jel éri el a Windows host-ot. Mindkét módon működik a config
ugyanaz, mert a yaml templating cseréli a tényleges hostot indításkor.

## Klienskonfiguráció

### meetcore
Másold be a `patches\meetcore.env` tartalmát a meetcore projekt `.env` fájljába.
A meetcore minden LLM hívása ezután `http://localhost:4000/v1`-re megy
és a fallback chain intézi a routing-ot.

### hu-voice-assistant
Másold be a `patches\hu-voice-assistant.env` tartalmát. A v2.1.0-beli
közvetlen Groq→OpenRouter chain helyett mostantól a litellm-en megy
keresztül minden, és így automatikusan kap NPU-gyorsítást is.

## Troubleshooting

### "LiteLLM nem indul el a 4000-en"
```powershell
.\ai-core.ps1 logs                                    # litellm log
wsl -e bash -c 'tail -n 100 /tmp/litellm.log'         # részletesebben
wsl -e bash -c 'ps aux | grep litellm'                # tényleg fut?
wsl -e bash -c 'ss -ltnp | grep 4000'                 # mi figyel a 4000-en?
```

### "Genie elindul de a portja máshol van"
A `config\.runtime-genie-port` fájl tartalmazza az utolsó detektált portot.
Ha a litellm yaml `8912`-t használ de a Genie máshol fut:
```powershell
.\ai-core.ps1 restart litellm                         # újraolvassa a runtime portot
```

### "Inferencia hiba: All providers failed"
```powershell
.\ai-core.ps1 diagnose                                # nézd meg melyik provider él
.\ai-core.ps1 status                                  # és melyik port nyitott
```
Ha minden lokális provider down:
- ellenőrizd `.env`-ben a `GROQ_API_KEY` / `GEMINI_API_KEY` értékét
- a fallback chain a `groq-llama`-ra esik vissza, ha minden lokális elhal

### "WSL-ből nem éri el a Windows-os szolgáltatásokat"
A `wsl/start-litellm.sh` indításkor logolja a detektált `WIN_HOST`-ot. Ha
mirrored mode szerinted aktív, de a script NAT mode-ot detektál, ellenőrizd:
```powershell
Get-Content $env:USERPROFILE\.wslconfig
# legyen benne:
# [wsl2]
# networkingMode=mirrored
```

## Biztonsági megjegyzés
A `config\.env` fájl API kulcsokat tartalmaz — soha ne commit-old git-be.
Tegyél `.gitignore`-t:
```
config/.env
config/.runtime-genie-port
```
