#!/bin/bash
# =============================================================================
# Restauration après incident — EduTech Campus
# -----------------------------------------------------------------------------
#   restore.sh list                         liste les archives disponibles
#   restore.sh verify  <archive.gpg>        vérifie empreinte + déchiffrement
#   restore.sh db      <archive.gpg>        restaure la base PostgreSQL
#   restore.sh volume  <archive.gpg> <vol>  restaure un volume Docker
#   restore.sh ldap    <archive.gpg>        restaure l'annuaire (données, n=1)
#
# Options : -c fichier.conf   -y (pas de confirmation interactive)
# Toujours : vérification SHA-256 AVANT toute modification.
# =============================================================================

CONF_FILE=/etc/edutech/backup.conf
ASSUME_YES=false
while [[ "${1:-}" == -* ]]; do
    case "$1" in
        -c) CONF_FILE="$2"; shift 2 ;;
        -y) ASSUME_YES=true; shift ;;
        *)  echo "Option inconnue : $1" >&2; exit 1 ;;
    esac
done
[[ -r "$CONF_FILE" ]] || { echo "Configuration introuvable : $CONF_FILE" >&2; exit 1; }
# shellcheck source=backup.conf.example
source "$CONF_FILE"
LOG_FILE="${LOG_FILE%/*}/restore.log"
# shellcheck source=../lib/common.sh
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

usage() { sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

confirm() {
    $ASSUME_YES && return 0
    read -r -p "$1 Taper OUI pour continuer : " ans
    [[ "$ans" == "OUI" ]] || die "Annulé par l'opérateur."
}

verify_checksum() {
    local f="$1"
    [[ -f "$f" ]] || die "Archive introuvable : $f"
    [[ -f "$f.sha256" ]] || die "Empreinte absente : $f.sha256"
    (cd "$(dirname "$f")" && sha256sum --quiet -c "$(basename "$f").sha256") \
        || die "Empreinte SHA-256 invalide : archive corrompue ou altérée !"
    log_info "Empreinte SHA-256 valide : $(basename "$f")"
}

decrypt() {
    gpg --batch --quiet --pinentry-mode loopback \
        --passphrase-file "$PASSPHRASE_FILE" --decrypt "$1" | gunzip
}

cmd="${1:-}"; shift || true
case "$cmd" in
    list)
        ls -lh --time-style=long-iso "$BACKUP_DIR"/*.gpg 2>/dev/null || log_warn "Aucune archive dans $BACKUP_DIR"
        ;;

    verify)
        [[ $# -eq 1 ]] || usage
        verify_checksum "$1"
        decrypt "$1" | wc -c | { read -r n; log_info "Déchiffrement OK : $n octets restaurables."; }
        ;;

    db)
        [[ $# -eq 1 ]] || usage
        require_cmd docker
        verify_checksum "$1"
        confirm "La base '$DB_NAME' va être ÉCRASÉE par $(basename "$1")."
        log_info "Restauration de la base '$DB_NAME'…"
        # --clean --if-exists : supprime puis recrée les objets ; transaction unique
        decrypt "$1" | docker compose --project-directory "$COMPOSE_DIR" exec -T "$DB_SERVICE" \
            pg_restore -U "$DB_ADMIN_USER" -d "$DB_NAME" --clean --if-exists \
                       --no-owner --single-transaction --exit-on-error
        # Les droits du rôle applicatif ne sont pas dans un dump --no-owner
        docker compose --project-directory "$COMPOSE_DIR" exec -T "$DB_SERVICE" \
            sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO \"$DB_APP_USER\"; GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO \"$DB_APP_USER\";"'
        log_info "Base restaurée avec succès."
        ;;

    volume)
        [[ $# -eq 2 ]] || usage
        require_cmd docker
        verify_checksum "$1"
        vol="$2"
        users=$(docker ps -q --filter "volume=$vol")
        [[ -z "$users" ]] || die "Le volume '$vol' est utilisé par un conteneur en marche : l'arrêter d'abord (docker compose stop)."
        confirm "Le contenu du volume '$vol' va être REMPLACÉ."
        docker volume create "$vol" >/dev/null
        log_info "Restauration du volume '$vol'…"
        decrypt "$1" | docker run --rm -i --network none -v "$vol":/data alpine:3.20 \
            sh -c 'find /data -mindepth 1 -delete && tar -C /data -xf -'
        log_info "Volume restauré."
        ;;

    ldap)
        [[ $# -eq 1 ]] || usage
        require_cmd slapadd systemctl
        verify_checksum "$1"
        confirm "L'annuaire LDAP (base n=1) va être REMPLACÉ."
        dbdir=/var/lib/ldap
        log_info "Arrêt de slapd et mise de côté de $dbdir…"
        systemctl stop slapd
        mv "$dbdir" "$dbdir.before-restore-$(date +%s)"
        install -d -o openldap -g openldap -m 700 "$dbdir"
        decrypt "$1" | slapadd -n 1
        chown -R openldap:openldap "$dbdir"
        systemctl start slapd
        log_info "Annuaire restauré (ancienne base conservée en $dbdir.before-restore-*)."
        ;;

    *) usage ;;
esac
