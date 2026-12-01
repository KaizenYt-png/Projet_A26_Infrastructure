#!/bin/bash
# =============================================================================
# Installe Docker Engine + plugin Compose (dépôt officiel) sur Debian/Ubuntu,
# applique une configuration durcie du démon et prépare /opt/edutech.
# À exécuter sur : docker-host (10.10.10.20) et monitoring (10.10.30.30).
#
# Usage : sudo ./install-docker.sh [utilisateur_admin]
# =============================================================================
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_root

ADMIN_USER="${1:-${SUDO_USER:-}}"

# shellcheck source=/dev/null
. /etc/os-release
case "$ID" in
    debian|ubuntu) ;;
    *) die "Distribution non supportée : $ID (Debian/Ubuntu attendus)" ;;
esac

if command -v docker >/dev/null 2>&1; then
    log_info "Docker déjà installé : $(docker --version)"
else
    log_info "Installation des prérequis…"
    apt-get update -q
    apt-get install -y -q ca-certificates curl gnupg

    log_info "Ajout du dépôt officiel Docker ($ID $VERSION_CODENAME)…"
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/$ID/gpg" -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$ID $VERSION_CODENAME stable" \
        > /etc/apt/sources.list.d/docker.list

    apt-get update -q
    apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-compose-plugin
fi

# --- Configuration durcie du démon -------------------------------------------
log_info "Déploiement de /etc/docker/daemon.json…"
install -m 0644 "$REPO_ROOT/docker/daemon.json" /etc/docker/daemon.json
systemctl enable --now docker
systemctl restart docker

# --- Utilisateur admin dans le groupe docker (optionnel) ---------------------
if [[ -n "$ADMIN_USER" ]] && id "$ADMIN_USER" >/dev/null 2>&1; then
    usermod -aG docker "$ADMIN_USER"
    log_info "$ADMIN_USER ajouté au groupe docker (reconnexion nécessaire)."
fi

# --- Arborescence de déploiement ---------------------------------------------
install -d -m 0750 /opt/edutech /var/log/edutech /var/backups/edutech
log_info "Docker prêt : $(docker --version) / $(docker compose version --short)"
