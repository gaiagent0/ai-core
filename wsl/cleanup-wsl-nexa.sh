#!/usr/bin/env bash
# wsl/cleanup-wsl-nexa.sh
# A WSL-be telepített Nexa SDK eltávolítása.
# A Windows-os Nexa NEM érintett — az NPU csak Windows-on érhető el.

set -e

echo "=== WSL Nexa takarítás ==="

# pip-pel telepített nexa csomagok
echo ""
echo "[1/3] pip nexa csomagok eltávolítása..."
pip3 list 2>/dev/null | grep -i 'nexa' | awk '{print $1}' | while read pkg; do
    if [[ -n "$pkg" ]]; then
        echo "  - $pkg eltávolítása"
        pip3 uninstall -y "$pkg" 2>&1 | tail -n 1
    fi
done

# pipx
if command -v pipx >/dev/null 2>&1; then
    echo ""
    echo "[2/3] pipx nexa csomagok..."
    pipx list 2>/dev/null | grep -i 'nexa' | awk '{print $2}' | while read pkg; do
        [[ -n "$pkg" ]] && pipx uninstall "$pkg" || true
    done
fi

# /usr/local/bin/nexa, ~/.local/bin/nexa, és a model cache
echo ""
echo "[3/3] bináris és cache törlése..."
for path in /usr/local/bin/nexa /usr/local/bin/nexa-cli ~/.local/bin/nexa ~/.local/bin/nexa-cli; do
    if [[ -e "$path" ]]; then
        echo "  - $path törlése"
        rm -f "$path" 2>/dev/null || sudo rm -f "$path" 2>/dev/null || true
    fi
done

# Cache könyvtárak
for cache in ~/.nexa ~/.cache/nexa ~/nexa_models; do
    if [[ -d "$cache" ]]; then
        echo "  - $cache (méret: $(du -sh "$cache" 2>/dev/null | cut -f1)) törlése"
        rm -rf "$cache"
    fi
done

# Ellenőrzés
echo ""
if command -v nexa >/dev/null 2>&1; then
    echo "FIGY: nexa még mindig elérhető: $(which nexa)"
    echo "       — kézzel távolítsd el."
else
    echo "✓ WSL Nexa teljesen eltávolítva. A Windows-os Nexa változatlan."
fi
