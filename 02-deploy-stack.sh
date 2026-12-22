#!/usr/bin/env bash
# ============================================================
# 02 — Déploiement complet de la stack :
#   - VM HAOS (Home Assistant Operating System)
#   - LXC Debian "ai-gpu" : Docker + Frigate (GPU) + Ollama (GPU)
#   - Passthrough RTX 4070 + iGPU VAAPI dans le LXC
# À lancer en root sur le nœud Proxmox, APRÈS 01-host-setup.sh.
# Usage : bash 02-deploy-stack.sh
# Durée : 20-40 min (téléchargements).
# ============================================================
set -euo pipefail
cd "$(dirname "$0")"
source config.env
KIT_DIR="$(pwd)"

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }
nvidia-smi >/dev/null 2>&1 || { echo "!! nvidia-smi ne fonctionne pas : lancez/terminez d'abord 01-host-setup.sh"; exit 1; }

# ------------------------------------------------------------
# A. VM HAOS
# ------------------------------------------------------------
echo ">> A/1  Téléchargement de la dernière image HAOS"
HAOS_URL=""
TAG=$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
  https://github.com/home-assistant/operating-system/releases/latest 2>/dev/null \
  | grep -oP 'tag/\K[0-9]+\.[0-9]+') || true
UA="Mozilla/5.0"
BASE_OS="https://github.com/home-assistant/operating-system"

echo ">> A/1  Recherche de la dernière image HAOS x86_64 disponible"
TAGS=$(curl -fsSL -A "$UA" "${BASE_OS}/releases" 2>/dev/null \
  | grep -oP 'releases/tag/\K[0-9]+\.[0-9]+' | sort -urV | head -8) || true
[ -n "$TAGS" ] && TAGS="$TAGS 18.5 16.2"
HAOS_URL=""
TAG=""
for T in $TAGS; do
  A=$(curl -fsSL -A "$UA" "${BASE_OS}/releases/expanded_assets/${T}" 2>/dev/null \
    | grep -oP 'href="[^"]*releases/download/[^"]*"' | sed 's/^href="//; s/"$//' \
    | grep 'qcow2' | grep -E 'ova|x86_64' | grep -v 'aarch64' | head -1) || true
  if [ -n "$A" ]; then
    case "$A" in
      https://*) HAOS_URL="$A" ;;
      *)         HAOS_URL="https://github.com${A}" ;;
    esac
    TAG="$T"
    break
  fi
done
if [ -z "$HAOS_URL" ]; then
  echo "   (redirection indisponible, essai API GitHub)"
  HAOS_URL=$(curl -fsSL https://api.github.com/repos/home-assistant/operating-system/releases/latest 2>/dev/null \
    | grep -oP '"browser_download_url":\s*"\K[^"]*haos_ova-[0-9.]+\.qcow2\.xz' | head -1) || true
fi
[ -n "$HAOS_URL" ] || {
  echo "!! Impossible de trouver l'URL HAOS (GitHub injoignable ou rate-limit)."
  echo "   Vérifiez : curl -sSI https://github.com/home-assistant/operating-system/releases/latest"
  exit 1
}
echo "   Version : ${TAG}   URL : ${HAOS_URL}"
curl -fL "${HAOS_URL}" -o /tmp/haos.qcow2.xz
unxz -f /tmp/haos.qcow2.xz

if qm status "${HAOS_VM_ID}" >/dev/null 2>&1; then
  echo ">> A/2  VM ${HAOS_VM_ID} existe déjà, on garde"
else
  echo ">> A/2  Création de la VM HAOS ${HAOS_VM_ID}"
  qm create "${HAOS_VM_ID}" --name haos \
    --cores "${HAOS_CORES}" --memory "${HAOS_MEM_MB}" \
    --bios ovmf --machine q35 --cpu host --ostype l26 \
    --efidisk0 local-lvm:1 \
    --net0 virtio,bridge=vmbr0 \
    --onboot 1 --boot order=scsi0 --vga std --serial0 socket
  qm importdisk "${HAOS_VM_ID}" /tmp/haos.qcow2 local-lvm
  HAOS_DISK=$(qm config "${HAOS_VM_ID}" | grep '^unused0:' | awk '{print $2}')
  qm set "${HAOS_VM_ID}" --scsi0 "${HAOS_DISK},discard=on,ssd=1"
fi
qm start "${HAOS_VM_ID}" 2>/dev/null || true
echo ">> VM HAOS démarrée (premier boot : ~2-5 min, puis http://${HAOS_IP:-<ip-dhcp>}:8123)"

# ------------------------------------------------------------
# B. LXC ai-gpu
# ------------------------------------------------------------
echo ">> B/1  Téléchargement du template Debian 12"
pveam update
TEMPLATE=$(pveam available --section system | grep 'debian-12-standard' | sort | tail -1 | awk '{print $2}')
[ -n "$TEMPLATE" ] || { echo "!! Template Debian 12 introuvable"; exit 1; }
pveam download local "${TEMPLATE}"

if pct status "${AI_LXC_ID}" >/dev/null 2>&1; then
  echo ">> B/2  LXC ${AI_LXC_ID} existe déjà, on garde"
else
  echo ">> B/2  Création du LXC ${AI_LXC_ID} (privilégié, requis pour le GPU)"
  pct create "${AI_LXC_ID}" "local:vztmpl/${TEMPLATE}" \
    --hostname ai-gpu \
    --cores "${AI_CORES}" --memory "${AI_MEM_MB}" --swap 512 \
    --rootfs "local-lvm:${AI_DISK_GB}" \
    --net0 "name=eth0,bridge=vmbr0,ip=${AI_IP}/24,gw=${GATEWAY}" \
    --unprivileged 0 --features nesting=1 \
    --onboot 1 --timezone "${TIMEZONE}"
fi

# Passthrough GPU (majors détectés dynamiquement)
MAJ_NVIDIA=$(awk '$2=="nvidia-frontend"||$2=="nvidia"{print $1}' /proc/devices | head -1)
MAJ_UVM=$(awk '$2=="nvidia-uvm"{print $1}' /proc/devices)
LXC_CONF="/etc/pve/lxc/${AI_LXC_ID}.conf"
if ! grep -q 'GPU NVIDIA' "${LXC_CONF}"; then
  echo ">> B/3  Ajout du passthrough GPU dans ${LXC_CONF}"
  {
    echo ""
    echo "# GPU NVIDIA (RTX 4070) + iGPU VAAPI"
    [ -n "${MAJ_NVIDIA}" ] && echo "lxc.cgroup2.devices.allow: c ${MAJ_NVIDIA}:* rwm"
    [ -n "${MAJ_UVM}" ] && echo "lxc.cgroup2.devices.allow: c ${MAJ_UVM}:* rwm"
    echo "lxc.cgroup2.devices.allow: c 226:* rwm"
    echo "lxc.mount.entry: /dev/nvidia0 dev/nvidia0 none bind,optional,create=file"
    echo "lxc.mount.entry: /dev/nvidiactl dev/nvidiactl none bind,optional,create=file"
    echo "lxc.mount.entry: /dev/nvidia-uvm dev/nvidia-uvm none bind,optional,create=file"
    echo "lxc.mount.entry: /dev/nvidia-uvm-tools dev/nvidia-uvm-tools none bind,optional,create=file"
    echo "lxc.mount.entry: /dev/dri dev/dri none bind,optional,create=dir"
  } >> "${LXC_CONF}"
fi
pct stop "${AI_LXC_ID}" 2>/dev/null || true
pct start "${AI_LXC_ID}"
sleep 5

# ------------------------------------------------------------
# C. Docker + NVIDIA toolkit dans le LXC
# ------------------------------------------------------------
echo ">> C/1  Docker dans le LXC (2-3 min)"
pct exec "${AI_LXC_ID}" -- bash -c "apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates gnupg udev xz-utils"
pct exec "${AI_LXC_ID}" -- bash -c "curl -fsSL https://get.docker.com | sh"

echo ">> C/2  NVIDIA Container Toolkit"
pct exec "${AI_LXC_ID}" -- bash -c '
set -e
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
  | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
  | sed "s#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g" \
  > /etc/apt/sources.list.d/nvidia-container-toolkit.list
apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y nvidia-container-toolkit
nvidia-ctk runtime configure --runtime=docker
systemctl restart docker'

echo ">> C/2b  Bibliothèques du driver NVIDIA dans le LXC (userspace 580.82.07)"
cat > /tmp/lxc-nvidia-libs.sh <<'EOS'
set -e
if command -v nvidia-smi >/dev/null 2>&1; then echo "   déjà présentes"; exit 0; fi
apt-get install -y -qq ca-certificates curl >/dev/null
cd /tmp
curl -fsSL -A "Mozilla/5.0" -o nvidia.run \
  "https://download.nvidia.com/XFree86/Linux-x86_64/580.82.07/NVIDIA-Linux-x86_64-580.82.07.run"
sh nvidia.run --silent --no-kernel-module --no-questions --ui=none --no-x-check --no-nouveau-check
rm -f nvidia.run
nvidia-smi | head -12
EOS
pct push "${AI_LXC_ID}" /tmp/lxc-nvidia-libs.sh /tmp/lxc-nvidia-libs.sh
pct exec "${AI_LXC_ID}" -- bash /tmp/lxc-nvidia-libs.sh

echo ">> C/3  Test GPU via Docker dans le LXC"
pct exec "${AI_LXC_ID}" -- docker run --rm --gpus all ubuntu:24.04 nvidia-smi || {
  echo "!! GPU non visible dans Docker. Diagnostic :"
  echo "   pct exec ${AI_LXC_ID} -- ls -l /dev/nvidia*"
  echo "   pct exec ${AI_LXC_ID} -- cat /etc/docker/daemon.json"
  exit 1
}

# ------------------------------------------------------------
# D. Stack Frigate + Ollama
# ------------------------------------------------------------
echo ">> D/1  Copie des fichiers de config dans /opt/ai"
pct exec "${AI_LXC_ID}" -- mkdir -p /opt/ai/frigate/storage
pct push "${AI_LXC_ID}" "${KIT_DIR}/lxc/docker-compose.yml" /opt/ai/docker-compose.yml
pct push "${AI_LXC_ID}" "${KIT_DIR}/lxc/frigate/config.yml" /opt/ai/frigate/config.yml
pct push "${AI_LXC_ID}" "${KIT_DIR}/config.env" /opt/ai/.env

echo ">> D/2  Lancement de Frigate + Ollama (téléchargement des images : 3-8 min)"
pct exec "${AI_LXC_ID}" -- bash -c "cd /opt/ai && docker compose up -d"
sleep 15

echo ">> D/3  Pré-téléchargement des modèles Ollama (qwen2.5vl:7b ≈ 6 Go)"
for M in ${OLLAMA_MODELS}; do
  echo "   - pull ${M}"
  pct exec "${AI_LXC_ID}" -- docker exec ollama ollama pull "${M}"
done

echo ""
echo "=============================================================="
echo " Déploiement terminé :"
echo "   HAOS      : http://${HAOS_IP:-<ip-dhcp-dans-votre-box>}:8123"
echo "   Frigate   : http://${AI_IP}:5000"
echo "   Ollama    : http://${AI_IP}:11434"
echo " Vérification : bash 03-check.sh"
echo "=============================================================="
