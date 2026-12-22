#!/usr/bin/env bash
# ============================================================
# 07 — Kiosk ViewSonic : préparation de la VM 102
#  - vérifie que l'iGPU Vega est bien réservé à VFIO
#  - télécharge l'ISO Debian 12 netinst
#  - crée la VM 102 "kiosk" (q35, UEFI, 4 Go, 16 Go disque)
#  - PAS de passthrough GPU au départ : on installe Debian
#    sur l'affichage virtuel, on branchera l'iGPU ensuite
# Usage : bash 07-kiosk.sh
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

echo ">> 1/4  Vérification VFIO sur l'iGPU"
DRIVER=$(lspci -nnk -s 30:00.0 | grep 'Kernel driver in use' | awk '{print $5}')
[ "$DRIVER" = "vfio-pci" ] || { echo "!! iGPU pas encore sur vfio-pci ($DRIVER) — vérifiez /etc/modprobe.d/vfio.conf"; exit 1; }
echo "   OK : $DRIVER"

echo ">> 2/4  Téléchargement de l'ISO Debian 12 netinst"
mkdir -p /var/lib/vz/template/iso
cd /var/lib/vz/template/iso
ISO=""
BASE=""
for SRC in "https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/" "https://mirrors.edge.kernel.org/debian-cd/current/amd64/iso-cd/"; do
  PAGE=$(curl -fsSL "$SRC" 2>/dev/null || true)
  ISO=$(printf '%s' "$PAGE" | grep -oP 'debian-1[12][0-9.]*-amd64-netinst\.iso' | sort -u | tail -1 || true)
  if [ -n "$ISO" ]; then BASE="$SRC"; echo "   Trouvé : $ISO (sur $SRC)"; break; fi
  echo "   Rien sur $SRC, essai du miroir suivant..."
done
[ -n "$ISO" ] || { echo "!! ISO introuvable — téléchargez manuellement debian-12-*-amd64-netinst.iso dans /var/lib/vz/template/iso/ puis relancez"; exit 1; }
if [ ! -f "$ISO" ]; then
  wget -q --show-progress "${BASE}${ISO}"
fi
echo "   ISO : $ISO"

echo ">> 3/4  Création de la VM 102 (kiosk)"
if qm status 102 >/dev/null 2>&1; then
  echo "!! VM 102 existe déjà — détruisez-la d'abord (qm destroy 102) pour repartir de zéro"
  exit 1
fi
qm create 102 \
  --name kiosk \
  --machine q35 \
  --bios ovmf \
  --efidisk0 local-lvm:1,format=raw \
  --cores 4 \
  --memory 4096 \
  --net0 virtio,bridge=vmbr0 \
  --scsihw virtio-scsi-single \
  --scsi0 local-lvm:16,ssd=1,discard=on \
  --ostype l26 \
  --agent enabled=1 \
  --onboot 1 \
  --boot order='scsi0;ide2'
qm set 102 --ide2 local-lvm:iso/${ISO},media=cdrom
qm set 102 --boot order='ide2;scsi0'

echo ">> 4/4  Démarrage de la VM"
qm start 102

echo ""
echo "=============================================================="
echo " VM kiosk 102 créée et démarrée."
echo " Ouvrez : VM 102 -> Console (noVNC) et installez Debian :"
echo "  - Graphical install / langue FR, pays FR, clavier FR"
echo "  - Nom de machine : kiosk"
echo "  - Mot de passe root : le vôtre"
echo "  - Disque : entire disk (pas de LVM nécessaire)"
echo "  - Miroir : deb.debian.org"
echo "  - Sélection logicielle : NE COCHER AUCUN bureau,"
echo "    cocher juste « SSH server » + « standard system utilities »"
echo "  - GRUB sur /dev/sda"
echo " Au premier boot, donnez une IP fixe .52 au kiosk puis lancez"
echo " dans la VM : bash <(curl -s https://raw.githubusercontent.com/atila593/haos-ai-kit/main/kiosk/setup-kiosk.sh)"
echo "=============================================================="
