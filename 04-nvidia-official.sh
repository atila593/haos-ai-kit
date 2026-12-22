#!/usr/bin/env bash
# ============================================================
# 04 — Driver NVIDIA officiel (kernel récents / PVE 9+)
# À utiliser si le driver Debian (nvidia-kernel-dkms 550)
# refuse de compiler sur le kernel Proxmox — c'est le cas sur
# kernel 7.0 (API modifiées). Le .run NVIDIA officiel gère
# les kernels récents et se met à jour via DKMS.
# Usage : bash 04-nvidia-official.sh
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

echo ">> 1/5  Retrait du driver Debian (qui ne compile pas sur ce kernel)"
dkms remove nvidia-current/550.163.01 --all 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt-get purge -y \
  nvidia-driver nvidia-driver-bin nvidia-driver-libs nvidia-kernel-dkms \
  nvidia-kernel-common nvidia-kernel-support nvidia-alternative \
  nvidia-legacy-check nvidia-smi nvidia-settings nvidia-modprobe \
  nvidia-vdpau-driver nvidia-vulkan-common nvidia-vulkan-icd \
  nvidia-egl-common nvidia-egl-icd xserver-xorg-video-nvidia \
  libnvcuvid1 libnvidia-encode1 libcuda1 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt-get autoremove -y 2>/dev/null || true
rm -rf /var/lib/dkms/nvidia-current

echo ">> 2/5  Recherche du dernier driver NVIDIA officiel"
LATEST=""
for DIR in "https://download.nvidia.com/XFree86/Linux-x86_64" \
           "https://us.download.nvidia.com/XFree86/Linux-x86_64"; do
  LATEST=$(curl -fsSL "${DIR}/" 2>/dev/null \
    | grep -oP 'NVIDIA-Linux-x86_64-\K[0-9]+\.[0-9]+(\.[0-9]+)?' \
    | sort -uV | tail -1) || true
  [ -n "$LATEST" ] && break
done
[ -n "$LATEST" ] || { echo "!! Impossible de lister les versions sur download.nvidia.com"; exit 1; }
FILE="NVIDIA-Linux-x86_64-${LATEST}.run"
echo "   Driver : ${LATEST}"

echo ">> 3/5  Téléchargement (~300 Mo, 1-3 min)"
curl -fL "https://download.nvidia.com/XFree86/Linux-x86_64/${LATEST}/${FILE}" -o "/tmp/${FILE}"

echo ">> 4/5  Installation silencieuse + DKMS (3-6 min de compilation)"
sh "/tmp/${FILE}" --silent --dkms --no-questions --disable-nouveau
rm -f "/tmp/${FILE}"

echo ">> 5/5  Chargement + test"
depmod -a
modprobe nvidia 2>/dev/null || {
  echo "!! modprobe a échoué — reboot recommandé puis relancez 'nvidia-smi'"
  exit 0
}

if nvidia-smi; then
  echo ""
  echo "=============================================="
  echo " GPU OK (driver officiel NVIDIA + DKMS)."
  echo " Passez à : bash 02-deploy-stack.sh"
  echo "=============================================="
else
  echo "!! nvidia-smi ne répond pas après chargement."
  echo "   Rebootez puis relancez 'nvidia-smi'. On déboguera si besoin."
  exit 1
fi
