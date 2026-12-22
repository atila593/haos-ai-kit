#!/usr/bin/env bash
# ============================================================
# 05 — Bascule du kernel Proxmox 7.0 -> 6.14 (GRUB)
# Le kernel 7.0 de PVE 9 casse la compilation des drivers
# NVIDIA actuels (API modifiées). Le kernel 6.14 est antérieur
# aux drivers 580.x : compatibilité assurée. Le 7.0 reste
# installé (secours), seul le boot par défaut change.
# Usage : bash 05-pve-kernel-614.sh   PUIS reboot
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

KVER="6.14.11-4-pve"

echo ">> 1/4  Installation du kernel ${KVER} + headers"
apt-get install -y "proxmox-kernel-${KVER}-signed" "proxmox-headers-${KVER}"

echo ">> 2/4  Configuration de GRUB : boot par défaut sur ${KVER}"
update-grub >/dev/null 2>&1
TITLE=$(grep -oP "menuentry '\KProxmox VE GNU/Linux, with Linux ${KVER}(?=')" \
  /boot/grub/grub.cfg | head -1) || true
[ -n "$TITLE" ] || {
  echo "!! Entrée GRUB '${KVER}' introuvable."
  echo "   Collez-moi la sortie de : grep menuentry /boot/grub/grub.cfg | head -6"
  exit 1
}
if grep -q "^submenu " /boot/grub/grub.cfg; then
  DEF="Advanced options for Proxmox VE GNU/Linux>${TITLE}"
else
  DEF="${TITLE}"
fi
sed -i "s|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"${DEF}\"|" /etc/default/grub
update-grub >/dev/null 2>&1
echo "   GRUB_DEFAULT=${DEF}"

echo ">> 3/4  Protection du kernel 6.14 (pas d'autoremove)"
apt-mark hold "proxmox-kernel-${KVER}-signed" "proxmox-headers-${KVER}" >/dev/null || true

echo ">> 4/4  Terminé."
echo "   -> Lancez : reboot"
echo "   -> Puis vérifiez : uname -r   (doit afficher ${KVER})"
echo "   -> Enfin : bash 04-nvidia-official.sh"
