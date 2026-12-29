#!/usr/bin/env bash
# package.sh — gera os pacotes de distribuição em dist/
#   fzmacscript-linux-<versão>.tar.gz    (host Proxmox / launcher Linux)
#   fzmacscript-windows-<versão>.zip     (launcher PowerShell, CRLF no .ps1)
#   SHA256SUMS
# uso: tools/package.sh <versão>
set -euo pipefail

VER=${1:?uso: tools/package.sh <versão>}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
rm -rf "$DIST"; mkdir -p "$DIST"

COMMON=(pve-macos-legacy.sh install.sh urls.conf lib/apm_hfs.py lib/oc_legacy_patch.py
        opencore HOWTO-macos-snow-leopard-proxmox.md HOWTO-macos-snow-leopard-proxmox.en.md
        README.md README.pt-BR.md CHANGELOG.md CITATION.cff .zenodo.json LICENSE)

# Linux
L="$STAGE/fzmacscript-$VER"
mkdir -p "$L"
(cd "$ROOT" && cp -r --parents "${COMMON[@]}" linux "$L/")
chmod +x "$L"/pve-macos-legacy.sh "$L"/install.sh "$L"/linux/*.sh
tar -C "$STAGE" -czf "$DIST/fzmacscript-linux-$VER.tar.gz" "fzmacscript-$VER"

# Windows
W="$STAGE/win/fzmacscript-$VER"
mkdir -p "$W"
(cd "$ROOT" && cp -r --parents "${COMMON[@]}" windows "$W/")
sed -i 's/\r$//; s/$/\r/' "$W/windows/fzmacscript.ps1"
(cd "$STAGE/win" && python3 - "$DIST/fzmacscript-windows-$VER.zip" "fzmacscript-$VER" <<'EOF'
import os, sys, zipfile
out, top = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for d, _, files in os.walk(top):
        for f in sorted(files):
            p = os.path.join(d, f)
            z.write(p, p)
EOF
)

(cd "$DIST" && sha256sum ./*.tar.gz ./*.zip > SHA256SUMS)
ls -l "$DIST"; cat "$DIST/SHA256SUMS"
