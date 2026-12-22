#!/usr/bin/env bash
# ============================================================
# setup-kiosk.sh — À LANCER DANS LA VM DEBIAN (kiosk)
# Installe : X, openbox, Chromium, autologin + kiosk plein écran
# vers Home Assistant (http://192.168.1.143:8123)
# Usage : bash <(curl -s https://raw.githubusercontent.com/atila593/haos-ai-kit/main/kiosk/setup-kiosk.sh)
# ============================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "!! À lancer en root dans la VM kiosk"; exit 1; }

HA_URL="${HA_URL:-http://192.168.1.143:8123}"

echo ">> 1/5  Installation des paquets"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  xserver-xorg xserver-xorg-input-libinput xserver-xorg-video-amdgpu \
  xinit openbox chromium fonts-liberation \
  x11-xserver-utils network-manager firmware-amd-graphics \
  mesa-va-drivers qemu-guest-agent

echo ">> 2/5  Utilisateur kiosk + session"
id kiosk >/dev/null 2>&1 || useradd -m -s /bin/bash kiosk
usermod -aG video,input,render kiosk

echo ">> 3/5  Config openbox (désactivation veille + Chromium plein écran)"
mkdir -p /home/kiosk/.config/openbox
cat > /home/kiosk/.config/openbox/autostart <<EOF
xset s off -dpms
xset s noblank
chromium --kiosk --noerrdialogs --disable-session-crashed-bubble \\
  --disable-infobars --start-fullscreen --incognito ${HA_URL} &
EOF
chown -R kiosk:kiosk /home/kiosk/.config

echo ">> 4/5  Service kiosk sur tty1"
cat > /etc/systemd/system/kiosk.service <<'EOF'
[Unit]
Description=Kiosk Chromium vers Home Assistant
After=network-online.target
Conflicts=getty@tty1.service

[Service]
Type=simple
User=kiosk
PAMName=login
Environment=DISPLAY=:0
ExecStart=/usr/bin/xinit /usr/bin/openbox-session -- /usr/bin/X :0 vt1 -nolisten tcp
Restart=always
RestartSec=5

[Install]
WantedBy=graphical.target
EOF
systemctl daemon-reload
systemctl enable kiosk.service

echo ">> 5/5  Agent QEMU + démarrage"
systemctl enable --now qemu-guest-agent

echo ""
echo "=============================================================="
echo " Kiosk installé. Il démarrera automatiquement au boot."
echo " Test immédiat : systemctl start kiosk.service"
echo " (l'écran branché en HDMI affichera HA une fois le passthrough"
echo "  iGPU activé côté Proxmox)"
echo "=============================================================="
