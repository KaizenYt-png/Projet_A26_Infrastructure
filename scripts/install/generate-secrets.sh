#!/bin/bash
# =============================================================================
# Génère les secrets (mots de passe aléatoires) dans des dossiers ignorés
# par git (permissions 700) :
#   docker/secrets/db_admin_password          admin PostgreSQL   (docker-host)
#   docker/secrets/db_app_password            rôle applicatif    (docker-host)
#   monitoring/secrets/grafana_admin_password admin Grafana      (monitoring)
#
# Usage : ./generate-secrets.sh [--force]
#   --force  régénère même si les fichiers existent (ATTENTION : la base
#            existante garde l'ancien mot de passe, à n'utiliser qu'avant
#            le premier démarrage ou avec un volume neuf).
# =============================================================================
LOG_FILE=""   # pas de fichier journal : script lancé à la main
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_cmd openssl

FORCE=false
[[ "${1:-}" == "--force" ]] && FORCE=true

gen_secret() {
    local file="$1"
    mkdir -p "$(dirname "$file")"
    chmod 700 "$(dirname "$file")"
    if [[ -s "$file" && "$FORCE" == false ]]; then
        log_info "$(basename "$file") existe déjà, conservé (--force pour régénérer)."
        return 0
    fi
    # 32 caractères aléatoires (base64 sans caractères spéciaux gênants)
    openssl rand -base64 48 | tr -d '/+=\n' | cut -c1-32 > "$file"
    # Lisible par l'utilisateur non root du conteneur (postgres UID 70,
    # grafana UID 472) : le fichier est monté tel quel en secret Docker.
    chmod 644 "$file"
    log_info "Secret généré : $file"
}

gen_secret "$REPO_ROOT/docker/secrets/db_admin_password"
gen_secret "$REPO_ROOT/docker/secrets/db_app_password"
gen_secret "$REPO_ROOT/monitoring/secrets/grafana_admin_password"

log_info "Terminé. Ne JAMAIS committer les dossiers secrets/ (déjà dans .gitignore)."
log_info "Mot de passe Grafana (utilisateur admin) : cat monitoring/secrets/grafana_admin_password"
