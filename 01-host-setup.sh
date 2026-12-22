#!/usr/bin/env bash
# ============================================================
# 01 — Préparation du nœud Proxmox (dépôts + driver NVIDIA)
# À lancer en root SUR LE NOUVEAU PC, une fois Proxmox installé.
# Usage : bash 01-host-setup.sh
# ============================================================
set -euo pipefail
cd "$(dirname "$0")"
source config.env

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

CODENAME=$(. /etc/os-release; echo "${VERSION_CODENAME:?}")
echo ">> Debian $CODENAME détecté"

echo ">> 1/4  Désactivation du dépôt enterprise (sans abonnement) + ajout no-subscription et non-free"
rm -f /etc/apt/sources.list.d/pve-enterprise.list \
      /etc/apt/sources.list.d/pve-enterprise.sources \
      /etc/apt/sources.list.d/ceph-enterprise.list \
      /etc/apt/sources.list.d/ceph-enterprise.sources \
      /etc/apt/sources.list.d/ceph.list \
      /etc/apt/sources.list.d/ceph.sources \
      /etc/apt/sources.list.d/pve-no-subscription.list
echo "deb http://download.proxmox.com/debian/pve ${CODENAME} pve-no-subscription" \
  > /etc/apt/sources.list.d/pve-no-subscription.list
cat > /etc/apt/sources.list.d/nonfree.list <<EOF
deb http://deb.debian.org/debian ${CODENAME} non-free
deb http://security.debian.org/debian-security ${CODENAME}-security non-free
EOF
apt-get update

echo ">> 2/4  Installation des outils, git et en-têtes kernel"
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  git curl ca-certificates pve-headers dkms build-essential

echo ">> 3/4  Driver NVIDIA sans casser pve-firmware (paquet factice GSP)"
apt-get install -y --no-install-recommends equivs
if ! dpkg -L pve-firmware 2>/dev/null | grep -qi 'nvidia.*gsp'; then
  echo "   extraction du firmware GSP depuis le paquet Debian (sans l'installer)"
  rm -f firmware-nvidia-gsp_*.deb
  apt-get download firmware-nvidia-gsp
  rm -rf /tmp/gspfw && mkdir -p /tmp/gspfw
  dpkg -x firmware-nvidia-gsp_*.deb /tmp/gspfw
  mkdir -p /lib/firmware
  if [ -d /tmp/gspfw/usr/lib/firmware ]; then
    cp -a /tmp/gspfw/usr/lib/firmware/. /lib/firmware/
  elif [ -d /tmp/gspfw/lib/firmware ]; then
    cp -a /tmp/gspfw/lib/firmware/. /lib/firmware/
  else
    echo "!! firmware GSP introuvable dans le paquet"; exit 1
  fi
  rm -rf /tmp/gspfw firmware-nvidia-gsp_*.deb
fi
cat > /tmp/gsp-dummy.ctl <<'EOF'
Section: kernel
Priority: optional
Package: firmware-nvidia-gsp
Version: 1
Description: dummy (contenu reel fourni par pve-firmware / extraction manuelle)
EOF
equivs-build /tmp/gsp-dummy.ctl >/dev/null
dpkg -i firmware-nvidia-gsp_1_all.deb
rm -f firmware-nvidia-gsp_1_all.deb /tmp/gsp-dummy.ctl
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  nvidia-driver nvidia-smi nvidia-modprobe nvidia-persistenced
depmod -a

echo ">> 4/4  Chargement du module + test"
modprobe nvidia 2>/dev/null || {
  echo "!! modprobe a échoué (normal si le DKMS vient de compiler)."
  echo ">> REBOOTEZ maintenant, puis relancez : nvidia-smi"
  echo ">> Si nvidia-smi fonctionne après reboot, passez à 02-deploy-stack.sh"
  exit 0
}

if nvidia-smi; then
  echo ""
  echo "=============================================="
  echo " GPU OK. Passez à : bash 02-deploy-stack.sh"
  echo "=============================================="
else
  echo "!! nvidia-smi ne répond pas : rebootez puis relancez 'nvidia-smi'."
  echo "   Si ça ne marche toujours pas, on déboguera ensemble."
  exit 1
fi
