#!/bin/bash
# =============================================================================
# Installe le plan de sauvegarde sur le docker-host :
#   - copie le dépôt dans /opt/edutech (scripts + docker)
#   - /etc/edutech/backup.conf (600) et phrase de passe GPG aléatoire (600)
#   - tâches cron (/etc/cron.d/edutech-backup) et rotation des journaux
# Usage : sudo ./install-backup.sh
# =============================================================================
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_root
require_cmd gpg openssl rsync

DEST=/opt/edutech

log_info "Copie des scripts et de la pile vers $DEST…"
install -d -m 0750 "$DEST" /etc/edutech /var/backups/edutech /var/log/edutech
rsync -a --delete "$REPO_ROOT/scripts/" "$DEST/scripts/"
# --exclude : on ne recopie pas les secrets/certificats déjà en place
rsync -a --exclude secrets/ --exclude proxy/certs/ --exclude .env "$REPO_ROOT/docker/" "$DEST/docker/"
chmod 750 "$DEST"/scripts/*/*.sh

if [[ ! -f /etc/edutech/backup.conf ]]; then
    install -m 0600 "$REPO_ROOT/scripts/backup/backup.conf.example" /etc/edutech/backup.conf
    log_info "Configuration installée : /etc/edutech/backup.conf"
fi

if [[ ! -s /etc/edutech/backup.pass ]]; then
    openssl rand -base64 48 > /etc/edutech/backup.pass
    chmod 600 /etc/edutech/backup.pass
    log_warn "Phrase de passe générée : /etc/edutech/backup.pass"
    log_warn ">>> COPIEZ-LA HORS LIGNE (gestionnaire de mots de passe). Sans elle, aucune restauration possible. <<<"
fi

install -m 0644 "$REPO_ROOT/scripts/backup/edutech-backup.cron" /etc/cron.d/edutech-backup
install -m 0644 "$REPO_ROOT/scripts/maintenance/edutech.logrotate" /etc/logrotate.d/edutech
install -d -m 0755 /var/lib/node_exporter/textfile_collector

log_info "Installation terminée. Test manuel : sudo $DEST/scripts/backup/backup.sh all"
