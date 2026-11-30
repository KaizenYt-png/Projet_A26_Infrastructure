#!/bin/bash
# =============================================================================
# Contrôle de santé du docker-host (cron toutes les 15 min)
#   - état des conteneurs (running + healthy)
#   - espace disque (seuil DISK_THRESHOLD %)
#   - expiration du certificat TLS (seuil CERT_DAYS jours)
#   - âge de la dernière sauvegarde
# Code de sortie : 0 si tout va bien, 1 sinon (résumé dans le journal).
# Usage : healthcheck.sh [-q]   (-q : n'affiche que les problèmes)
# =============================================================================
LOG_FILE="${LOG_FILE:-/var/log/edutech/healthcheck.log}"
# shellcheck source=../lib/common.sh
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

COMPOSE_DIR="${COMPOSE_DIR:-/opt/edutech/docker}"
DISK_THRESHOLD="${DISK_THRESHOLD:-85}"
CERT_DAYS="${CERT_DAYS:-30}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/edutech}"
BACKUP_MAX_AGE_H="${BACKUP_MAX_AGE_H:-26}"
QUIET=false; [[ "${1:-}" == "-q" ]] && QUIET=true

problems=0
ok()  { $QUIET || log_info "OK   $*"; }
bad() { log_warn "FAIL $*"; problems=$((problems + 1)); }

# --- Conteneurs ---------------------------------------------------------------
if command -v docker >/dev/null 2>&1; then
    names=$(docker ps -a --filter "label=com.docker.compose.project=edutech" --format '{{.Names}}')
    [[ -n "$names" ]] || bad "aucun conteneur du projet edutech"
    for name in $names; do
        read -r state health < <(docker inspect -f \
            '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$name")
        if [[ "$state" != "running" ]]; then
            bad "conteneur $name : $state"
        elif [[ -n "${health:-}" && "$health" != "healthy" ]]; then
            bad "conteneur $name : $health"
        else
            ok "conteneur $name : ${health:-running}"
        fi
    done
else
    bad "docker introuvable"
fi

# --- Disque -------------------------------------------------------------------
while read -r use mount; do
    use=${use%\%}
    if (( use >= DISK_THRESHOLD )); then bad "disque $mount à ${use}%"; else ok "disque $mount à ${use}%"; fi
done < <(df -P -x tmpfs -x devtmpfs -x overlay -x squashfs | awk 'NR>1 {print $5, $6}')

# --- Certificat TLS -----------------------------------------------------------
cert="$COMPOSE_DIR/proxy/certs/edutech.crt"
if [[ -f "$cert" ]]; then
    if openssl x509 -in "$cert" -noout -checkend $((CERT_DAYS * 86400)) >/dev/null; then
        ok "certificat TLS valide > $CERT_DAYS jours"
    else
        bad "certificat TLS expire dans moins de $CERT_DAYS jours ($(openssl x509 -in "$cert" -noout -enddate | cut -d= -f2))"
    fi
else
    bad "certificat absent : $cert"
fi

# --- Dernière sauvegarde ------------------------------------------------------
latest=$(find "$BACKUP_DIR" -maxdepth 1 -name '*.gpg' -printf '%T@\n' 2>/dev/null | sort -n | tail -1)
if [[ -z "$latest" ]]; then
    bad "aucune sauvegarde dans $BACKUP_DIR"
else
    age_h=$(( ( $(date +%s) - ${latest%.*} ) / 3600 ))
    if (( age_h > BACKUP_MAX_AGE_H )); then bad "dernière sauvegarde il y a ${age_h} h"; else ok "dernière sauvegarde il y a ${age_h} h"; fi
fi

if (( problems == 0 )); then
    $QUIET || log_info "Bilan : tout est opérationnel."
    exit 0
fi
log_error "Bilan : $problems problème(s) détecté(s)."
exit 1
