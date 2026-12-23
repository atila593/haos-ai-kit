#!/usr/bin/env bash
# ============================================================
# 08 — Kiosk ViewSonic PLAN B : Chromium sur l'hôte Proxmox
#  - utilise la RTX 4070 (déjà pilotée par l'hôte) pour l'affichage
#  - ViewSonic branché sur le HDMI de la RTX, tactile en USB (natif)
#  - X + openbox + Chromium plein écran vers Home Assistant
# Usage : bash 08-kiosk-host.sh
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root sur le nœud Proxmox"; exit 1; }

HA_URL="${HA_URL:-http://192.168.1.143}"
RUN_FILE=$(ls /root/kit/NVIDIA-Linux-x86_64-*.run 2>/dev/null | head -1 || true)

echo ">> 1/6  Paquets graphiques"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq xserver-xorg xserver-xorg-input-libinput \
  xserver-xorg-core x11-xserver-utils openbox chromium xinit fonts-liberation

echo ">> 2/6  Vérification du module X NVIDIA"
if [ ! -f /usr/lib/xorg/modules/drivers/nvidia_drv.so ]; then
  [ -n "$RUN_FILE" ] || { echo "!! nvidia_drv.so absent et .run introuvable dans /root/kit"; exit 1; }
  echo "   Réinstallation du pilote (modules X au bon endroit)..."
  bash "$RUN_FILE" --silent --no-kernel-modules \
    --x-module-path=/usr/lib/xorg/modules \
    --x-library-path=/usr/lib/x86_64-linux-gnu \
    --no-questions --ui=none
fi
ls -la /usr/lib/xorg/modules/drivers/nvidia_drv.so

echo ">> 3/6  Configuration X (driver nvidia, écran auto)"
mkdir -p /etc/X11/xorg.conf.d
cat > /etc/X11/xorg.conf.d/10-kiosk.conf <<'EOF'
Section "Device"
    Identifier  "nvidia0"
    Driver      "nvidia"
    VendorName  "NVIDIA"
    Option      "AllowEmptyInitialConfiguration" "true"
    Option      "Interactive" "false"
EndSection

Section "Monitor"
    Identifier  "Monitor0"
    Option      "DPMS" "false"
EndSection

Section "Screen"
    Identifier  "Screen0"
    Device      "nvidia0"
    Monitor     "Monitor0"
    DefaultDepth 24
    Option      "MetaModes" "1920x1080_60 +0+0"
    SubSection  "Display"
        Depth    24
        Modes    "1920x1080" "1366x768" "1024x768"
    EndSubSection
EndSection
EOF

echo ">> 4/6  Session openbox (pas de veille + Chromium kiosk)"
cat > /root/kiosk-openbox.sh <<EOF
#!/bin/sh
xset s off -dpms
xset s noblank
exec openbox-session
EOF
chmod +x /root/kiosk-openbox.sh
mkdir -p /root/.config/openbox
cat > /root/.config/openbox/autostart <<EOF
chromium --kiosk --noerrdialogs --disable-session-crashed-bubble \
  --disable-infobars --start-fullscreen --incognito ${HA_URL} &
EOF

echo ">> 5/6  Service kiosk (X sur tty1, redémarrage auto)"
cat > /etc/systemd/system/kiosk.service <<'EOF'
[Unit]
Description=Kiosk Chromium (RTX) vers Home Assistant
After=multi-user.target graphical.target
Conflicts=getty@tty1.service

[Service]
Type=simple
User=root
ExecStart=/usr/bin/xinit /root/kiosk-openbox.sh -- /usr/bin/X :0 vt1 -nolisten tcp -verbose 3
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable kiosk.service

echo ">> 6/6  Démarrage"
systemctl restart kiosk.service || true
sleep 8
systemctl is-active kiosk.service || true

echo ""
echo "=============================================================="
echo " Kiosk installé sur l'hôte (RTX)."
echo " 1) Branchez le ViewSonic sur le HDMI de la RTX 4070"
echo "    (pas la carte mère !) et rallumez-le."
echo " 2) Le tactile USB fonctionne nativement (libinput)."
echo " Diagnostic : systemctl status kiosk ; journalctl -u kiosk -n 30"
echo " Arrêt kiosk : systemctl disable --now kiosk.service"
echo "=============================================================="
