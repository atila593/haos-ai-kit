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
FILE=""
for LATEST in 580.82.07 580.65.06 575.64.03 570.153.02; do
  CAND="NVIDIA-Linux-x86_64-${LATEST}.run"
  CODE=$(curl -sSL -A "Mozilla/5.0" -o /dev/null -w "%{http_code}" \
    "https://download.nvidia.com/XFree86/Linux-x86_64/${LATEST}/${CAND}" 2>/dev/null) || true
  if [ "$CODE" = "200" ]; then
    FILE="$CAND"
    echo "   Driver disponible : ${LATEST}"
    break
  fi
done
[ -n "$FILE" ] || { echo "!! Aucun driver NVIDIA joignable sur download.nvidia.com"; exit 1; }

echo ">> 3/5  Téléchargement (~300 Mo, 1-3 min)"
LATEST="${FILE#NVIDIA-Linux-x86_64-}"
LATEST="${LATEST%.run}"
DOWNLOADED=0
for HOST in download.nvidia.com us.download.nvidia.com; do
  DIRURL="https://${HOST}/XFree86/Linux-x86_64/${LATEST}/"
  REALNAME=$(curl -fsSL -A "Mozilla/5.0" "${DIRURL}" 2>/dev/null \
    | grep -oP "NVIDIA-Linux-x86_64-[0-9]+\.[0-9]+(\.[0-9]+)?\.run" | head -1)
  [ -n "$REALNAME" ] || { echo "   (listing indisponible sur ${HOST}, essai direct)"; REALNAME="$FILE"; }
  echo "   Téléchargement de ${REALNAME} via ${HOST}"
  if curl -fL -A "Mozilla/5.0" "${DIRURL}${REALNAME}" -o "/tmp/${REALNAME}"; then
    FILE="$REALNAME"
    DOWNLOADED=1
    break
  fi
done
[ "$DOWNLOADED" = "1" ] || { echo "!! Échec du téléchargement sur les deux miroirs"; exit 1; }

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
