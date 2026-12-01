#!/bin/bash
# =============================================================================
# Installe Prometheus Node Exporter (service systemd, utilisateur dédié)
# sur UNE VM. À exécuter sur les 6 VMs de l'infrastructure.
#
# - écoute sur :9100 ; le pare-feu n'autorise que monitoring (10.10.30.30)
# - collecteur "textfile" activé : expose les métriques des scripts maison
#   (ex. âge de la dernière sauvegarde, écrit par backup.sh)
#
# Usage : sudo ./install-node-exporter.sh [version]   (défaut : 1.8.2)
# Note  : les VMs sans Internet reçoivent l'archive via le bastion :
#   scp node_exporter-*.tar.gz admin@<vm>:/tmp/  puis relancer ce script.
# =============================================================================
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_root
require_cmd tar systemctl sha256sum

VERSION="${1:-1.8.2}"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
NAME="node_exporter-${VERSION}.linux-${ARCH}"
URL="https://github.com/prometheus/node_exporter/releases/download/v${VERSION}"
TEXTFILE_DIR=/var/lib/node_exporter/textfile_collector

cd /tmp
if [[ ! -f "$NAME.tar.gz" ]]; then
    require_cmd curl
    log_info "Téléchargement de $NAME…"
    curl -fsSLO "$URL/$NAME.tar.gz"
    curl -fsSL "$URL/sha256sums.txt" -o node_exporter.sha256sums
    grep " $NAME.tar.gz\$" node_exporter.sha256sums | sha256sum -c - \
        || die "Somme de contrôle invalide pour $NAME.tar.gz"
fi

tar -xzf "$NAME.tar.gz"
install -m 0755 "$NAME/node_exporter" /usr/local/bin/node_exporter
rm -rf "$NAME"

id node_exporter >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin node_exporter
install -d -m 0755 "$TEXTFILE_DIR"

cat > /etc/systemd/system/node_exporter.service <<EOF
[Unit]
Description=Prometheus Node Exporter
After=network-online.target
Wants=network-online.target

[Service]
User=node_exporter
Group=node_exporter
ExecStart=/usr/local/bin/node_exporter \\
    --web.listen-address=:9100 \\
    --collector.textfile.directory=${TEXTFILE_DIR} \\
    --collector.filesystem.mount-points-exclude=^/(dev|proc|run|sys|var/lib/docker/.+)(\$|/)
Restart=on-failure
# Durcissement systemd
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadOnlyPaths=/

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now node_exporter
sleep 1
systemctl is-active --quiet node_exporter || die "node_exporter ne démarre pas (journalctl -u node_exporter)."
log_info "node_exporter $VERSION actif sur :9100 — test : curl -s localhost:9100/metrics | head"
