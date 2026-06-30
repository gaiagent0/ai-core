#!/usr/bin/env bash
# wsl/start-litellm.sh
# Robosztus LiteLLM proxy indítás WSL2-ből.
# Használat: bash /mnt/c/AI/apps/ai-core/wsl/start-litellm.sh

set -u

# ─── Argumentumok / defaults ────────────────────────────────────────
AI_CORE_ROOT="${AI_CORE_ROOT:-/mnt/c/AI/apps/ai-core}"
LITELLM_PORT="${LITELLM_PORT:-4000}"
GENIE_PORT="${GENIE_PORT:-8912}"
NEXA_PORT="${NEXA_PORT:-18181}"
OLLAMA_PORT="${OLLAMA_PORT:-11434}"

LOG_FILE="/tmp/litellm.log"
PID_FILE="/tmp/litellm.pid"
RENDERED_YAML="/tmp/ai-core-litellm.yaml"

# ─── Készítsünk üres logot ──────────────────────────────────────────
: > "$LOG_FILE"

log() { echo "[$(date '+%H:%M:%S')] $*" | tee -a "$LOG_FILE"; }

log "ai-core LiteLLM indító"
log "AI_CORE_ROOT=$AI_CORE_ROOT"

# ─── PATH biztosítása ───────────────────────────────────────────────
export PATH="/home/istvan/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

# ─── A környezeti port-felülírás kiiktatása ─────────────────────────
# A litellm CLI a --port helyett a PORT env változót preferálhatja (Heroku-style envvar).
# Ezért biztosan kitöröljük, és csak utána állítjuk be.
unset PORT
unset LITELLM_PORT_OVERRIDE

# ─── litellm bináris keresése ───────────────────────────────────────
LITELLM_BIN="$(command -v litellm || true)"
if [[ -z "$LITELLM_BIN" ]]; then
    if [[ -x "/home/istvan/.local/bin/litellm" ]]; then
        LITELLM_BIN="/home/istvan/.local/bin/litellm"
    else
        log "HIBA: litellm nincs PATH-ban. Telepítsd: pip install --user 'litellm[proxy]'"
        exit 1
    fi
fi
log "litellm binary: $LITELLM_BIN"

# ─── envsubst telepítve van-e ───────────────────────────────────────
if ! command -v envsubst >/dev/null 2>&1; then
    log "FIGY: envsubst hiányzik (gettext-base). sed-fallback használata."
    USE_SED=1
else
    USE_SED=0
fi

# ─── Windows host IP detektálás (NAT vs mirrored) ───────────────────
# Először localhost-ot próbálunk (mirrored mode esetén ez működik),
# különben a default route gateway-jét használjuk.
detect_win_host() {
    # Mirrored mode: localhost átmegy a Windows host-ra
    if timeout 1 bash -c "</dev/tcp/localhost/$OLLAMA_PORT" 2>/dev/null; then
        echo "localhost"; return
    fi
    if timeout 1 bash -c "</dev/tcp/localhost/$GENIE_PORT" 2>/dev/null; then
        echo "localhost"; return
    fi
    # NAT mode: a default gateway a Windows host
    local gw
    gw="$(ip route show default 2>/dev/null | awk '/default/ {print $3; exit}')"
    if [[ -n "$gw" ]]; then
        echo "$gw"; return
    fi
    # Végső fallback
    echo "host.docker.internal"
}

WIN_HOST="$(detect_win_host)"
log "Windows host detektálva: $WIN_HOST"

# Connectivity ellenőrzés a tényleges hosthoz
for svc in "Ollama:$OLLAMA_PORT" "Genie:$GENIE_PORT" "Nexa:$NEXA_PORT"; do
    name="${svc%%:*}"
    port="${svc##*:}"
    if timeout 1 bash -c "</dev/tcp/$WIN_HOST/$port" 2>/dev/null; then
        log "  ✓ $name ($WIN_HOST:$port) elérhető"
    else
        log "  · $name ($WIN_HOST:$port) NEM elérhető (fallback chain ezt kihagyja)"
    fi
done

# ─── litellm.yaml templating ────────────────────────────────────────
SRC_YAML="$AI_CORE_ROOT/config/litellm.yaml"
if [[ ! -f "$SRC_YAML" ]]; then
    log "HIBA: nincs $SRC_YAML"
    exit 1
fi

export WIN_HOST GENIE_PORT NEXA_PORT OLLAMA_PORT

if [[ $USE_SED -eq 1 ]]; then
    sed \
        -e "s|__WIN_HOST__|$WIN_HOST|g" \
        -e "s|__GENIE_PORT__|$GENIE_PORT|g" \
        -e "s|__NEXA_PORT__|$NEXA_PORT|g" \
        -e "s|__OLLAMA_PORT__|$OLLAMA_PORT|g" \
        "$SRC_YAML" > "$RENDERED_YAML"
else
    # envsubst csak ${VAR} formára cserél, a __FOO__ nálunk sed-target — egységesítve sed-del
    sed \
        -e "s|__WIN_HOST__|$WIN_HOST|g" \
        -e "s|__GENIE_PORT__|$GENIE_PORT|g" \
        -e "s|__NEXA_PORT__|$NEXA_PORT|g" \
        -e "s|__OLLAMA_PORT__|$OLLAMA_PORT|g" \
        "$SRC_YAML" > "$RENDERED_YAML"
fi
log "Renderelt config: $RENDERED_YAML"

# ─── .env betöltése a Windows oldalról (API kulcsokhoz) ─────────────
ENV_FILE="$AI_CORE_ROOT/config/.env"
if [[ -f "$ENV_FILE" ]]; then
    set -a
    # A CRLF eltávolítása (Windows-on szerkesztett fájloknál)
    eval "$(tr -d '\r' < "$ENV_FILE" | grep -E '^[A-Z_][A-Z0-9_]*=' || true)"
    set +a
    log ".env betöltve"
fi

# ─── Régi litellm folyamat leállítása ezen a porton ─────────────────
if [[ -f "$PID_FILE" ]]; then
    OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [[ -n "$OLD_PID" ]] && kill -0 "$OLD_PID" 2>/dev/null; then
        log "Régi litellm leállítása PID $OLD_PID"
        kill "$OLD_PID" 2>/dev/null || true
        sleep 1
    fi
    rm -f "$PID_FILE"
fi
pkill -f "litellm.*--port $LITELLM_PORT" 2>/dev/null || true
sleep 1

# ─── Indítás ────────────────────────────────────────────────────────
log "Indítás: $LITELLM_BIN --config $RENDERED_YAML --host 0.0.0.0 --port $LITELLM_PORT"

cd "$AI_CORE_ROOT"
nohup "$LITELLM_BIN" \
    --config "$RENDERED_YAML" \
    --host 0.0.0.0 \
    --port "$LITELLM_PORT" \
    --num_workers 1 \
    >> "$LOG_FILE" 2>&1 &

LITELLM_PID=$!
echo "$LITELLM_PID" > "$PID_FILE"
disown
log "LiteLLM PID: $LITELLM_PID"

# ─── Healthcheck loop ───────────────────────────────────────────────
log "Várakozás a $LITELLM_PORT port megnyitására..."
for i in $(seq 1 30); do
    if timeout 1 bash -c "</dev/tcp/localhost/$LITELLM_PORT" 2>/dev/null; then
        log "✓ LiteLLM él a $LITELLM_PORT porton (PID $LITELLM_PID)"
        exit 0
    fi
    if ! kill -0 "$LITELLM_PID" 2>/dev/null; then
        log "HIBA: a litellm folyamat meghalt"
        log "─── log utolsó 50 sora ───"
        tail -n 50 "$LOG_FILE"
        exit 2
    fi
    sleep 1
done

log "HIBA: 30 mp után sem nyílt meg a $LITELLM_PORT port"
log "Aktív portok a litellm PID alatt:"
ss -ltnp 2>/dev/null | grep "pid=$LITELLM_PID" || true
log "─── log utolsó 50 sora ───"
tail -n 50 "$LOG_FILE"
exit 3
