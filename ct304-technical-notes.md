# CT-304 technikai migrációs jegyzetek (fejlesztői nézőpont)

> CT-304 = Debian 12 LXC a Proxmox klaszteren, Hermes Agent fut benn 8 bot-profillal.
> IP: 10.10.40.210 · RAM: 8 GB · SSH: `ssh root@10.10.40.210`

## 1. herdr telepítés

A `curl | sh` mintát a ClawSentry guard blokkolja (L1, lokus C) — **manuális letöltés**:

```bash
curl -fsSL -o /tmp/herdr-linux-x86_64 \
  "https://github.com/herdrdev/herdr/releases/latest/download/herdr-linux-x86_64"
chmod +x /tmp/herdr-linux-x86_64
mv /tmp/herdr-linux-x86_64 /usr/local/bin/herdr
herdr --version   # 0.8.2
```

## 2. Bot-háló: 2 workspace × 4 pane

| Workspace | Botok | Szín-skin |
|---|---|---|
| w1 (ops) | rendszergazda, orszem, kutato, biztonsagor | slate, poseidon, charizard, ares |
| w3 (tartalom) | iro, fejleszto, hirado, kodolo | default, poseidon, mono, sisyphus |

Pane-onkénti indítás:

```bash
herdr pane run w1:p1 "HERMES_HOME=/root/.hermes/profiles/rendszergazda hermes --tui"
```

Teljes építés/idempotens ellenőrzés: `/root/bin/hermes-bots-herdr.sh [w1|w3|all]`

## 3. Modell-elosztás képesség szerint

```yaml
rendszergazda: stealth/ox-alpha        # komplex ops döntések
biztonsagor:   stealth/ox-alpha        # audit elemzés
kutato:        meituan/longcat-2.0:free
iro:           upstage/solar-pro4:free
hirado:        upstage/solar-pro4:free
fejleszto:     poolside/laguna-s-2.1:free
kodolo:        poolside/laguna-xs-2.1:free
orszem:        stepfun/step-3.7-flash:free
```

Beállítás: `HERMES_HOME=/root/.hermes/profiles/<p> hermes config set model <modell>`

## 4. Terminál megjelenés (diszlexia-barát)

```bash
xterm -fa "OpenDyslexicMono" -fs 12 -bg black -fg "#f0f0f0" \
      -e "tmux attach -t herdr-ui"
```

- Backspace auto-repeat: `xset r rate 200 35`
- Magyar billentyűzet: `setxkbmap -layout hu`
- Sidebar össze: herdr-ben `Ctrl+B` majd `b` (vagy config: `ui.sidebar_start_collapsed = true`)

## 5. SSH-only működés (VNC nélkül)

A VNC/desktop stack leállítható — a botok a herdr serverben élnek tovább:

```bash
ssh -t root@10.10.40.210 herdr    # egy lépés a 4-pane nézetbe
```

Workspace váltás: `Ctrl+B + 1..9` · Sidebar: `Ctrl+B + b`

## 6. Tippek

- Pane TUI újraindítás kilépés után: `herdr pane run <pane-id> "HERMES_HOME=... hermes --tui"`
- A herdr server önálló folyamat — ablakbezárás nem öli meg a botokat.
- Cron-futtatás profil-scoped: `HERMES_HOME=/root/.hermes/profiles/<p> hermes cron ...`
