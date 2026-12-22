# Kit auto-install — Proxmox + HAOS + Frigate (GPU) + IA locale

Machine cible : **Ryzen 7 PRO 4750G (8c/16T) + RTX 4070 12 Go + 2 To NVMe + 32 Go RAM**.
Résultat final : Proxmox sur le NVMe → VM **HAOS** (Home Assistant) + conteneur **Frigate** (détection sur la 4070, encodage VAAPI sur l'iGPU) + **Ollama** (IA locale sur GPU).

---

## Vue d'ensemble

```
NVMe 2 To
└── Proxmox VE (installé via ISO auto ou manuelle)
    ├── VM 100  HAOS        4 vCPU / 8 Go   → http://<ip>:8123
    └── LXC 101 ai-gpu      6 vCPU / 12 Go  (privilégié, GPU passthrough)
        └── Docker
            ├── frigate     → http://<AI_IP>:5000   (détection RTX 4070, VAAPI iGPU)
            └── ollama      → http://<AI_IP>:11434  (qwen2.5vl:7b, qwen3:4b-instruct)
```

---

## Ce dont vous avez besoin

- Le **SSD d'install** (n'importe quel SSD/USB ≥ 8 Go, effacé) — retiré après installation
- L'ISO officielle **Proxmox VE** : https://www.proxmox.com/en/downloads
- Un câble réseau vers la box, un clavier + écran pour le premier boot
- **10-15 min de modification du kit** (config.env + answer.toml)

---

## Étape 0 — Adapter le kit (5 min)

1. Éditez **`config.env`** : IP de la box, IPs voulues, RAM (si vous n'avez pas encore 32 Go : `AI_MEM_MB=8192` et `HAOS_MEM_MB=4096`).
2. Éditez **`answer.toml`** (seulement si voie A) : mot de passe root, mailto, et vérifiez le nom du disque (`lsblk` sur un live Linux, souvent `nvme0n1`).

---

## Étape 1 — Installer Proxmox

### Voie A — Auto-install (zéro clic, recommandée)

Sur **un autre Linux** (ou WSL), dans le dossier du kit :

```bash
bash make-autoinstall-iso.sh proxmox-ve_X.Y-1.iso
```

Flashez l'ISO `_auto.iso` résultante sur le SSD d'install (Etcher, Rufus, ou `dd`), bootez le PC dessus → installation seule (~10 min), puis retirez le SSD et rebootez.

### Voie B — Manuelle (si la voie A Bronche)

Flashez l'ISO officielle, installez à la main (ext4, disque entier, IP = celle de `config.env`), 5 clics. Le reste est automatisé de toute façon.

---

## Étape 2 — Récupérer le kit sur le nœud

Depuis n'importe quelle machine :

```bash
ssh root@192.168.1.50
apt update && apt install -y git
git clone https://github.com/<VOTRE_REPO>.git /root/kit
cd /root/kit
nano config.env   # re-vérifiez les IP
```

---

## Étape 3 — Driver NVIDIA (host)

```bash
bash 01-host-setup.sh
```

Si le script demande un reboot : rebootez, puis `nvidia-smi` doit afficher la 4070.

---

## Étape 4 — Déployer la stack (20-40 min)

```bash
bash 02-deploy-stack.sh
```

Ce script fait tout : télécharge HAOS, crée la VM, crée le LXC, configure le passthrough GPU, installe Docker + NVIDIA toolkit, lance Frigate + Ollama, pré-télécharge les modèles.

---

## Étape 5 — Vérifier

```bash
bash 03-check.sh
```

Attendu : `nvidia-smi` OK sur l'hôte **et** dans le LXC, VM HAOS running, Ollama et Frigate qui répondent.

---

## Étape 6 — Migrer Home Assistant (en gardant l'IP 192.168.1.143)

1. Sur l'**OptiPlex actuel** : *Réglages → Système → Sauvegardes* → **Sauvegarde complète** → téléchargez le fichier.
2. Ouvrez `http://<IP_HAOS>:8123` sur le nouveau PC → *Onboarding → Restaurer une sauvegarde* → uploadez le fichier.
3. Votre config JARVIS (`/config/jarvis/config.json`) suit avec le backup.
4. **Garder l'IP 192.168.1.143** : la nouvelle VM a une nouvelle adresse MAC, une réservation Bbox existante ne suit donc pas. Après le premier boot de la VM, sur la **console HAOS** (via l'interface Proxmox → console VM, login `root` sans mot de passe) :
   ```
   ha network update eth0 --ipv4-address 192.168.1.143/24 --ipv4-gateway 192.168.1.254 --ipv4-dns 192.168.1.254
   ```
   (Alternative : réservation DHCP dans la Bbox sur la nouvelle MAC de la VM.)
5. Une fois validé : coupez l'OptiPlex (il redevient plan B).

---

## Étape 7 — Brancher JARVIS sur l'IA locale

Dans la config JARVIS (panneau ou `jarvis/update_config`), pointez les providers Ollama vers `http://<AI_IP>:11434` :
- `vision_provider=ollama`, `vision_model=qwen2.5vl:7b` (10-20× plus rapide qu'aujourd'hui)
- éventuellement monter en gamme : qwen2.5vl:7b → modèles plus gros, la 4070 (12 Go VRAM) encaisse.

---

## Étape 8 — Accès dépannage (pour bosser ensemble)

Recommandé : **Tailscale** sur le nœud Proxmox (`curl -fsSL https://tailscale.com/install.sh | sh` puis `tailscale up`) — accès SSH chiffré sans ouvrir la box. Alternative : règle NAT sur un port vers le 22 du PVE + **authentification par clé uniquement** (`PasswordAuthentication no`).

Ensuite donnez-moi l'accès et je prends la main pour le dépannage et les réglages fins.

---

## Bruit (rappel)

- BIOS MSI : Hardware Monitor → courbes ventilos douces jusqu'à ~60 °C
- Les 3 CF120 ARGB et la 4070 (arrêt ventilos au repos) seront quasi inaudibles
- La **pompe AIO** est le seul bruit permanent : à écouter **avant** l'achat

## Dépannage rapide

| Symptôme | Où regarder |
|---|---|
| `nvidia-smi` absent sur l'hôte | `dkms status`, rebootez, relancez `01` |
| Driver Debian refuse de compiler (kernel récent, erreurs `map_resource` / `VMA_LOCK_OFFSET`) | `bash 04-nvidia-official.sh` — driver officiel NVIDIA via `.run` + DKMS |
| Secure Boot bloque le module | BIOS → Settings → Advanced → Windows OS Configuration → Secure Boot → Disabled |
| LXC ne démarre pas | `/etc/pve/lxc/101.conf` : lignes GPU, majors `nvidia` |
| Frigate ne répond pas | `pct exec 101 -- docker logs frigate` |
| Bloc `detectors` refusé par Frigate | commentez le bloc dans `lxc/frigate/config.yml` (détection CPU en attendant) |
| Ollama ne voit pas le GPU | `pct exec 101 -- docker exec ollama nvidia-smi`, toolkit reinstallé ? |

> Scripts écrits pour PVE 8.1+ / 9.x. Les versions des images évoluent : si un téléchargement échoue, on corrige ensemble — c'est justement le rôle de l'étape 8.
