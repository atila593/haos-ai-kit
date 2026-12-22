#!/usr/bin/env bash
# ============================================================
# Fabrique une ISO Proxmox "zéro clic" à partir de answer.toml
# À lancer sur N'IMPORTE QUEL Linux (pas sur le PC cible),
# avec l'ISO officielle Proxmox VE téléchargée :
#   https://www.proxmox.com/en/downloads
# Usage : bash make-autoinstall-iso.sh proxmox-ve_*.iso
# Résultat : <iso>_auto.iso à flasher sur le SSD d'install.
# ============================================================
set -euo pipefail
cd "$(dirname "$0")"

ISO_IN="${1:-}"
[ -n "$ISO_IN" ] && [ -f "$ISO_IN" ] || { echo "usage : $0 <proxmox-ve_*.iso>"; exit 1; }

if ! command -v proxmox-auto-install-assistant >/dev/null 2>&1; then
  CODENAME=$(. /etc/os-release; echo "${VERSION_CODENAME:?}")
  echo ">> Installation de proxmox-auto-install-assistant (dépôt PVE)"
  echo "deb http://download.proxmox.com/debian/pve ${CODENAME} pve-no-subscription" \
    > /etc/apt/sources.list.d/pve-no-subscription.list
  apt-get update
  apt-get install -y proxmox-auto-install-assistant
fi

echo ">> Injection du fichier de réponse dans l'ISO"
proxmox-auto-install-assistant prepare-iso "${ISO_IN}" --answer-file "$(pwd)/answer.toml"

OUT="${ISO_IN%.iso}_auto.iso"
[ -f "$OUT" ] && echo ""
echo "=============================================================="
echo " ISO prête : ${OUT}"
echo " Flashez-la sur le SSD d'install (dd/Etcher/Rufus), bootez le"
echo " PC dessus, et l'installation se fait toute seule (~10 min)."
echo " Puis : ssh root@<ip-définie-dans-answer.toml> et passez à"
echo " 01-host-setup.sh"
echo "=============================================================="
