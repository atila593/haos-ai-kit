#!/usr/bin/env bash
# ============================================================
# 09 — Inventaire matériel de l'hôte Proxmox
#  (écrans, USB, tactile, satellite vocal, cartes son)
# Usage : bash 09-inventaire.sh
# ============================================================
set -uo pipefail

echo "=== 1/5  Cartes graphiques (PCI) ==="
lspci -nn | grep -iE 'vga|3d|display'

echo ""
echo "=== 2/5  Périphériques USB ==="
lsusb

echo ""
echo "=== 3/5  Sorties écran détectées (DRM) ==="
for f in /sys/class/drm/card*-*/status; do
  [ -e "$f" ] || continue
  printf '%s : %s\n' "$f" "$(cat "$f")"
done 2>/dev/null || echo "(aucune)"

echo ""
echo "=== 4/5  Périphériques d'entrée (tactile, claviers...) ==="
grep -E '^N: Name=' /proc/bus/input/devices | sed 's/^N: Name="//; s/"$//'

echo ""
echo "=== 5/5  Cartes son ==="
cat /proc/asound/cards 2>/dev/null || echo "(aucune)"

echo ""
echo "=== Fin — collez l'intégralité de cette sortie à l'agent ==="
