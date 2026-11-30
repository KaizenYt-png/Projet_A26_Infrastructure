#!/bin/bash
# =============================================================================
# Sauvegarde automatique chiffrée — EduTech Campus (Plan de continuité)
# -----------------------------------------------------------------------------
# Cibles :
#   db       dump logique PostgreSQL (pg_dump format custom, cohérent à chaud)
#   volumes  archive tar des volumes Docker listés dans DOCKER_VOLUMES
#   ldap     export slapcat de l'annuaire (config cn=config + données)
#            -> à lancer sur le serveur LDAP (ldap-samba, 10.10.20.20)
#   all      db + volumes
#
# Chaque archive est : compressée (gzip) -> chiffrée (GPG AES-256) ->
# accompagnée d'une empreinte SHA-256. Rotation selon RETENTION_DAYS.
# Toutes les actions sont journalisées (LOG_FILE + syslog) pour l'audit.
#
# Usage   : sudo backup.sh [-c fichier.conf] <db|volumes|ldap|all> [...]
# Cron    : voir scripts/backup/edutech-backup.cron
# Codes   : 0 = succès, 1 = au moins une cible en échec
# =============================================================================

CONF_FILE=/etc/edutech/backup.conf
if [[ "${1:-}" == "-c" ]]; then CONF_FILE="$2"; shift 2; fi
[[ -r "$CONF_FILE" ]] || { echo "Configuration introuvable : $CONF_FILE" >&2; exit 1; }
# shellcheck source=backup.conf.example
source "$CONF_FILE"

# shellcheck source=../lib/common.sh
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

usage() { sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[[ $# -ge 1 ]] || usage

require_cmd gpg gzip sha256sum flock
[[ -r "$PASSPHRASE_FILE" ]] || die "Phrase de passe illisible : $PASSPHRASE_FILE"
acquire_lock

HOST="$(hostname -s)"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"

# --- Chiffrement --------------------------------------------------------------
# encrypt_stream : lit stdin -> gzip -> GPG AES-256 -> <fichier>.part
# finalize       : renomme .part en nom définitif + empreinte SHA-256.
# Les deux sont appelés séparément : avec pipefail + set -e, si la commande
# productrice (pg_dump, tar, slapcat) échoue, le pipeline échoue et finalize
# n'est JAMAIS atteint => aucune archive tronquée sous un nom valide.
encrypt_stream() {
    gzip -6 \
      | gpg --batch --yes --quiet --pinentry-mode loopback \
            --passphrase-file "$PASSPHRASE_FILE" \
            --symmetric --cipher-algo AES256 --compress-algo none \
            -o "$1.part"
}

finalize() {
    local out="$1"
    mv "$out.part" "$out"
    (cd "$(dirname "$out")" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256")
    log_info "Archive créée : $out ($(du -h "$out" | cut -f1))"
}

backup_db() {
    require_cmd docker
    local out="$BACKUP_DIR/${HOST}_db-${DB_NAME}_${STAMP}.dump.gz.gpg"
    log_info "Sauvegarde base PostgreSQL '$DB_NAME'…"
    docker compose --project-directory "$COMPOSE_DIR" exec -T "$DB_SERVICE" \
        pg_dump -U "$DB_ADMIN_USER" -d "$DB_NAME" --format=custom --no-owner \
      | encrypt_stream "$out"
    finalize "$out"
}

backup_volumes() {
    require_cmd docker
    local vol out
    for vol in $DOCKER_VOLUMES; do
        docker volume inspect "$vol" >/dev/null 2>&1 || { log_warn "Volume absent, ignoré : $vol"; continue; }
        out="$BACKUP_DIR/${HOST}_vol-${vol}_${STAMP}.tar.gz.gpg"
        log_info "Sauvegarde du volume Docker '$vol'…"
        # Conteneur jetable, volume monté en lecture seule, sans réseau
        docker run --rm --network none -v "$vol":/data:ro alpine:3.20 \
            tar -C /data -cf - . \
          | encrypt_stream "$out"
        finalize "$out"
    done
}

backup_ldap() {
    require_cmd slapcat
    local out
    log_info "Sauvegarde de l'annuaire OpenLDAP…"
    out="$BACKUP_DIR/${HOST}_ldap-config_${STAMP}.ldif.gz.gpg"
    slapcat -n 0 | encrypt_stream "$out"
    finalize "$out"
    out="$BACKUP_DIR/${HOST}_ldap-data_${STAMP}.ldif.gz.gpg"
    slapcat -n 1 | encrypt_stream "$out"
    finalize "$out"
}

rotate() {
    local n
    n=$(find "$BACKUP_DIR" -maxdepth 1 -type f \( -name '*.gpg' -o -name '*.gpg.sha256' \) \
            -mtime +"$RETENTION_DAYS" -print -delete | wc -l)
    find "$BACKUP_DIR" -maxdepth 1 -type f -name '*.part' -delete
    log_info "Rotation : $n fichier(s) de plus de $RETENTION_DAYS jours supprimé(s)."
}

offsite() {
    [[ -n "${OFFSITE_TARGET:-}" ]] || return 0
    require_cmd rsync
    log_info "Copie hors site vers $OFFSITE_TARGET…"
    rsync -a --chmod=F600 "$BACKUP_DIR"/ "$OFFSITE_TARGET"/
}

# Métrique pour node_exporter : alerte Grafana si la sauvegarde est trop vieille
write_metric() {
    local status="$1"
    [[ -n "${METRICS_DIR:-}" ]] || return 0
    # 755 explicite : node_exporter (non root) doit pouvoir lire (umask 077 sinon)
    install -d -m 0755 "$METRICS_DIR"
    local f="$METRICS_DIR/edutech_backup.prom"
    {
        echo "# HELP edutech_backup_last_run_timestamp_seconds Dernière exécution du script de sauvegarde."
        echo "# TYPE edutech_backup_last_run_timestamp_seconds gauge"
        echo "edutech_backup_last_run_timestamp_seconds $(date +%s)"
        echo "# HELP edutech_backup_last_status Résultat de la dernière sauvegarde (1 = succès, 0 = échec)."
        echo "# TYPE edutech_backup_last_status gauge"
        echo "edutech_backup_last_status $status"
        if [[ "$status" == 1 ]]; then
            echo "# HELP edutech_backup_last_success_timestamp_seconds Dernière sauvegarde réussie."
            echo "# TYPE edutech_backup_last_success_timestamp_seconds gauge"
            echo "edutech_backup_last_success_timestamp_seconds $(date +%s)"
        elif [[ -f "$f" ]]; then
            grep '^edutech_backup_last_success\|^# .*last_success' "$f" || true
        fi
    } > "$f.tmp"
    chmod 644 "$f.tmp"
    mv "$f.tmp" "$f"
}

# --- Exécution : une cible en échec n'empêche pas les autres ----------------
targets=("$@")
[[ " ${targets[*]} " == *" all "* ]] && targets=(db volumes)

log_info "===== Début de la sauvegarde ($HOST) : ${targets[*]} ====="
failed=0
for t in "${targets[@]}"; do
    case "$t" in
        db|volumes|ldap)
            # Sous-shell isolé : l'échec d'une cible est journalisé puis on
            # passe à la suivante. Le piège ERR du parent est suspendu (sinon
            # il terminerait tout le script) et réarmé DANS le sous-shell.
            # (Pas de "if ( ... )" : bash y désactive set -e.)
            trap - ERR
            set +e
            ( trap '_on_error "$LINENO" "$BASH_COMMAND"' ERR; set -e; "backup_$t" )
            rc=$?
            set -e
            trap '_on_error "$LINENO" "$BASH_COMMAND"' ERR
            if [[ $rc -ne 0 ]]; then log_error "Cible '$t' en échec (code $rc)."; failed=1; fi
            ;;
        *) log_error "Cible inconnue : $t"; failed=1 ;;
    esac
done

rotate
offsite || { log_error "Copie hors site en échec."; failed=1; }

if [[ $failed -eq 0 ]]; then
    write_metric 1
    log_info "===== Sauvegarde terminée avec succès ====="
else
    write_metric 0
    log_error "===== Sauvegarde terminée AVEC ERREURS ====="
fi
exit "$failed"
