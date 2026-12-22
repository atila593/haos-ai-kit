#!/usr/bin/env bash
# ============================================================
# 03 — Vérification complète de la stack
# Usage : bash 03-check.sh
# ============================================================
set -uo pipefail
cd "$(dirname "$0")"
source config.env

FAIL=0

echo "=== 1/5  GPU sur l'hôte Proxmox ==="
if nvidia-smi >/dev/null 2>&1; then nvidia-smi | head -15; else echo "!! nvidia-smi KO sur l'hôte"; FAIL=1; fi

echo ""
echo "=== 2/5  GPU dans le LXC ai-gpu ==="
if pct exec "${AI_LXC_ID}" -- nvidia-smi >/dev/null 2>&1; then
  pct exec "${AI_LXC_ID}" -- nvidia-smi | head -15
else
  echo "!! nvidia-smi KO dans le LXC (vérifiez le passthrough dans /etc/pve/lxc/${AI_LXC_ID}.conf)"; FAIL=1
fi

echo ""
echo "=== 3/5  VM HAOS ==="
qm status "${HAOS_VM_ID}" 2>/dev/null || { echo "!! VM HAOS absente"; FAIL=1; }

echo ""
echo "=== 4/5  Ollama (${AI_IP}:11434) ==="
TAGS=$(curl -fsS --max-time 10 "http://${AI_IP}:11434/api/tags" 2>/dev/null || true)
if [ -n "$TAGS" ]; then
  echo "$TAGS" | grep -oP '"name":\s*"\K[^"]*'
else
  echo "!! Ollama ne répond pas"; FAIL=1
fi

echo ""
echo "=== 5/5  Frigate (${AI_IP}:5000) ==="
VER=$(curl -fsS --max-time 10 "http://${AI_IP}:5000/api/version" 2>/dev/null || true)
if [ -n "$VER" ]; then echo "Frigate version : ${VER}"; else echo "!! Frigate ne répond pas (consultez : pct exec ${AI_LXC_ID} -- docker logs frigate)"; FAIL=1; fi

echo ""
[ "$FAIL" -eq 0 ] && echo ">>> TOUT EST OK" || echo ">>> Des points à corriger — copiez ce rapport pour le dépannage"
exit "$FAIL"
