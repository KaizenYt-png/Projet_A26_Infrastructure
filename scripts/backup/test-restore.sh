#!/bin/bash
# =============================================================================
# Test de restauration automatisé — prouve que les sauvegardes sont utilisables
# -----------------------------------------------------------------------------
# Restaure la DERNIÈRE sauvegarde de la base dans un conteneur PostgreSQL
# jetable (sans réseau, sans toucher la production), puis vérifie que les
# tables contiennent des données. Planifié chaque semaine par cron.
# (--no-privileges : les rôles de production n'existent pas dans ce bac à sable)
#
# Usage : sudo test-restore.sh [-c fichier.conf]
# =============================================================================

CONF_FILE=/etc/edutech/backup.conf
if [[ "${1:-}" == "-c" ]]; then CONF_FILE="$2"; shift 2; fi
# shellcheck source=backup.conf.example
source "$CONF_FILE"
LOG_FILE="${LOG_FILE%/*}/test-restore.log"
# shellcheck source=../lib/common.sh
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
require_cmd docker gpg

latest=$(ls -1t "$BACKUP_DIR"/*_db-*.dump.gz.gpg 2>/dev/null | head -n1 || true)
[[ -n "$latest" ]] || die "Aucune sauvegarde de base trouvée dans $BACKUP_DIR"
log_info "Test de restauration de : $(basename "$latest")"

(cd "$(dirname "$latest")" && sha256sum --quiet -c "$(basename "$latest").sha256") \
    || die "Empreinte invalide pour $latest"

name="edutech-restore-test-$$"
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker run -d --name "$name" --network none \
    -e POSTGRES_PASSWORD=test -e POSTGRES_DB=restore_test postgres:16-alpine >/dev/null

for _ in $(seq 30); do
    docker exec "$name" pg_isready -U postgres -d restore_test >/dev/null 2>&1 && break
    sleep 1
done
docker exec "$name" pg_isready -U postgres -d restore_test >/dev/null || die "PostgreSQL de test non prêt."
sleep 2   # l'image redémarre une fois après l'initialisation

gpg --batch --quiet --pinentry-mode loopback --passphrase-file "$PASSPHRASE_FILE" --decrypt "$latest" \
  | gunzip \
  | docker exec -i "$name" pg_restore -U postgres -d restore_test --no-owner --no-privileges --exit-on-error

tables=$(docker exec "$name" psql -U postgres -d restore_test -tAc \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema='public'")
rows=$(docker exec "$name" psql -U postgres -d restore_test -tAc "SELECT count(*) FROM courses")

[[ "$tables" -gt 0 && "$rows" -gt 0 ]] || die "Restauration vide : $tables table(s), $rows ligne(s) dans courses."
log_info "TEST RÉUSSI : $tables table(s) restaurée(s), $rows cours présents."
