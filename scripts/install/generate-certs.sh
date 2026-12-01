#!/bin/bash
# =============================================================================
# Crée une autorité de certification interne "EduTech Campus Root CA" et un
# certificat serveur pour le reverse proxy Nginx.
#
#   docker/proxy/certs/ca.crt        CA à importer dans les navigateurs/postes
#   docker/proxy/certs/ca.key        clé de la CA (à conserver hors ligne !)
#   docker/proxy/certs/edutech.crt   certificat serveur (+ chaîne)
#   docker/proxy/certs/edutech.key   clé privée serveur
#
# Les noms couverts (SAN) : portal / api / edutech.local + IP DMZ.
# Usage : ./generate-certs.sh [jours_validite_serveur]   (défaut : 825)
# =============================================================================
LOG_FILE=""
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_cmd openssl

DAYS="${1:-825}"
CERT_DIR="$REPO_ROOT/docker/proxy/certs"
mkdir -p "$CERT_DIR"
cd "$CERT_DIR"

# --- 1. Autorité de certification (créée une seule fois) ---------------------
if [[ ! -f ca.key ]]; then
    log_info "Création de la CA interne (EC P-384, 10 ans)…"
    openssl ecparam -name secp384r1 -genkey -noout -out ca.key
    openssl req -x509 -new -key ca.key -sha384 -days 3650 -out ca.crt \
        -subj "/C=CA/ST=Quebec/O=EduTech Campus Inc./CN=EduTech Campus Root CA" \
        -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"
else
    log_info "CA existante réutilisée."
fi

# --- 2. Certificat serveur ---------------------------------------------------
log_info "Création du certificat serveur (EC P-256, $DAYS jours)…"
openssl ecparam -name prime256v1 -genkey -noout -out edutech.key

cat > server.ext <<'EOF'
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = @alt
[alt]
DNS.1 = portal.edutech.local
DNS.2 = api.edutech.local
DNS.3 = edutech.local
IP.1  = 10.10.10.20
EOF

openssl req -new -key edutech.key -out edutech.csr \
    -subj "/C=CA/ST=Quebec/O=EduTech Campus Inc./CN=portal.edutech.local"
openssl x509 -req -in edutech.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out server-only.crt -days "$DAYS" -sha256 -extfile server.ext

# Nginx attend le certificat suivi de la chaîne
cat server-only.crt ca.crt > edutech.crt
rm -f edutech.csr server.ext server-only.crt ca.srl

# Clés : root uniquement. Le certificat : lisible (monté en lecture seule).
chmod 600 ca.key
chmod 600 edutech.key    # lue par le processus maître nginx (root) au démarrage
chmod 644 edutech.crt ca.crt

openssl verify -CAfile ca.crt edutech.crt >/dev/null && log_info "Chaîne vérifiée."
log_info "Expiration : $(openssl x509 -in edutech.crt -noout -enddate | cut -d= -f2)"
log_info "Importez $CERT_DIR/ca.crt comme autorité de confiance sur les postes clients."
