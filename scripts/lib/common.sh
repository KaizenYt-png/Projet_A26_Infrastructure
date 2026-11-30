#!/bin/bash
# =============================================================================
# Bibliothèque commune des scripts EduTech (à sourcer, ne pas exécuter).
#   - mode strict + piège d'erreur qui journalise la ligne fautive
#   - journalisation horodatée vers fichier + syslog (journal d'audit)
#   - verrou pour empêcher deux exécutions simultanées
# Utilisation :  source "$(dirname "$0")/../lib/common.sh"
# =============================================================================

set -Eeuo pipefail
umask 077   # fichiers créés lisibles par root uniquement (sauvegardes, secrets)

SCRIPT_NAME="$(basename "${0%.sh}")"
LOG_FILE="${LOG_FILE:-/var/log/edutech/${SCRIPT_NAME}.log}"

# --- Journalisation ----------------------------------------------------------
_log() {
    local level="$1"; shift
    local line
    line="$(date '+%Y-%m-%d %H:%M:%S') [$level] [$SCRIPT_NAME] $*"
    echo "$line" >&2
    if [[ -n "${LOG_FILE}" ]]; then
        mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
        echo "$line" >> "$LOG_FILE" 2>/dev/null || true
    fi
    # Copie dans syslog (journalctl -t edutech-<script>) si disponible
    command -v logger >/dev/null 2>&1 && logger -t "edutech-${SCRIPT_NAME}" -- "[$level] $*" 2>/dev/null || true
}
log_info()  { _log INFO  "$@"; }
log_warn()  { _log WARN  "$@"; }
log_error() { _log ERROR "$@"; }

die() { log_error "$@"; exit 1; }

# --- Piège d'erreur : indique la commande et la ligne qui ont échoué ---------
_on_error() {
    local code=$? line=$1 cmd=$2
    log_error "Échec (code $code) ligne $line : $cmd"
    exit "$code"
}
trap '_on_error "$LINENO" "$BASH_COMMAND"' ERR

# --- Vérifications -----------------------------------------------------------
require_root() {
    [[ $EUID -eq 0 ]] || die "Ce script doit être exécuté en root (sudo)."
}

require_cmd() {
    local c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || die "Commande requise introuvable : $c"
    done
}

# --- Verrou (flock) : une seule instance à la fois ---------------------------
acquire_lock() {
    local lock_file="${1:-/run/lock/edutech-${SCRIPT_NAME}.lock}"
    exec 9>"$lock_file"
    flock -n 9 || die "Une autre instance de $SCRIPT_NAME est déjà en cours (verrou $lock_file)."
}

# Racine du dépôt (scripts/lib/.. /..)
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export REPO_ROOT
