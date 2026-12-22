#!/usr/bin/env bash
# ============================================================
# 06 — Copie de la sauvegarde du Dell vers le nouveau HAOS
#  - agrandit le disque de la VM (+40 Go)
#  - agrandit la partition data HAOS hors-ligne (GPT + ext4)
#  - copie le tar 30 Go du Dell via scp direct (réseau local)
#  - au boot suivant, l'onboarding HA proposera la restauration
# Prérequis : mot de passe SSH du Dell (l'add-on Terminal & SSH)
# Usage : bash 06-copy-backup.sh
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

BACKUP_NAME="automatic_backup_2026_12_3_2026-12-22_20.47_16801565.tar"
DELL="root@192.168.1.143"
DISK="/dev/pve/vm-100-disk-1"

echo ">> 1/6  Arrêt propre de la VM 100"
if qm status 100 | grep -q running; then
  qm stop 100
  sleep 10
fi

echo ">> 0/6  Nettoyage des loop devices résiduels"
for L in $(losetup -j "${DISK}" | cut -d: -f1); do losetup -d "$L"; done
umount /mnt/haos-data 2>/dev/null || true
command -v parted >/dev/null || apt-get install -y parted >/dev/null
command -v sgdisk >/dev/null || apt-get install -y gdisk >/dev/null

echo ">> 2/6  Agrandissement du disque VM (+40 Go)"
qm resize 100 sata0 +40G

echo ">> 3/6  Montage hors-ligne de la partition data HAOS"
LO=$(losetup -f --show -P "${DISK}")
sleep 1
lsblk -o NAME,SIZE,PARTLABEL "${LO}"
PDATA=$(lsblk -plno NAME,PARTLABEL "${LO}" | grep -i 'hassos-data' | awk '{print $1}' | head -1)
[ -n "$PDATA" ] || { echo "!! Partition hassos-data introuvable — collez-moi le lsblk ci-dessus"; losetup -d "${LO}"; exit 1; }
echo "   Partition data : ${PDATA}"

echo ">> 4/6  Agrandissement de la partition + filesystem"
PNUM=$(lsblk -plno NAME "${PDATA}" | grep -oP '\d+$')
sgdisk -e "${LO}" >/dev/null
parted -s "${LO}" resizepart "${PNUM}" 100%
e2fsck -fy "${PDATA}" || true
resize2fs "${PDATA}"

echo ">> 5/6  Copie de la sauvegarde (30,4 Go via scp — ~5 min à 100 Mo/s, mot de passe SSH du Dell demandé)"
mkdir -p /mnt/haos-data
mount "${PDATA}" /mnt/haos-data
df -h /mnt/haos-data
mkdir -p /mnt/haos-data/supervisor/backup
scp "${DELL}:/backup/${BACKUP_NAME}" /mnt/haos-data/supervisor/backup/
ls -lh /mnt/haos-data/supervisor/backup/

echo ">> 6/6  Démontage + redémarrage de la VM"
umount /mnt/haos-data
losetup -d "${LO}"
qm start 100

echo ""
echo "=============================================================="
echo " Sauvegarde copiée dans la VM."
echo " Ouvrez http://<ip-vm>:8123 -> Onboarding ->"
echo " 'Restaurer à partir d'une sauvegarde' -> la sauvegarde"
echo " automatique du ${BACKUP_NAME%%_2*} doit apparaître dans la liste."
echo "=============================================================="
